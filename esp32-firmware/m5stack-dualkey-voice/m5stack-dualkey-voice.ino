#include <Arduino.h>
#include <USB.h>
#include <USBHID.h>
#include <tusb.h>
#include <Adafruit_NeoPixel.h>
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include <BLESecurity.h>
#include <Preferences.h>
#include <atomic>
#include "voice.h"

#if !defined(CONFIG_IDF_TARGET_ESP32S3) || ARDUINO_USB_MODE != 0 || ARDUINO_USB_CDC_ON_BOOT || ARDUINO_USB_MSC_ON_BOOT || ARDUINO_USB_DFU_ON_BOOT
#error "Use ESP32-S3 USB-OTG with other automatic USB interfaces disabled."
#endif
#if !defined(CONFIG_NIMBLE_ENABLED)
#error "Requires Arduino ESP32 NimBLE with encrypted GATT access permissions."
#endif

constexpr uint8_t kKey1 = 0, kKey2 = 17, kLedData = 21, kLedPower = 40;
// PinMap names the two contacts, without assigning a viewing orientation.
constexpr uint8_t kSwitchConfig = 8, kSwitchReserved = kSwitchConfig == 8 ? 7 : 8;
constexpr char kService[] = "BA361745-D28B-4902-A5B8-646D6C2421A0";
constexpr char kWrite[]   = "BA361745-D28B-4902-A5B8-646D6C2421A1";
constexpr char kStatus[]  = "BA361745-D28B-4902-A5B8-646D6C2421A2";
constexpr char kLights[]  = "BA361745-D28B-4902-A5B8-646D6C2421A3";
static const uint8_t kDescriptor[] = {TUD_HID_REPORT_DESC_KEYBOARD(HID_REPORT_ID(HID_REPORT_ID_KEYBOARD))};

class VoiceKeyboard : public USBHIDDevice {
 public:
  VoiceKeyboard() : hid_(HID_ITF_PROTOCOL_KEYBOARD) { registered_ = USBHID::addDevice(this, sizeof(kDescriptor)); }
  bool begin() { if (!registered_) return false; hid_.begin(); return true; }
  uint16_t _onGetDescriptor(uint8_t* b) override { memcpy(b,kDescriptor,sizeof(kDescriptor)); return sizeof(kDescriptor); }
  void _onOutput(uint8_t id, const uint8_t* p, uint16_t n) override {
    if (id == HID_REPORT_ID_KEYBOARD && n) caps_.store((p[0] & 2) != 0);
  }
  bool capsLock() const { return caps_.load(); }
  bool online() const { return tud_mounted() && !tud_suspended(); }
  uint32_t now() const { return millis(); }
  bool send(uint8_t mods, uint8_t key) {
    const uint8_t report[8] = {mods, 0, key, 0, 0, 0, 0, 0};
    return online() && hid_.SendReport(HID_REPORT_ID_KEYBOARD, report, sizeof(report), 8);
  }
 private:
  USBHID hid_;
  bool registered_ = false;
  std::atomic<bool> caps_{false};
};

struct Event { uint8_t kind, length; uint16_t connection; std::array<uint8_t,voice::kPacket> bytes; };
QueueHandle_t events;
std::atomic<bool> overflow{false}, usb_reset{false};
std::atomic<uint16_t> status_reader{UINT16_MAX};
VoiceKeyboard keyboard;
voice::Controller controller;
voice::Palette palette;
Adafruit_NeoPixel leds(2,kLedData,NEO_GRB+NEO_KHZ800);
Preferences storage;
std::array<uint8_t,16> secret{};
bool bound = false, store_ready = false, usb_ok = false;
voice::Mode saved_mode = voice::Hold;
uint16_t connection = UINT16_MAX;
voice::BLELease lease;
BLEServer* server;
BLEAdvertising* advertiser;
BLECharacteristic* status_char;
BLECharacteristic* lights_char;

