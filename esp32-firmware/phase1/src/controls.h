#pragma once
#include <cstdint>

namespace bridge {
enum class Action { None, Cancel, NextProfile, NextSpeed, Send };

// Release-triggered actions, boot/reconnect gate, and a raw emergency path.
class Controls {
 public:
  void inhibit() { inhibited_ = true; quiet_ = false; stable_ = candidate_ = 0; }
  Action tick(uint32_t now, bool key1, bool key2, bool online, bool busy) {
    const uint8_t raw = (key1 ? 1 : 0) | (key2 ? 2 : 0);
    if (!online) { inhibit(); return Action::None; }
    if (raw == 3 || (busy && raw != 0)) {
      const bool first = !inhibited_ || busy;
      inhibit(); return first ? Action::Cancel : Action::None;
    }
    if (inhibited_) {
      if (raw) quiet_ = false;
      else if (!quiet_) { quiet_ = true; quiet_since_ = now; }
      else if (now-quiet_since_ >= 300) { inhibited_ = false; }
      return Action::None;
    }
    if (raw != candidate_) { candidate_ = raw; changed_at_ = now; }
    if (raw == stable_ || now-changed_at_ < 25) return Action::None;
    const auto previous = stable_; stable_ = raw;
    if (raw) { pressed_at_ = now; return Action::None; }
    const uint32_t held = now-pressed_at_;
    if (previous == 1) return held >= 1000 ? Action::NextSpeed : Action::NextProfile;
    // A long Key2 press does not send anything.
    if (previous == 2) return held >= 1000 ? Action::Cancel : Action::Send;
    return Action::None;
  }
  bool inhibited() const { return inhibited_; }
 private:
  bool inhibited_ = true, quiet_ = false;
  uint8_t candidate_ = 0, stable_ = 0;
  uint32_t quiet_since_ = 0, changed_at_ = 0, pressed_at_ = 0;
};
} // namespace bridge
