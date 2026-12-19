#include "sdkconfig.h"
#include "vhb_usb.h"
#include "probe.h"
#if CONFIG_VHB_BLE_TEXT
#include "vhb_ble.h"
#endif
#include "bsp/keymap.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/task.h"
#include "tusb.h"
#include "device/usbd.h"
#include <atomic>
#include <algorithm>

namespace {
#if CONFIG_VHB_PHASE1
constexpr const char* kTag = "vhb_phase1";
#endif
struct Event {
  bool scan;
  size_t physical;
  bridge::Command command;
  bool control_release;
  bool pair, alt, toggle;
  uint32_t epoch;
  hid_report_t report;
};
QueueHandle_t queue = nullptr;
TaskHandle_t task = nullptr;
std::atomic<uint32_t> epoch{0};
std::atomic<bool> caps_lock{false};
std::atomic<bool> in_flight{false};
#if CONFIG_VHB_BLE_TEXT
keyboard_ble::Bridge text;
std::atomic<uint32_t> altColor{bridge::TextBridge::Original};
std::atomic<bool> shortcut_enabled{false};
bridge::Shortcuts shortcuts;
#else
bridge::Chords chords;  // Only the existing key-scan callback accesses this.
uint32_t chords_epoch = 0;
#endif

struct Output {
  uint32_t now() const { return static_cast<uint32_t>(esp_timer_get_time() / 1000); }
  bool online() const { return tud_mounted() && !tud_suspended(); }
  bool sendReport(const hid_report_t& report) {
    const uint32_t before = epoch.load();
    if (!online() || !tud_hid_n_ready(0) || in_flight.load()) return false;
    // Drain stale notification tokens before submitting this one report.
    ulTaskNotifyTake(pdTRUE, 0);
    const void* data = nullptr;
    uint16_t size = 0;
    switch (report.report_id) {
      case 1: data = &report.keyboard_report; size = sizeof(report.keyboard_report); break;
      case 2: data = &report.keyboard_full_key_report; size = sizeof(report.keyboard_full_key_report); break;
      case 3: data = &report.consumer_report; size = sizeof(report.consumer_report); break;
      default: return false;
    }
    in_flight.store(true);
    if (!tud_hid_n_report(0, report.report_id, data, size)) {
      in_flight.store(false); return false;
    }
    return ulTaskNotifyTake(pdTRUE, pdMS_TO_TICKS(100)) && online() && epoch.load() == before;
  }
};

void output_task(void*) {
  bridge::Probe probe;
  Output output;
  Event event{};
  for (;;) {
    probe.connection(output.online(), epoch.load());
    if (xQueueReceive(queue, &event, std::max<TickType_t>(1, pdMS_TO_TICKS(1))) == pdTRUE) {
      const auto current = epoch.load();
      probe.connection(output.online(), current);
#if CONFIG_VHB_BLE_TEXT
      if (event.scan) {
          const bool valid = event.epoch == current && output.online();
          text.scan(event.physical,event.pair && valid,output.now(),event.alt && valid,event.toggle && valid);
          // Flush the synthetic release before any physical report.
          if (event.physical) text.tick(output,output.online(),current,caps_lock.load());
      } else if (event.epoch == current && output.online()) {
        probe.manual(event.report,output);
      }
#else
      if (event.epoch == current && output.online()) {
        if (event.scan) {
          probe.scan(event.physical, event.command, output.now(), event.control_release);
          if (event.command != bridge::Command::None) {
            ESP_LOGI(kTag, "command=%u profile=%u speed=%ums fault=%d; USB completion is not ETX delivery",
                     static_cast<unsigned>(event.command), static_cast<unsigned>(probe.profile()+1),
                     bridge::kTimings[probe.speed()].down_ms, probe.fault());
          }
        } else probe.manual(event.report, output);
      }
#endif
    }
    // Process queued physical changes before advancing an automatic sequence.
    if (uxQueueMessagesWaiting(queue) == 0) {
      probe.connection(output.online(), epoch.load());
#if CONFIG_VHB_BLE_TEXT
      const auto generation = epoch.load();
      keyboard_ble::poll(text,output.now(),caps_lock.load(),generation);
      text.tick(output,output.online(),generation,caps_lock.load());
      shortcut_enabled.store(text.enabled());
      const auto now = output.now();
      altColor.store(text.indicator(now), std::memory_order_relaxed);
      keyboard_ble::publish(text.status(now));
#else
      probe.tick(output.now(), caps_lock.load(), output);
#endif
    }
  }
}

void publish(Event event) {
  if (!queue) return;
  // Never silently discard a key-up due to queue overflow. The USB task keeps
  // draining this FIFO even when unplugged; no queued key-down is retried.
  xQueueSend(queue, &event, portMAX_DELAY);
}
}  // namespace

