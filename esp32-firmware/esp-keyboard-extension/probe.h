#pragma once
#include "encoder.h"
#include "runner.h"
#include "hid_report_types.h"

namespace bridge {
enum class Command { None, Profile, Speed, Send, Cancel };

// Only the USB output task may access this object. Scan/report events reach it
// through one FIFO; physical reports never compete with a second HID writer.
class Probe {
 public:
  size_t profile() const { return profile_; }
  size_t speed() const { return speed_; }
  bool fault() const { return runner_.fault(); }
  bool busy(uint32_t now) { return requested_ || runner_.running() || runner_.settling(now); }

  void connection(bool online, uint32_t epoch) {
    if (online != online_ || epoch != epoch_) {
      stop();
      online_ = online;
      epoch_ = epoch;
    }
  }

  void scan(size_t keys, Command command, uint32_t now, bool control_release = false) {
    physical_ = keys != 0;
    if (physical_) {
      if (busy(now)) stop();
      released_at_ = now;
      return;
    }
    released_at_ = now;
    if (control_release || command != Command::None) stop();
    switch (command) {
      case Command::Profile: if (!busy(now)) profile_ = (profile_ + 1) % kProfileCount; break;
      case Command::Speed: if (!busy(now)) speed_ = (speed_ + 1) % 3; break;
      case Command::Send:
        // No start on boot, reconnect, key-down or BLE text arrival.
        requested_ = online_ && !runner_.fault();
        break;
      case Command::Cancel:
        stop();
        acknowledge_ = true;
        break;
      default: break;
    }
  }

  template<class Output> void manual(const hid_report_t& report, Output& output) {
    if (!online_) return;  // Never replay offline reports after reconnect.
    if (runner_.running() || requested_) stop();
    if (!release(output)) return;
    // Physical Enter, modifiers, consumer keys and NKRO pass unchanged.
    // A fault blocks injection, not the ordinary keyboard.
    if (full_active_ && report.report_id == 1) {
      hid_report_t empty{}; empty.report_id = 2;
      if (!output.sendReport(empty)) { fail(); return; }
      full_active_ = false;
    }
    if (!full_active_ && report.report_id == 2) {
      // Different report IDs can retain independent host key state.
      hid_report_t empty{}; empty.report_id = 1;
      if (!output.sendReport(empty)) { fail(); return; }
    }
    if (!output.sendReport(report)) { fail(); return; }
    if (report.report_id == 2) full_active_ = true;
  }

  template<class Output> void tick(uint32_t now, bool caps_lock, Output& output) {
    if (!online_ || !release(output)) return;
    if (acknowledge_ && !physical_) {
      runner_.clearFault();
      acknowledge_ = false;
    }
    if (requested_ && !physical_ && static_cast<uint32_t>(now - released_at_) >= 300) {
      requested_ = false;
      if (!caps_lock && !runner_.fault()) {
        std::vector<Stroke> plan;
        const auto& p = kProfiles[profile_];
        if (!encode(p.text, p.mode, plan) || !runner_.start(std::move(plan), kTimings[speed_], now)) fail();
      }
    }
    Synthetic<Output> synthetic{output};
    const bool was_fault = runner_.fault();
    runner_.tick(now, synthetic);
    if (runner_.fault() && !was_fault) full_release_ = true;
    runner_.settling(now);
  }

 private:
  template<class Output> struct Synthetic {
    Output& output;
    uint32_t now() const { return output.now(); }
    bool send(uint8_t modifiers, uint8_t usage) {
      hid_report_t report{}; report.report_id = 1;
      report.keyboard_report.modifier = modifiers;
      report.keyboard_report.keycode[0] = usage;
      return output.sendReport(report);
    }
  };
  void stop() { requested_ = false; runner_.cancel(); full_release_ = true; }
  void fail() { requested_ = false; runner_.cancel(true); full_release_ = true; }
  template<class Output> bool release(Output& output) {
    if (full_release_) {
      hid_report_t empty{}; empty.report_id = 2;
      if (!output.sendReport(empty)) return false;
      full_release_ = false; full_active_ = false;
    }
    Synthetic<Output> synthetic{output};
    if (runner_.releasePending()) runner_.tick(output.now(), synthetic);
    return !runner_.releasePending();
  }
  Runner runner_;
  size_t profile_ = 0, speed_ = 0;
  uint32_t epoch_ = 0, released_at_ = 0;
  bool online_ = false, physical_ = true, requested_ = false;
  bool full_release_ = true, full_active_ = false, acknowledge_ = false;
};

// Decode clean Fn+F6..F9 chords using base-layer usages, independent of scan
// ordering. A command is emitted only once, when every physical key is up.
class Chords {
 public:
  bool scan(const uint16_t* usages, size_t count, uint16_t fn, Command& action) {
    action = Command::None;
    bool has_fn = false, other = false;
    size_t controls = 0;
    Command candidate = Command::None;
    for (size_t i = 0; i < count; ++i) {
      const auto u = usages[i];
      if (u == fn) has_fn = true;
      else if (u >= 0x3f && u <= 0x42) { // F6, F7, F8, F9
        ++controls;
        candidate = static_cast<Command>(1 + u - 0x3f);
      } else other = true;
    }
    if (!consuming_ && has_fn && controls == 1 && !other && count == 2) {
      consuming_ = true; pending_ = candidate;
    }
    if (!consuming_) return false;
    if (other || controls > 1 || (controls == 1 && candidate != pending_)) {
      pending_ = Command::None;  // Ambiguous chords never send text.
    }
    if (count == 0) {
      action = pending_; consuming_ = false; pending_ = Command::None;
      return true;
    }
    if (other) { consuming_ = false; return false; }
    return true;
  }
 private:
  bool consuming_ = false;
  Command pending_ = Command::None;
};
}  // namespace bridge
