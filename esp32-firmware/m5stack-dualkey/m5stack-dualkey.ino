#include <Arduino.h>
#include <USB.h>
#include <USBHID.h>
#include <tusb.h>
#include <Adafruit_NeoPixel.h>
#include <atomic>
#include <cstring>
#include "../common/encoder.h"
#include "../common/runner.h"
#include "../phase1/src/controls.h"

#if !defined(CONFIG_IDF_TARGET_ESP32S3) || ARDUINO_USB_MODE != 0
#error "Requires ESP32-S3 native USB-OTG / TinyUSB mode."
#endif
#if ARDUINO_USB_CDC_ON_BOOT || ARDUINO_USB_MSC_ON_BOOT || ARDUINO_USB_DFU_ON_BOOT
#error "Phase 1 must enumerate as HID only; disable CDC, MSC and DFU on boot."
#endif

// Chain DualKey C147 pin assignments.
constexpr uint8_t kKey1 = 0, kKey2 = 17, kLedData = 21, kLedPower = 40;
static const uint8_t kDescriptor[] = {
  TUD_HID_REPORT_DESC_KEYBOARD(HID_REPORT_ID(HID_REPORT_ID_KEYBOARD))
};

class ProbeKeyboard : public USBHIDDevice {
 public:
  ProbeKeyboard() : hid_(HID_ITF_PROTOCOL_KEYBOARD) {
    registered_ = USBHID::addDevice(this, sizeof(kDescriptor));
  }
  bool begin() { if (!registered_) return false; hid_.begin(); return true; }
  uint16_t _onGetDescriptor(uint8_t* buffer) override {
    memcpy(buffer, kDescriptor, sizeof(kDescriptor)); return sizeof(kDescriptor);
  }
  void _onOutput(uint8_t report_id, const uint8_t* data, uint16_t len) override {
    if (report_id == HID_REPORT_ID_KEYBOARD && len) caps_lock_.store((data[0] & 2) != 0);
  }
  bool online() const { return tud_mounted() && !tud_suspended(); }
  uint32_t now() const { return millis(); }
  bool capsLock() const { return caps_lock_.load(); }
  bool send(uint8_t modifiers, uint8_t usage) {
    if (!online()) return false;
    const uint8_t report[8] = {modifiers, 0, usage, 0, 0, 0, 0, 0};
    // A failed report stops the plan. Only zero-key releases may be retried.
    return hid_.SendReport(HID_REPORT_ID_KEYBOARD, report, sizeof(report), 8);
  }
 private:
  USBHID hid_;
  bool registered_ = false;
  std::atomic<bool> caps_lock_{false};
};

ProbeKeyboard keyboard;
Adafruit_NeoPixel leds(2, kLedData, NEO_GRB + NEO_KHZ800);
bridge::Runner runner;
bridge::Controls controls;
std::atomic<bool> usb_interrupted{false};
uint8_t selected_profile = 0, selected_speed = 0;
bool initialization_ok = false, cancelled = false;

void usbEvent(void*, esp_event_base_t base, int32_t event, void*) {
  if (base == ARDUINO_USB_EVENTS &&
      (event == ARDUINO_USB_STOPPED_EVENT || event == ARDUINO_USB_SUSPEND_EVENT)) {
    usb_interrupted.store(true);
  }
}

void updateLeds(uint32_t now, bool online, bool busy) {
  static uint32_t last = 0;
  if (now-last < 30) return;
  last = now;
  uint32_t a, b;
  if (!initialization_ok || runner.fault() || cancelled) {
    a = b = leds.Color(28,0,0);
  } else if (!online || controls.inhibited() || runner.releasePending()) {
    a = b = leds.Color(8,8,8);
  } else if (busy) {
    a = b = leds.Color(0, (now/150)%2 ? 30 : 6, 0);
  } else {
    const auto& p = bridge::kProfiles[selected_profile];
    a = leds.Color(p.r,p.g,p.b);
    // Key2: 20/10/5 ms = blue/yellow/red. Key1 flashes the 1-based profile count.
    const uint32_t speed_colors[] = {leds.Color(0,0,20), leds.Color(20,12,0), leds.Color(20,0,0)};
    b = speed_colors[selected_speed];
    const uint32_t slot = (now % 4000) / 200;
    if (slot < 2U*(selected_profile+1U) && slot % 2 == 1) a = 0;
    if (keyboard.capsLock() && (now/250)%2) b = leds.Color(24,0,24);
  }
  leds.setPixelColor(0,a); leds.setPixelColor(1,b); leds.show();
}

void setup() {
  pinMode(kKey1, INPUT_PULLUP); pinMode(kKey2, INPUT_PULLUP);
  // GPIO7/8 are power-switch sense pins. Never drive them high.
  pinMode(kLedPower, OUTPUT); digitalWrite(kLedPower, HIGH);
  leds.begin(); leds.clear(); leds.show();
  USB.productName("DualKey C147 HID Probe");
  USB.firmwareVersion(0x0101);
  USB.usbClass(0); USB.usbSubClass(0); USB.usbProtocol(0);
  USB.webUSB(false);
  USB.onEvent(usbEvent);
  initialization_ok = keyboard.begin() && USB.begin();
  // No Serial.begin(), radio, mouse, storage, auto-send, or host commands.
}

void loop() {
  const uint32_t now = millis();
  const bool online = initialization_ok && keyboard.online();
  static bool was_online = false;
  bool busy = runner.running() || runner.settling(now);
  if (usb_interrupted.exchange(false) || (was_online && !online)) {
    // Reset the release gate on every interruption. Only an interrupted send needs acknowledgement.
    cancelled = cancelled || busy;
    runner.cancel();
    controls.inhibit();
    busy = false;
  }
  was_online = online;
  const bool controls_ready = online && !runner.releasePending();
  const auto action = controls.tick(now, !digitalRead(kKey1), !digitalRead(kKey2), controls_ready, busy);
  switch (action) {
    case bridge::Action::Cancel:
      runner.cancel(); controls.inhibit(); cancelled = true; break;
    case bridge::Action::NextProfile:
      if (runner.fault() || cancelled) {
        // First Key1 click acknowledges red status without changing selection.
        if (runner.clearFault()) cancelled = false;
      } else selected_profile = (selected_profile+1) % bridge::kProfileCount;
      break;
    case bridge::Action::NextSpeed:
      if (!runner.fault() && !cancelled) selected_speed = (selected_speed+1) % 3;
      break;
    case bridge::Action::Send:
      // Caps Lock is checked when available; HID cannot read the remote IME state.
      if (!runner.fault() && !cancelled && !keyboard.capsLock()) {
        std::vector<bridge::Stroke> plan;
        const auto& p = bridge::kProfiles[selected_profile];
        if (!bridge::encode(p.text, p.mode, plan) ||
            !runner.start(std::move(plan), bridge::kTimings[selected_speed], now)) cancelled = true;
      }
      break;
    default: break;
  }
  if (online) runner.tick(now, keyboard);
  updateLeds(now, online, runner.running() || runner.settling(now));
  delay(1);
}