#if CONFIG_VHB_BLE_TEXT
// Override the RGB driver's weak indicator hook on its own render task.
extern "C" void rgb_matrix_set_color(int, uint8_t, uint8_t, uint8_t);
static_assert(VHB_ALT_IDLE == bridge::TextBridge::Original);
extern "C" uint32_t vhb_alt_color(void) { return altColor.load(std::memory_order_relaxed); }
extern "C" bool rgb_matrix_indicators_user(void) {
  const uint32_t rgb = vhb_alt_color();
  if (rgb != bridge::TextBridge::Original)
    rgb_matrix_set_color(VHB_RIGHT_ALT, rgb >> 16, (rgb >> 8) & 255, rgb & 255);
  return true;
}
uint32_t keyboard_ble::usbEpoch() { return epoch.load(); }
#endif
extern "C" esp_err_t vhb_usb_init(void) {
  queue = xQueueCreate(64, sizeof(Event));
  if (!queue) return ESP_ERR_NO_MEM;
#if CONFIG_VHB_BLE_TEXT
  keyboard_ble::start(text);
#endif
  if (xTaskCreate(output_task, "vhb_usb", 8192, nullptr, 5, &task) != pdPASS) {
    vQueueDelete(queue); queue = nullptr; return ESP_ERR_NO_MEM;
  }
  return ESP_OK;
}

extern "C" bool vhb_usb_scan(keyboard_btn_report_t report) {
  const uint32_t generation = epoch.load();
  uint16_t usages[120]{};
  const size_t count = report.key_pressed_num;
  if (count > 120) { vhb_usb_interrupted(); return true; }
  for (size_t i = 0; i < count; ++i) {
    const auto& key = report.key_data[i];
    if (key.output_index >= KBD_ROW_NUM || key.input_index >= KBD_COL_NUM) {
      vhb_usb_interrupted(); return true;
    }
    usages[i] = keymaps[0][key.output_index][key.input_index];
  }
#if CONFIG_VHB_BLE_TEXT
  static bridge::PairGesture gesture;
  const auto pressed = [&](uint16_t usage) {
    return std::find(usages,usages+count,usage) != usages+count;
  };
  Event event{};
  event.scan = true; event.physical = count; event.epoch = generation;
  event.toggle = shortcuts.update(shortcut_enabled.load(),pressed(MO(1)),pressed(KC_RALT),pressed(KC_U),count);
  event.alt = shortcuts.alt;
  event.pair = gesture.update(pressed(MO(1)),pressed(KC_LSFT),pressed(KC_RSFT),
                              count,Output{}.now(),generation);
  publish(event);
  return false;
#else
  if (generation != chords_epoch) {
    chords = bridge::Chords{}; chords_epoch = generation;
  }
  bridge::Command command;
  const bool consumed = chords.scan(usages, count, MO(1), command);
  Event event{}; event.scan = true; event.physical = count; event.command = command;
  event.epoch = generation; event.control_release = consumed && count == 0;
  publish(event);
  return consumed;
#endif
}

#if CONFIG_VHB_BLE_TEXT
extern "C" bool vhb_usb_reserved(uint16_t key) {
  return (key == KC_U && shortcuts.u) || (key == KC_RALT && shortcuts.alt);
}
#endif
extern "C" void vhb_usb_manual(hid_report_t report) {
  if (tud_suspended()) { tud_remote_wakeup(); return; }
  Event event{}; event.report = report; event.epoch = epoch.load(); publish(event);
}
extern "C" void vhb_usb_complete(void) {
  if (in_flight.exchange(false) && task) xTaskNotifyGive(task);
}
extern "C" void vhb_usb_interrupted(void) {
  epoch.fetch_add(1); in_flight.store(false);
}
extern "C" void vhb_usb_leds(uint8_t leds) { caps_lock.store((leds & 2) != 0); }
