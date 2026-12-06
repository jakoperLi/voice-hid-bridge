#include <Arduino.h>
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include "receipt.h"

#if !defined(CONFIG_IDF_TARGET_ESP32S3) || ARDUINO_USB_CDC_ON_BOOT || ARDUINO_USB_MSC_ON_BOOT || ARDUINO_USB_DFU_ON_BOOT
#error "Requires ESP32-S3 with automatic USB interfaces disabled."
#endif

constexpr char kService[] = "BA361745-D28B-4902-A5B8-646D6C2411A0";
constexpr char kInput[]   = "BA361745-D28B-4902-A5B8-646D6C2411A1";
constexpr char kReceipt[] = "BA361745-D28B-4902-A5B8-646D6C2411A2";
ble_probe::Receiver receiver;
BLECharacteristic* receiptCharacteristic;

static void publishReceipt() {
  const auto receipt = receiver.receipt();
  receiptCharacteristic->setValue(receipt.data(), receipt.size());
}

class InputEvents : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* input) override {
    receiver.write(input->getData(), input->getLength());
    publishReceipt();
  }
};

class ConnectionEvents : public BLEServerCallbacks {
  void onDisconnect(BLEServer*) override {
    receiver.reset();
    publishReceipt();
  }
};

InputEvents inputEvents;
ConnectionEvents connectionEvents;

void setup() {
  // A transport-only test: no HID, USB interface, LEDs, recording, or host input.
  BLEDevice::init("VHBProbe");
  BLEServer* server = BLEDevice::createServer();
  BLEService* service = server->createService(kService);
  receiptCharacteristic = service->createCharacteristic(kReceipt, BLECharacteristic::PROPERTY_READ);
  service->createCharacteristic(kInput, BLECharacteristic::PROPERTY_WRITE)->setCallbacks(&inputEvents);
  server->setCallbacks(&connectionEvents);
  server->advertiseOnDisconnect(true);
  publishReceipt();
  if (!service->start()) return;
  BLEAdvertisementData ad;
  ad.setFlags(0x06);
  ad.setCompleteServices(BLEUUID(kService));
  ad.setName("VHBProbe");
  BLEAdvertising* advertising = BLEDevice::getAdvertising();
  advertising->setAdvertisementData(ad);
  advertising->start();
}

void loop() { delay(1000); }
