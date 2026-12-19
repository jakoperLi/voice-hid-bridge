#pragma once
#include "text_bridge.h"

namespace keyboard_ble {
using Bridge = bridge::TextBridge;
void start(Bridge& bridge);
void poll(Bridge& bridge, uint32_t now, bool caps, uint32_t usbEpoch);
void publish(const Bridge::Packet& status);
uint32_t usbEpoch();
}
