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

// Only the scan callback owns this state. Suppress U through its release even
// when Fn is released first. Never capture a key already down at connection.
struct Shortcuts {
  bool alt = false, u = false, lastAlt = false, lastU = false;
  bool update(bool enabled, bool fn, bool rightAlt, bool letterU, size_t count) {
    const bool toggle = enabled && fn && letterU && !lastU && count == 2;
    u = letterU && (u || toggle);
    alt = rightAlt && count == 1 && (alt || (enabled && !lastAlt));
    lastAlt = rightAlt; lastU = letterU;
    return toggle;
  }
};

// Owned by the USB task. Only the hold-to-talk input is exposed to the controller.
class TextBridge {
 public:
  using Packet = std::array<uint8_t, voice::kPacket>;
  using Token = std::array<uint8_t, 16>;
  Token token{};
  bool bound = false;
  void link(bool connected, uint32_t now) {
    shortcuts = voiceHeld = false;
    switches = 0;
    controller.connected(connected);
    lease.start(now);
  }
  bool expired(uint32_t now) const { return lease.expired(now, controller.authorized()); }
  bool enabled() const { return shortcuts && controller.authorized() && online; }
  void scan(size_t count, bool pair, uint32_t now, bool alt=false, bool toggle=false) {
    held = count != 0;
    voiceHeld = enabled() && alt && count == 1;
    if (enabled() && toggle && controller.stage() == voice::Idle) ++switches;
    if (held && (!voiceHeld || controller.stage() >= voice::Finalizing)) {
      voiceHeld = false;
      controller.interrupt(voice::Cancelled);
    }
    if (!held && pair && online) { pairing = true; opened = now; resultColor = Original; }
  }
  // 0xRRGGBB, including black for the dark half of a flash. Original is transparent.
  static constexpr uint32_t Original = 0x1000000;
  uint32_t indicator(uint32_t now) {
    expirePairing(now);
    if (!online) return Original;
    const bool notice = resultColor != Original && now-resultAt < 2000;
    if (!notice) resultColor = Original;
    switch (controller.stage()) {
      case voice::Recording: return 0x640000;
      case voice::Finalizing: case voice::Receiving: {
        const uint32_t phase = now % 1600;
        const uint32_t level = 12 + (phase < 800 ? phase : 1600-phase)/10;
        return (level << 16) | (level << 8);
      }
      case voice::Typing: return 0x006400;
      default: break;
    }
    if (notice) return resultColor;
    if (pairing) return ((now-opened)/300)%2 ? 0 : 0x000064;
    return Original;
  }
  Packet status(uint32_t now) {
    expirePairing(now);
    auto s = controller.status(now, bound);
    s[1] = 5; // ESP-KeyBoard, USB text only
    s[3] = 0x20 | (s[3] & 0x1d) | (pairing ? 2 : 0);
    s[4] = shortcuts ? (0x80 | (switches & 0x7f)) : 0;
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
      pairing = false; resultColor = Original;
      voiceHeld = false;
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
    controller.tick(out.now(),voice::Center,false,voiceHeld,ready,usb);
  }
 private:
  uint32_t resultColor = Original, resultAt = 0;
  void expirePairing(uint32_t now) {
    if (pairing && now-opened >= 60000) {
      pairing = false;
      resultColor = 0x640000; resultAt = opened + 60000;
    }
  }
  bool shortcuts = false, voiceHeld = false;
  uint8_t switches = 0;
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
        if (!save(next)) {
          resultColor = 0x640000; resultAt = now;
          return StorageError;
        }
        token = next; bound = true;
      } else if (!bound || diff) return Denied;
      expirePairing(now);
      if (pairing) { resultColor = 0x006400; resultAt = now; }
      pairing = false;
      shortcuts = voiceHeld = false; switches = 0;
      controller.newHostSession();
      return Okay;
    }
    if (!controller.authorized()) return Denied;
    switch (p[0]) {
      case 20: // New Mac app opts in for this authenticated session only.
        if (n != 2) return BadFrame;
        shortcuts = true; return Okay;
      case RecordAck: case Skip:
        if (!shortcuts) return BadFrame;
        break;
      case BeginPart:
        if (!shortcuts) return BadFrame;
        [[fallthrough]];
      case Begin: case Chunk: case End:
        if ((held && (!voiceHeld || p[0] == Begin)) || !online) return Unavailable;
        if (n < 6 || (!(p[5] & 0x80) && (!shortcuts || !readLE(p.data()+2,4)))) return BadFrame;
        break;
      case Cancel: case Heartbeat: case ProbeFastTyping: case ProbeParts: break;
      default: return BadFrame;
    }
    return controller.input(p.data(),n,now,caps,true);
  }
};
}
