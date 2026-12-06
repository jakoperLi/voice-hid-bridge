#include "encoder.h"
#include "runner.h"
#include "controls.h"
#include <cassert>
#include <iostream>
#include <string>
#include <vector>
using namespace bridge;

struct Report { uint32_t at; uint8_t mod, key; };
struct FakeUsb {
  std::vector<Report> reports;
  bool accept = true;
  uint32_t clock = 0, latency = 0;
  uint32_t now() const { return clock; }
  bool send(uint8_t mod, uint8_t key) {
    clock += latency;
    if (!accept) return false;
    reports.push_back({clock,mod,key}); return true;
  }
  void tick(Runner& r, uint32_t at) { clock = at; r.tick(at,*this); }
};

// Independent USB-US layout oracle used to recover what the host would see.
char decode(uint8_t key, uint8_t mod) {
  assert(mod == 0 || mod == kShift);
  const bool shift = mod == kShift;
  if (key >= 4 && key <= 29) return (shift ? 'A' : 'a')+key-4;
  if (key >= 30 && key <= 39) return (shift ? "!@#$%^&*()" : "1234567890")[key-30];
  switch(key) {
    case 44: return ' '; case 45: return shift ? '_' : '-'; case 46: return shift ? '+' : '=';
    case 47: return shift ? '{' : '['; case 48: return shift ? '}' : ']'; case 49: return shift ? '|' : '\\';
    case 51: return shift ? ':' : ';'; case 52: return shift ? '"' : '\''; case 53: return shift ? '~' : '`';
    case 54: return shift ? '<' : ','; case 55: return shift ? '>' : '.'; case 56: return shift ? '?' : '/';
    default: assert(false); return 0;
  }
}