class Writes : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* c, ble_gap_conn_desc* p) override {
    if (!p->sec_state.encrypted || c->getLength() < 2 || c->getLength() > voice::kPacket) return;
    Event e{0, uint8_t(c->getLength()), p->conn_handle, {}};
    memcpy(e.bytes.data(), c->getData(), e.length);
    if (xQueueSend(events,&e,0) != pdPASS) overflow.store(true);
  }
};
class Reads : public BLECharacteristicCallbacks {
  void onRead(BLECharacteristic*, ble_gap_conn_desc* p) override {
    if (p && p->sec_state.encrypted) status_reader.store(p->conn_handle);
  }
};
class Links : public BLEServerCallbacks {
  void onConnect(BLEServer*, ble_gap_conn_desc* p) override {
    Event e{1,0,p->conn_handle,{}};
    if (xQueueSend(events,&e,0) != pdPASS) overflow.store(true);
  }
  void onDisconnect(BLEServer*, ble_gap_conn_desc* p) override {
    Event e{2,0,p->conn_handle,{}};
    if (xQueueSend(events,&e,0) != pdPASS) overflow.store(true);
  }
};
Writes writes;
Reads reads;
Links links;

static void onUSB(void*, esp_event_base_t base, int32_t evt, void*) {
  if (base == ARDUINO_USB_EVENTS && (evt == ARDUINO_USB_STOPPED_EVENT || evt == ARDUINO_USB_SUSPEND_EVENT))
    usb_reset.store(true);
}

static voice::Position position(uint32_t now) {
  static voice::Position value = voice::InvalidPosition;
  static uint32_t last = 0;
  if (now-last >= 12) {
    last = now;
    const bool config = analogRead(kSwitchConfig) > 2000, reserved = analogRead(kSwitchReserved) > 2000;
    value = config ? (reserved ? voice::InvalidPosition : voice::LeftConfig) :
                     (reserved ? voice::RightReserved : voice::Center);
  }
  return value;
}

static voice::Result authorize(const Event& e, uint32_t now) {
  if (e.length != 18 || !store_ready) return voice::BadFrame;
  const auto* supplied = e.bytes.data()+2;
  uint8_t diff = 0, present = 0;
  for (size_t i = 0; i < secret.size(); ++i) { diff |= secret[i] ^ supplied[i]; present |= supplied[i]; }
  if (!present) return voice::Denied;
  if (e.bytes[0] == voice::Authenticate) {
    if (!bound || diff) return voice::Denied;
  } else {
    if (!controller.pairOpen(now) || !storage.putBytes("secret",supplied,secret.size())) return voice::Denied;
    memcpy(secret.data(),supplied,secret.size());
    bound = true; controller.enrolled();
  }
  controller.newHostSession();
  return voice::Okay;
}

static bool saveKeySetting(voice::KeyField field, uint8_t value) {
  const bool is_mode = field == voice::VoiceModeField;
  if (!store_ready || storage.putUChar(is_mode ? "voice_mode" : "key1_mode", value) != 1) return false;
  if (is_mode) saved_mode = static_cast<voice::Mode>(value);
  return true;
}

static bool saveLights(const std::array<uint8_t,voice::Palette::kBytes>& bytes) {
  return store_ready && storage.putBytes("led_palette",bytes.data(),bytes.size()) == bytes.size();
}
static bool saveBindings(const std::array<uint8_t,voice::Bindings::kBytes>& bytes) {
  const auto hasShortcuts = std::any_of(bytes.begin()+voice::Bindings::kLayoutBytes,bytes.end(),
                                      [](uint8_t byte) { return byte != 0; });
  const auto size = hasShortcuts ? bytes.size() : voice::Bindings::kLayoutBytes;
  return store_ready && storage.putBytes("key_layout",bytes.data(),size) == size;
}

