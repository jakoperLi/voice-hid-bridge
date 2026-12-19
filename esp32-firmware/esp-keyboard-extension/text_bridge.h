#pragma once
#include "voice.h"
#include "hid_report_types.h"

namespace bridge {
// Observe the original scan without consuming or changing any key.
class PairGesture {
 public:
  bool update(bool fn, bool left, bool right, size_t count, uint32_t now, uint32_t epoch) {
    if (epoch != generation || count != size_t(fn)+size_t(left)+size_t(right)) {
      active = complete = false;
      generation = epoch;
    }
    if (fn && left && right && count == 3) {
      if (!active) { active = true; since = now; }
    } else if (active) {
      complete = now-since >= voice::kPairHoldMS;
      active = false;
    }
    return !count && std::exchange(complete,false);
  }
 private:
  bool active = false, complete = false;
  uint32_t generation = 0, since = 0;
};

// Owned by the USB task. Never bind synthetic C147 buttons to matrix keys.
class TextBridge {
 public:
  using Packet = std::array<uint8_t, voice::kPacket>;
  using Token = std::array<uint8_t, 16>;
  Token token{};
  bool bound = false;
  void link(bool connected, uint32_t now) {
    controller.connected(connected);
    lease.start(now);
  }
  bool expired(uint32_t now) const { return lease.expired(now, controller.authorized()); }
  void scan(size_t count, bool pair, uint32_t now) {
    held = count != 0;
    if (held) controller.interrupt(voice::Cancelled);
    if (!held && pair && online) { pairing = true; opened = now; }
  }
  Packet status(uint32_t now) {
    if (pairing && now-opened >= 60000) pairing = false;
    auto s = controller.status(now, bound);
    s[1] = 5; // ESP-KeyBoard, USB text only
    s[3] = (s[3] & 0x1d) | (pairing ? 2 : 0);
    s[4] = 0;
    return s;
  }
  template<class Save> void receive(const Packet& p, size_t n, uint32_t now, bool caps, Save save) {
    const auto result = process(p,n,now,caps,save);
    controller.ack(p[1],result);
    if (result == voice::Okay) lease.touch(now);
  }
  template<class Output> void tick(Output& out, bool ready, uint32_t epoch, bool caps) {
    if (epoch != generation || !ready) {
      controller.interrupt(voice::USBError);
      pairing = false;
      generation = epoch;
    }
    online = ready;
    struct Keyboard {
      Output& out;
      bool caps;
      uint32_t now() const { return out.now(); }
      bool capsLock() const { return caps; }
      bool send(uint8_t mods, uint8_t usage) {
        hid_report_t r{};
        r.report_id = 1;
        r.keyboard_report.modifier = mods;
        r.keyboard_report.keycode[0] = usage;
        return out.sendReport(r);
      }
    } usb{out,caps};
    controller.tick(out.now(),voice::Center,false,false,ready,usb);
  }
 private:
  voice::Controller controller;
  voice::BLELease lease;
  bool held = false, pairing = false, online = false;
  uint32_t opened = 0, generation = 0;
  template<class Save> voice::Result process(const Packet& p, size_t n, uint32_t now, bool caps, Save save) {
    using namespace voice;
    if (n < 2 || n > p.size() || !p[1]) return BadFrame;
    if (p[0] == Authenticate || p[0] == Enroll) {
      if (n != 18 || (p[0] == Enroll && controller.authorized())) return Denied;
      Token next{};
      uint8_t diff = 0, present = 0;
      for (size_t i=0; i<token.size(); ++i) {
        next[i] = p[i+2]; diff |= token[i]^next[i]; present |= next[i];
      }
      if (!present) return Denied;
      if (p[0] == Enroll) {
        if (!online || !pairing || now-opened >= 60000 || held) return Denied;
        if (!save(next)) return StorageError;
        token = next; bound = true;
      } else if (!bound || diff) return Denied;
      pairing = false;
      controller.newHostSession();
      return Okay;
    }
    if (!controller.authorized()) return Denied;
    switch (p[0]) {
      case Begin: case Chunk: case End:
        if (held || !online) return Unavailable;
        if (n < 6 || !(p[5] & 0x80)) return BadFrame;
        break;
      case Cancel: case Heartbeat: case ProbeFastTyping: break;
      default: return BadFrame;
    }
    return controller.input(p.data(),n,now,caps);
  }
};
}
