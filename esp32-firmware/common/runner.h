#pragma once
// Shared HID report scheduler.
#include "encoder.h"
#include <utility>

namespace bridge {
struct Timing { uint16_t down_ms, up_ms, gap_ms; };
constexpr Timing kTimings[] = {{20,20,20}, {10,10,10}, {5,5,5}};

class Runner {
 public:
  bool running() const { return running_; }
  bool releasePending() const { return release_pending_; }
  bool fault() const { return fault_; }
  size_t completed() const { return index_; }
  size_t total() const { return plan_.size(); }
  bool clearFault() { if (release_pending_) return false; fault_ = false; return true; }

  bool start(std::vector<Stroke> plan, Timing timing, uint32_t now) {
    if (running_ || finishing_ || release_pending_ || fault_ || plan.empty() || plan.size() > kMaxStrokes ||
        !timing.down_ms || !timing.up_ms) return false;
    // Reject dangerous reports even if a caller bypasses the encoder.
    for (const auto& s : plan) {
      const bool character = s.usage >= 0x04 && s.usage <= 0x38 &&
                             s.usage != 0x28 && s.usage != 0x29 &&
                             s.usage != 0x2a && s.usage != 0x2b && s.usage != 0x32;
      const bool modifiers = s.modifiers == 0 || s.modifiers == kShift ||
                             (s.modifiers == (kCtrl|kShift) && s.usage == 0x18);
      if (!character || !modifiers) return false;
    }
    plan_ = std::move(plan); timing_ = timing; index_ = 0;
    running_ = true; down_ = false; due_ = now;
    return true;
  }

  void cancel(bool is_fault = false) {
    running_ = false; down_ = false; finishing_ = false; release_pending_ = true;
    fault_ = fault_ || is_fault;
    // Never replay a partially completed plan after cancel or disconnect.
    plan_.clear(); index_ = 0;
  }

  // send() returns USB acceptance, not remote delivery; now() is sampled after it.
  template<class Transport> void tick(uint32_t now, Transport& transport) {
    if (release_pending_) {
      if (transport.send(0, 0)) release_pending_ = false;
      return;
    }
    if (!running_ || static_cast<int32_t>(now-due_) < 0) return;
    const auto& s = plan_[index_];
    if (!transport.send(down_ ? 0 : s.modifiers, down_ ? 0 : s.usage)) {
      cancel(true); return;
    }
    const uint32_t sent_at = transport.now();
    if (!down_) { down_ = true; due_ = sent_at + timing_.down_ms; }
    else {
      down_ = false;
      due_ = sent_at + timing_.up_ms + timing_.gap_ms + s.settle_ms;
      ++index_;
      // Keep the final release/settle interval before declaring completion.
      if (index_ == plan_.size()) { finishing_ = true; running_ = false; }
    }
  }

  bool settling(uint32_t now) {
    if (finishing_ && static_cast<int32_t>(now-due_) >= 0) finishing_ = false;
    return finishing_;
  }
 private:
  std::vector<Stroke> plan_;
  Timing timing_{20,20,20};
  size_t index_ = 0;
  uint32_t due_ = 0;
  bool running_ = false, down_ = false, release_pending_ = true, fault_ = false, finishing_ = false;
};
} // namespace bridge