static void pollBLE(uint32_t now) {
  static bool disconnecting = false;
  if (!status_char) return;
  if (overflow.exchange(false)) {
    // Abort before handling further packets from a connection with lost events.
    xQueueReset(events); controller.connected(false);
    if (server->getConnectedCount()) server->disconnect(server->getConnId());
    connection = UINT16_MAX;
  }
  Event e;
  for (unsigned i=0; i<8 && xQueueReceive(events,&e,0)==pdTRUE; ++i) {
    if (e.kind == 1) {
      if (connection != UINT16_MAX && connection != e.connection) { server->disconnect(e.connection); continue; }
      connection=e.connection; lease.start(now); disconnecting=false;
      controller.connected(true);
    } else if (e.kind == 2 && e.connection == connection) {
      connection=UINT16_MAX; controller.connected(false);
    } else if (!e.kind && e.connection == connection && !disconnecting) {
      const auto op = e.bytes[0];
      voice::Result r;
      if (op==voice::Authenticate || op==voice::Enroll) r = authorize(e, now);
      else if (op==voice::SetKey) r = controller.configureKey(
        e.bytes.data(),e.length,!digitalRead(kKey1) || !digitalRead(kKey2),saveKeySetting);
      else if (op==voice::SetLights) r = controller.configureLights(
        e.bytes.data(),e.length,!digitalRead(kKey1) || !digitalRead(kKey2),palette,saveLights);
      else if (op==voice::StageShortcuts) r = controller.stageShortcuts(
        e.bytes.data(),e.length,!digitalRead(kKey1) || !digitalRead(kKey2));
      else if (op==voice::SetBindings || op==voice::SetShortcutBindings) r = controller.configureBindings(
        e.bytes.data(),e.length,!digitalRead(kKey1) || !digitalRead(kKey2),saveBindings);
      else if (op==voice::ReadLights) r = controller.requestPalettePage(e.bytes.data(),e.length);
      else if (op==voice::ReadBindings || op==voice::ReadShortcutBindings)
        r = controller.requestPage(e.bytes.data(),e.length,static_cast<voice::Op>(op));
      else r = controller.input(e.bytes.data(),e.length,now,keyboard.capsLock());
      if (r == voice::Okay) lease.touch(now);
      controller.ack(e.bytes[1],r);
      if (op==voice::ReadLights && r==voice::Okay) controller.palettePage(e.bytes[2]);
      if ((op==voice::ReadBindings || op==voice::ReadShortcutBindings) && r==voice::Okay)
        controller.bindingsPage(e.bytes[2],static_cast<voice::Op>(op));
    }
  }
  const auto reader = status_reader.exchange(UINT16_MAX);
  if (connection != UINT16_MAX && reader == connection) lease.touch(now);
  if (connection != UINT16_MAX && !disconnecting && lease.expired(now, controller.authorized())) {
    // Stop old report queues even if macOS has kept the physical connection open.
    disconnecting=true;
    controller.connected(false);
    server->disconnect(connection);
  }
  const bool should = connection == UINT16_MAX && !server->getConnectedCount() && (bound || controller.pairOpen(now));
  static uint32_t retry_at=0;
  const bool advertising = advertiser->isAdvertising();
  if (should && !advertising && now-retry_at>=500) { retry_at=now; advertiser->start(); }
  else if (!should && advertising) advertiser->stop();
}

static void publishState(uint32_t now, const std::array<uint8_t,2>& lamps) {
  if (!status_char) return;
  static std::array<uint8_t,voice::kPacket> old{}, oldLights{};
  auto lights=palette.snapshot(lamps);
  auto state=controller.statusWithPalette(now,bound,palette);
  if (lights != oldLights) { lights_char->setValue(lights.data(),lights.size()); oldLights=lights; }
  if (state != old) { status_char->setValue(state.data(),state.size()); old=state; }
}

static void indicators(uint32_t now, const std::array<uint8_t,2>& lamps) {
  static uint32_t last = 0;
  if (now-last<40) return;
  last=now;
  const bool flash = (now/220)%2;
  for (size_t i=0; i<lamps.size(); ++i) {
    const auto color=(lamps[i] & voice::kBlink) && !flash ? 0 : controller.lampColor(i,lamps[i],palette);
    leds.setPixelColor(i,leds.Color((color>>10)&31,(color>>5)&31,color&31));
  }
  leds.show();
}