std::u32string interpret(const std::vector<Stroke>& plan) {
  std::u32string result; bool unicode = false; uint32_t cp = 0; size_t digits = 0;
  for (const auto& s : plan) {
    assert(s.usage != 0x28 && s.usage != 0x58); // Main and keypad Enter.
    if (s.modifiers == (kCtrl|kShift)) {
      assert(!unicode && s.usage == 0x18 && s.settle_ms >= 200);
      unicode = true; cp = 0; digits = 0; continue;
    }
    const char c = decode(s.usage,s.modifiers);
    if (!unicode) { result.push_back(c); continue; }
    if (c == ' ') {
      assert(digits && s.settle_ms >= 100); result.push_back(cp); unicode = false;
    } else {
      assert((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'));
      cp = cp*16 + (c <= '9' ? c-'0' : c-'a'+10); ++digits;
    }
  }
  assert(!unicode); return result;
}

void test_encoding() {
  Stroke stroke{};
  for (char32_t c=0x20; c<0x7f; ++c) {
    assert(asciiStroke(c,stroke)); assert(static_cast<char32_t>(decode(stroke.usage,stroke.modifiers)) == c);
  }
  std::vector<Stroke> p;
  for (const auto& profile : kProfiles) {
    assert(encode(profile.text,profile.mode,p)); assert(interpret(p) == profile.text);
  }
  assert(encode(U"中",Mode::GtkAll,p));
  assert(p.size()==6 && p[1].usage==33 && p[2].usage==8 && p[3].usage==31 && p[4].usage==7);
  for (auto mode : {Mode::Ascii,Mode::GtkHybrid,Mode::GtkAll}) {
    for (char32_t c : {U'\n',U'\r',U'\t',U'\x1b',U'\x7f',U'\x85',U'\u2028',U'\u2029',char32_t(0xd800),char32_t(0x110000)}) {
      char32_t text[] = {U'a',c,0}; assert(!encode(text,mode,p) && p.empty());
    }
  }
  assert(!encode(U"abc中",Mode::Ascii,p) && p.empty());
  assert(!encode(nullptr,Mode::GtkAll,p)); assert(!encode(U"",Mode::Ascii,p));
  std::u32string longText(kMaxStrokes+1,U'a'); assert(!encode(longText.c_str(),Mode::Ascii,p) && p.empty());
  assert(encode(U"\U0001f642",Mode::GtkAll,p)); assert(interpret(p)==U"\U0001f642");
}

void test_runner() {
  Runner r; FakeUsb usb; std::vector<Stroke> p;
  assert(encode(U"AA",Mode::Ascii,p));
  assert(!r.start(p,kTimings[0],0)); // Boot release must succeed first.
  usb.tick(r,0); assert(!r.releasePending());
  assert(!r.start({{0,0x28,0}},kTimings[0],0));
  assert(!r.start({{kCtrl,0x04,0}},kTimings[0],0));
  assert(!r.start({{0,0x58,0}},kTimings[0],0));
  assert(r.start(p,kTimings[0],0));
  for (uint32_t t=0; t<300; ++t) usb.tick(r,t);
  assert(!r.running() && !r.settling(300)); assert(usb.reports.size()==5);
  assert(usb.reports[1].key==4 && usb.reports[2].key==0 && usb.reports[3].key==4 && usb.reports[4].key==0);
  assert(usb.reports[2].at-usb.reports[1].at>=20);
  assert(usb.reports[3].at-usb.reports[2].at>=40);

  // Clock wrapping and blocking transport latency must preserve minimum dwell.
  Runner wrap; FakeUsb slow; slow.latency=8; slow.tick(wrap,0xfffffff0);
  assert(wrap.start(p,kTimings[2],0xfffffff8));
  for (uint32_t t=0; t<100; ++t) slow.tick(wrap,0xfffffff8+t);
  assert(!wrap.running());
  for (size_t i=2; i<slow.reports.size(); ++i) assert(slow.reports[i].at-slow.reports[i-1].at >= 5);

  // Failure after a key-down: discard remainder, retry releases, never replay.
  Runner fail; FakeUsb broken; broken.tick(fail,0);
  assert(fail.start(p,kTimings[0],0)); broken.tick(fail,0);
  broken.accept=false; broken.tick(fail,20);
  assert(fail.fault() && fail.releasePending() && !fail.running());
  assert(!fail.clearFault()); broken.tick(fail,21);
  broken.accept=true; broken.tick(fail,22);
  assert(broken.reports.back().key==0 && !fail.releasePending());
  for (uint32_t t=23; t<300; ++t) broken.tick(fail,t);
  assert(broken.reports.size()==3 && !fail.start(p,kTimings[0],300));
  assert(fail.clearFault() && fail.start(p,kTimings[0],300));

  // Stop between chord down/up; reconnection can send only a release.
  Runner cancel; FakeUsb plug; plug.tick(cancel,0);
  assert(encode(U"中",Mode::GtkAll,p)); assert(cancel.start(p,kTimings[0],0));
  plug.tick(cancel,0); assert(plug.reports.back().mod==(kCtrl|kShift));
  cancel.cancel(); plug.accept=false; plug.tick(cancel,1);
  plug.accept=true; plug.tick(cancel,1000);
  for (uint32_t t=1001; t<2000; ++t) plug.tick(cancel,t);
  assert(plug.reports.size()==3 && plug.reports.back().key==0 && plug.reports.back().mod==0);
}

void unlock(Controls& c,uint32_t base=0) {
  c.tick(base,false,false,true,false); c.tick(base+300,false,false,true,false); assert(!c.inhibited());
}
void test_controls() {
  Controls c;
  assert(c.tick(0,false,true,true,false)==Action::None);
  assert(c.tick(2000,false,true,true,false)==Action::None); // Held through boot never sends.
  unlock(c,2100);
  assert(c.tick(2500,false,true,true,false)==Action::None);
  assert(c.tick(2525,false,true,true,false)==Action::None);
  c.tick(2600,false,false,true,false);
  assert(c.tick(2625,false,false,true,false)==Action::Send);
  c.tick(2700,true,false,true,false); c.tick(2725,true,false,true,false);
  c.tick(2800,false,false,true,false); assert(c.tick(2825,false,false,true,false)==Action::NextProfile);
  c.tick(2900,true,false,true,false); c.tick(2925,true,false,true,false);
  c.tick(4000,false,false,true,false); assert(c.tick(4025,false,false,true,false)==Action::NextSpeed);
  c.tick(4100,false,true,true,false); c.tick(4125,false,true,true,false);
  c.tick(5200,false,false,true,false); assert(c.tick(5225,false,false,true,false)==Action::Cancel);
  assert(c.tick(5300,true,false,true,true)==Action::Cancel); // Raw stop, no debounce delay.
  assert(c.inhibited()); c.tick(5400,false,false,true,false); c.tick(5425,false,false,true,false);
  assert(c.inhibited()); c.tick(5700,false,false,true,false); assert(!c.inhibited());
  assert(c.tick(5800,true,true,true,false)==Action::Cancel);
  assert(c.tick(5801,true,true,true,false)==Action::None);
  c.tick(5900,false,true,true,false); c.tick(6000,false,false,true,false);
  assert(c.tick(6300,false,false,true,false)==Action::None);
  assert(c.tick(6400,false,false,false,false)==Action::None && c.inhibited());
  unlock(c,6500);
  // Bouncing shorter than 25 ms does not create a send.
  for (uint32_t t=6900; t<6990; t+=10) assert(c.tick(t,false,(t/10)%2,true,false)==Action::None);
}

int main() {
  test_encoding(); std::cout << "PASS: printable US layout, Unicode plans, control rejection, preflight limits\n";
  test_runner(); std::cout << "PASS: report timing, wraparound, failures, cancel, release, no replay\n";
  test_controls(); std::cout << "PASS: boot gate, debounce, short/long press, immediate stop, reconnect gate\n";
}
