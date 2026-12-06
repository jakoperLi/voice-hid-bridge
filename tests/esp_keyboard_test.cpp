#include "probe.h"
#include <cassert>
#include <iostream>
#include <vector>

struct Output {
  uint32_t clock = 0;
  bool ok = true;
  std::vector<hid_report_t> reports;
  uint32_t now() const { return clock; }
  bool sendReport(const hid_report_t& r) { if (!ok) return false; reports.push_back(r); return true; }
};
using bridge::Command;
void advance(bridge::Probe& p, Output& o, uint32_t ms, bool caps = false) {
  for (uint32_t i = 0; i < ms; ++i) { ++o.clock; p.tick(o.clock, caps, o); }
}
hid_report_t key(uint8_t usage, uint8_t mods = 0) {
  hid_report_t r{}; r.report_id = 1; r.keyboard_report.modifier = mods; r.keyboard_report.keycode[0] = usage; return r;
}
void assertNoAutomaticEnter(const Output& o) {
  for (const auto& r : o.reports) if (r.report_id == 1) assert(r.keyboard_report.keycode[0] != 0x28);
}

int main() {
  {
    bridge::Probe p; Output o;
    p.connection(true, 0); advance(p, o, 1000);
    for (const auto& r : o.reports) if (r.report_id == 1) assert(r.keyboard_report.keycode[0] == 0);
    o.reports.clear();
    p.scan(2, Command::None, o.clock); p.scan(0, Command::Send, o.clock, true);
    advance(p, o, 299); assert(!o.reports.empty());
    for (const auto& r : o.reports) if (r.report_id == 1) assert(r.keyboard_report.keycode[0] == 0);
    advance(p, o, 2000);
    assert(!p.busy(o.clock)); assertNoAutomaticEnter(o);
    size_t presses = 0;
    for (const auto& r : o.reports) if (r.report_id == 1 && r.keyboard_report.keycode[0]) ++presses;
    assert(presses == 15);
  }
  {
    bridge::Probe p; Output o; p.connection(true, 0); advance(p, o, 1);
    p.scan(0, Command::Send, o.clock); advance(p, o, 301);
    assert(p.busy(o.clock));
    p.scan(1, Command::None, o.clock); p.manual(key(0x28, 0x01), o);
    assert(!p.busy(o.clock));
    assert(o.reports.back().keyboard_report.keycode[0] == 0x28);
    assert(o.reports.back().keyboard_report.modifier == 1);
    auto count = o.reports.size(); advance(p, o, 2000); assert(o.reports.size() == count);
    p.scan(0, Command::None, o.clock); p.manual(key(0), o);
  }
  {
    bridge::Probe p; Output o; p.connection(true, 0); advance(p, o, 1);
    p.scan(0, Command::Send, o.clock); advance(p, o, 301);
    p.connection(false, 1); p.manual(key(0x04), o);
    p.connection(true, 1); o.reports.clear(); advance(p, o, 3000);
    for (const auto& r : o.reports) if (r.report_id == 1) assert(r.keyboard_report.keycode[0] == 0);
    // A disconnect/reconnect entirely between task polls also drops the plan.
    p.scan(0, Command::Send, o.clock); advance(p, o, 301);
    p.connection(true, 2); o.reports.clear(); advance(p, o, 3000);
    for (const auto& r : o.reports) if (r.report_id == 1) assert(r.keyboard_report.keycode[0] == 0);
  }
  {
    bridge::Probe p; Output o; p.connection(true, 0); advance(p, o, 1);
    p.scan(0, Command::Send, o.clock); advance(p, o, 299);
    o.ok = false; advance(p, o, 2); assert(p.fault());
    o.ok = true; advance(p, o, 10);
    hid_report_t nkro{}; nkro.report_id = 2; nkro.keyboard_full_key_report.modifier = 0x02;
    nkro.keyboard_full_key_report.keycode[0] = 0x7f;
    p.scan(8, Command::None, o.clock); p.manual(nkro, o);
    assert(o.reports[o.reports.size()-2].report_id == 1);
    assert(o.reports[o.reports.size()-2].keyboard_report.modifier == 0);
    auto count = o.reports.size(); advance(p, o, 100);
    assert(o.reports.size() == count);  // No repeated clears of a held manual NKRO report.
    p.manual(key(0x04, 2), o);
    assert(o.reports[count].report_id == 2 && o.reports[count].keyboard_full_key_report.modifier == 0);
    assert(o.reports.back().keyboard_report.modifier == 2);
    p.scan(0, Command::Cancel, o.clock, true); advance(p, o, 10); assert(!p.fault());
  }
  {
    bridge::Probe p; Output o; p.connection(true, 0); advance(p, o, 1);
    p.scan(0, Command::Send, o.clock); advance(p, o, 1000, true);
    assert(!p.busy(o.clock));
    for (const auto& r : o.reports) if (r.report_id == 1) assert(r.keyboard_report.keycode[0] == 0);
    p.scan(0, Command::Send, o.clock); advance(p, o, 100);
    p.scan(1, Command::None, o.clock); advance(p, o, 1000); assert(!p.busy(o.clock));
  }
  {
    bridge::Probe p; Output o; p.connection(true, 0); advance(p, o, 1);
    p.scan(0, Command::Profile, o.clock); // Single Chinese character.
    p.scan(0, Command::Send, o.clock); advance(p, o, 300);
    assert(o.reports.back().keyboard_report.modifier == (bridge::kCtrl | bridge::kShift));
    assert(o.reports.back().keyboard_report.keycode[0] == 0x18);
    p.scan(1, Command::None, o.clock); p.manual(key(0x04, bridge::kCtrl), o);
    assert(!p.busy(o.clock));
    assert(o.reports.back().keyboard_report.modifier == bridge::kCtrl);
    assert(o.reports.back().keyboard_report.keycode[0] == 0x04);
    auto count = o.reports.size(); advance(p, o, 2000); assert(count == o.reports.size());
    // Holding a physical modifier cannot start an automatic sequence.
    p.scan(1, Command::Send, o.clock); advance(p, o, 2000);
    assert(count == o.reports.size());
  }
  {
    bridge::Chords c; Command a; constexpr uint16_t fn = 0x5221;
    const uint16_t press[] = {0x41, fn};
    assert(c.scan(press, 2, fn, a) && a == Command::None);
    assert(c.scan(&fn, 1, fn, a) && a == Command::None);
    assert(c.scan(nullptr, 0, fn, a) && a == Command::Send);
    assert(!c.scan(nullptr, 0, fn, a) && a == Command::None);
    const uint16_t ambiguous[] = {fn, 0x41, 0x42};
    c.scan(press, 2, fn, a); c.scan(ambiguous, 3, fn, a);
    assert(c.scan(nullptr, 0, fn, a) && a == Command::None);
    c.scan(press, 2, fn, a); c = bridge::Chords{}; // Disconnect invalidates held chords.
    assert(!c.scan(nullptr, 0, fn, a) && a == Command::None);
  }
  std::cout << "ESP-KeyBoard arbitration tests passed\n";
}