void setup() {
  pinMode(kKey1, INPUT_PULLUP); pinMode(kKey2, INPUT_PULLUP);
  pinMode(kSwitchConfig, INPUT); pinMode(kSwitchReserved, INPUT);
  analogReadResolution(12);
  analogSetPinAttenuation(kSwitchConfig, ADC_11db); analogSetPinAttenuation(kSwitchReserved, ADC_11db);
  pinMode(kLedPower,OUTPUT); digitalWrite(kLedPower,HIGH);
  leds.begin(); leds.clear(); leds.show();
  USB.productName("DualKey C147 Voice Bridge"); USB.firmwareVersion(0x0210);
  USB.usbClass(0); USB.usbSubClass(0); USB.usbProtocol(0); USB.webUSB(false); USB.onEvent(onUSB);
  usb_ok=keyboard.begin() && USB.begin();

  store_ready=storage.begin("voicebridge",false);
  if (store_ready) {
    bound=storage.getBytes("secret",secret.data(),secret.size())==secret.size();
    controller.restoreMode(storage.getUChar("voice_mode",voice::Hold));
    controller.restoreKey1(storage.getUChar("key1_mode",voice::RepeatBackspace));
    if (storage.getBytesLength("led_palette") == voice::Palette::kBytes) {
      std::array<uint8_t,voice::Palette::kBytes> bytes{};
      if (storage.getBytes("led_palette",bytes.data(),bytes.size()) == bytes.size())
        palette.read(bytes.data(),bytes.size());
    }
    const auto layoutSize = storage.getBytesLength("key_layout");
    if (layoutSize == voice::Bindings::kLayoutBytes || layoutSize == voice::Bindings::kBytes) {
      std::array<uint8_t,voice::Bindings::kBytes> bytes{};
      voice::Bindings saved;
      if (storage.getBytes("key_layout",bytes.data(),layoutSize)==layoutSize &&
          saved.read(bytes.data(),layoutSize)) controller.restoreBindings(saved);
    }
    saved_mode=controller.preferredMode();
  }
  events=xQueueCreate(10,sizeof(Event));
  if (!events) return;
  BLEDevice::init("DualKeyVoice");
  BLESecurity::setAuthenticationMode(true,false,true);
  BLESecurity::setCapability(ESP_IO_CAP_NONE);
  BLESecurity::setInitEncryptionKey(); BLESecurity::setRespEncryptionKey();
  server=BLEDevice::createServer(); server->setCallbacks(&links); server->advertiseOnDisconnect(false);
  auto* service=server->createService(kService);
  auto* input=service->createCharacteristic(kWrite,BLECharacteristic::PROPERTY_WRITE | BLECharacteristic::PROPERTY_WRITE_ENC);
  input->setCallbacks(&writes);
  auto* status=service->createCharacteristic(kStatus,BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_READ_ENC);
  status->setCallbacks(&reads);
  auto initial=controller.status(0,bound); status->setValue(initial.data(),initial.size());
  lights_char=service->createCharacteristic(kLights,BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_READ_ENC);
  auto initialLights=palette.snapshot(controller.lights(0));
  lights_char->setValue(initialLights.data(),initialLights.size());
  if (!service->start()) return;
  advertiser=BLEDevice::getAdvertising();
  BLEAdvertisementData ad; ad.setFlags(0x06); ad.setCompleteServices(BLEUUID(kService));
  advertiser->setAdvertisementData(ad);
  BLEAdvertisementData scan; scan.setName("DualKeyVoice"); advertiser->setScanResponseData(scan);
  status_char=status;
}

void loop() {
  const auto now=millis();
  const bool usb=usb_ok && keyboard.online();
  const auto sw=position(now);
  if (usb_reset.exchange(false)) controller.tick(now,sw,true,true,false,keyboard);
  // Consume BLE events before advancing the USB queue so a disconnect aborts pending output.
  pollBLE(now);
  controller.tick(now,sw,!digitalRead(kKey1),!digitalRead(kKey2),usb,keyboard);
  if (store_ready && saved_mode!=controller.preferredMode()) {
    saved_mode=controller.preferredMode();
    if (!storage.putUChar("voice_mode",saved_mode)) log_w("Could not save listening mode");
  }
  const auto lamps=controller.lights(now);
  publishState(now,lamps);
  indicators(now,lamps);
  delay(1);
}
