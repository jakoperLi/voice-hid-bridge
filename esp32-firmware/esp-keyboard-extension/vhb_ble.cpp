#include "vhb_ble.h"
#include <atomic>
#include "esp_log.h"
#include "nvs.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
extern "C" {
#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"
#include "host/ble_hs.h"
#include "services/gap/ble_svc_gap.h"
#include "services/gatt/ble_svc_gatt.h"
void ble_store_config_init(void);
}

namespace keyboard_ble {
namespace {
constexpr char tag[] = "kbd_text";
struct Frame {
  Bridge::Packet packet;
  uint16_t length;
  uint32_t session, epoch;
};
QueueHandle_t frames;
nvs_handle_t storage;
std::atomic<uint32_t> session{0}; // odd while connected
std::atomic<uint16_t> peer{BLE_HS_CONN_HANDLE_NONE};
uint32_t active = 0;
Bridge::Packet snapshot{};
portMUX_TYPE lock = portMUX_INITIALIZER_UNLOCKED;
#define KBD_UUID(b) BLE_UUID128_INIT(b,0x21,0x24,0x6c,0x6d,0x64,0xb8,0xa5,0x02,0x49,0x8b,0xd2,0x45,0x17,0x36,0xba)
ble_uuid128_t service = KBD_UUID(0xa0), input = KBD_UUID(0xa1), state = KBD_UUID(0xa2);
ble_gatt_chr_def chars[3]{};
ble_gatt_svc_def services[2]{};
ble_addr_t address{};

int access(uint16_t conn, uint16_t, ble_gatt_access_ctxt* ctx, void*) {
  if (conn != peer.load()) return BLE_ATT_ERR_UNLIKELY;
  if (ctx->op == BLE_GATT_ACCESS_OP_READ_CHR) {
    portENTER_CRITICAL(&lock);
    auto data = snapshot;
    portEXIT_CRITICAL(&lock);
    return os_mbuf_append(ctx->om,data.data(),data.size()) ? BLE_ATT_ERR_INSUFFICIENT_RES : 0;
  }
  Frame f{};
  f.session = session.load(); f.epoch = usbEpoch();
  if (ctx->op != BLE_GATT_ACCESS_OP_WRITE_CHR ||
      ble_hs_mbuf_to_flat(ctx->om,f.packet.data(),f.packet.size(),&f.length) ||
      f.length < 2 || !f.packet[1]) return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
  return xQueueSend(frames,&f,0) == pdTRUE ? 0 : BLE_ATT_ERR_INSUFFICIENT_RES;
}

void advertise();
int gap(ble_gap_event* event, void*) {
  switch (event->type) {
    case BLE_GAP_EVENT_CONNECT:
      if (event->connect.status) advertise();
      else {
        peer.store(event->connect.conn_handle);
        session.fetch_add(1);
      }
      break;
    case BLE_GAP_EVENT_DISCONNECT:
      peer.store(BLE_HS_CONN_HANDLE_NONE);
      session.fetch_add(1);
      advertise();
      break;
    case BLE_GAP_EVENT_ADV_COMPLETE: advertise(); break;
    default: break;
  }
  return 0;
}
void advertise() {
  ble_hs_adv_fields fields{};
  fields.flags = BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP;
  fields.uuids128 = &service; fields.num_uuids128 = 1; fields.uuids128_is_complete = 1;
  // Keep the full service UUID in the primary advertisement for filtered scans.
  static const uint8_t name[] = "ESP-KeyBoard Text";
  ble_hs_adv_fields response{};
  response.name = name; response.name_len = sizeof(name)-1; response.name_is_complete = 1;
  if (ble_gap_adv_rsp_set_fields(&response)) ESP_LOGW(tag,"Scan response unavailable");
  ble_gap_adv_params params{};
  params.conn_mode = BLE_GAP_CONN_MODE_UND;
  params.disc_mode = BLE_GAP_DISC_MODE_GEN;
  // Use a distinct, stable BLE identity so a host does not reuse its
  // original HID keyboard GATT cache for the text-only service.
  if (ble_gap_adv_set_fields(&fields) ||
      ble_gap_adv_start(BLE_OWN_ADDR_RANDOM,nullptr,BLE_HS_FOREVER,&params,gap,nullptr))
    ESP_LOGE(tag,"BLE advertising failed");
}
void syncHost() {
  size_t size = sizeof(address.val);
  if (nvs_get_blob(storage,"addr",address.val,&size) != ESP_OK || size != sizeof(address.val)) {
    if (ble_hs_id_gen_rnd(0,&address) ||
        nvs_set_blob(storage,"addr",address.val,sizeof(address.val)) != ESP_OK ||
        nvs_commit(storage) != ESP_OK) {
      ESP_LOGE(tag,"Cannot persist BLE address"); return;
    }
  }
  if (ble_hs_id_set_rnd(address.val)) { ESP_LOGE(tag,"Invalid BLE identity"); return; }
  advertise();
}
void reset(int) {
  if (peer.exchange(BLE_HS_CONN_HANDLE_NONE) != BLE_HS_CONN_HANDLE_NONE) session.fetch_add(1);
}
void host(void*) { nimble_port_run(); nimble_port_freertos_deinit(); }
bool save(const Bridge::Token& key) {
  return nvs_set_blob(storage,"token",key.data(),key.size()) == ESP_OK && nvs_commit(storage) == ESP_OK;
}
}

void start(Bridge& bridge) {
  frames = xQueueCreate(4,sizeof(Frame));
  if (!frames || nvs_open("vhb_text",NVS_READWRITE,&storage) != ESP_OK) {
    ESP_LOGE(tag,"BLE queue or storage unavailable"); return;
  }
  size_t size = bridge.token.size();
  bridge.bound = nvs_get_blob(storage,"token",bridge.token.data(),&size) == ESP_OK && size == bridge.token.size();
  if (nimble_port_init() != ESP_OK) { ESP_LOGE(tag,"NimBLE init failed"); return; }
  ble_hs_cfg.sync_cb = syncHost;
  ble_hs_cfg.reset_cb = reset;
  ble_hs_cfg.sm_io_cap = BLE_HS_IO_NO_INPUT_OUTPUT;
  ble_hs_cfg.sm_bonding = 1;
  ble_hs_cfg.sm_sc = 1;
  ble_hs_cfg.sm_our_key_dist = ble_hs_cfg.sm_their_key_dist = BLE_SM_PAIR_KEY_DIST_ENC | BLE_SM_PAIR_KEY_DIST_ID;
  ble_store_config_init();
  ble_svc_gap_init(); ble_svc_gatt_init();
  ble_svc_gap_device_name_set("ESP-KeyBoard Text");
  chars[0].uuid = &input.u; chars[0].access_cb = access;
  chars[0].flags = BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_WRITE_ENC;
  chars[1].uuid = &state.u; chars[1].access_cb = access;
  chars[1].flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_READ_ENC;
  services[0].type = BLE_GATT_SVC_TYPE_PRIMARY;
  services[0].uuid = &service.u; services[0].characteristics = chars;
  if (ble_gatts_count_cfg(services) || ble_gatts_add_svcs(services)) {
    ESP_LOGE(tag,"GATT registration failed"); return;
  }
  nimble_port_freertos_init(host);
}

void poll(Bridge& bridge, uint32_t now, bool caps, uint32_t epoch) {
  const auto current = session.load();
  if (active != current) {
    active = current;
    bridge.link(active & 1,now);
  }
  if (!(active & 1)) return;
  if (bridge.expired(now)) {
    bridge.link(false,now);
    ble_gap_terminate(peer.load(),BLE_ERR_REM_USER_CONN_TERM);
    return;
  }
  Frame f;
  if (xQueueReceive(frames,&f,0) && f.session == active && f.epoch == epoch)
    bridge.receive(f.packet,f.length,now,caps,save);
}
void publish(const Bridge::Packet& status) {
  portENTER_CRITICAL(&lock);
  snapshot = status;
  portEXIT_CRITICAL(&lock);
}
}
