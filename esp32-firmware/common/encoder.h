#pragma once
// Shared by the C147 sketches, the ESP-KeyBoard extension, and host tests.
#include <cstddef>
#include <cstdint>
#include <vector>

namespace bridge {
constexpr uint8_t kCtrl = 0x01, kShift = 0x02, kOption = 0x04;
// USB HID usage IDs, not Arduino's ASCII-oriented key constants.
struct Stroke { uint8_t modifiers; uint8_t usage; uint16_t settle_ms; bool keepOption = false; };
enum class Mode { Ascii, GtkHybrid, GtkAll, MacHex };
struct UnicodeSettle { uint16_t prepare_ms, commit_ms; };
constexpr UnicodeSettle kCompatibleUnicodeSettle{200, 100};
constexpr size_t kMaxStrokes = 2048;

inline bool asciiStroke(char32_t c, Stroke& out) {
  out = {0, 0, 0};
  if (c >= U'a' && c <= U'z') out.usage = 0x04 + c - U'a';
  else if (c >= U'A' && c <= U'Z') { out.usage = 0x04 + c - U'A'; out.modifiers = kShift; }
  else if (c >= U'1' && c <= U'9') out.usage = 0x1e + c - U'1';
  else if (c == U'0') out.usage = 0x27;
  else {
    static constexpr char plain[] = " -=[]\\;\x27`,./";
    static constexpr char shifted[] = "_+{}|:\"~<>?";
    static constexpr uint8_t usages[] = {0x2c,0x2d,0x2e,0x2f,0x30,0x31,0x33,0x34,0x35,0x36,0x37,0x38};
    for (size_t i = 0; i < sizeof(plain)-1; ++i) {
      if (c == static_cast<char32_t>(plain[i])) { out.usage = usages[i]; return true; }
    }
    for (size_t i = 0; i < sizeof(shifted)-1; ++i) {
      if (c == static_cast<char32_t>(shifted[i])) { out = {kShift, usages[i+1], 0}; return true; }
    }
    static constexpr char digits[] = "!@#$%^&*()";
    for (size_t i = 0; i < 10; ++i) {
      if (c == static_cast<char32_t>(digits[i])) { out = {kShift, static_cast<uint8_t>(i == 9 ? 0x27 : 0x1e + i), 0}; return true; }
    }
    return false;  // Includes Tab, CR, LF, Esc and all other controls.
  }
  return true;
}

inline bool allowedScalar(char32_t c) {
  return c >= 0x20 && c <= 0x10ffff && !(c >= 0x7f && c <= 0x9f) &&
         !(c >= 0xd800 && c <= 0xdfff) && c != 0x2028 && c != 0x2029;
}

// All-or-nothing preflight: an invalid character never leaves a partial plan.
inline bool encode(const char32_t* text, Mode mode, std::vector<Stroke>& plan,
                   UnicodeSettle settle = kCompatibleUnicodeSettle) {
  plan.clear();
  if (!text) return false;
  for (const char32_t* p = text; *p; ++p) {
    if (!allowedScalar(*p)) { plan.clear(); return false; }
    Stroke stroke{};
    if (*p < 0x7f && mode != Mode::GtkAll) {
      if (!asciiStroke(*p, stroke)) { plan.clear(); return false; }
      plan.push_back(stroke);
    } else if (mode == Mode::MacHex) {
      // Unicode Hex Input consumes four hex digits per UTF-16 unit. Keep
      // Option down across a surrogate pair, release after each scalar.
      auto unit = [&](uint16_t value, bool more) {
        for (int shift = 12; shift >= 0; shift -= 4) {
          asciiStroke(U"0123456789abcdef"[(value >> shift) & 15], stroke);
          const bool hold = more || shift != 0;
          plan.push_back({kOption, stroke.usage, uint16_t(hold ? 0 : 10), hold});
        }
      };
      if (*p <= 0xffff) unit(uint16_t(*p), false);
      else {
        const uint32_t v = *p - 0x10000;
        unit(0xd800 + (v >> 10), true);
        unit(0xdc00 + (v & 1023), false);
      }
    } else {
      if (mode == Mode::Ascii) { plan.clear(); return false; }
      // One atomic Ctrl+Shift+u report, then release before the hex digits.
      plan.push_back({static_cast<uint8_t>(kCtrl|kShift), 0x18, settle.prepare_ms});
      char32_t digits[6]; size_t n = 0;
      uint32_t value = static_cast<uint32_t>(*p);
      do { digits[n++] = U"0123456789abcdef"[value & 15]; value >>= 4; } while (value);
      while (n) { asciiStroke(digits[--n], stroke); plan.push_back(stroke); }
      plan.push_back({0, 0x2c, settle.commit_ms});  // Commit with Space, never Enter.
    }
    if (plan.size() > kMaxStrokes) { plan.clear(); return false; }
  }
  return !plan.empty();
}

struct Profile { const char* name; const char32_t* text; Mode mode; uint8_t r,g,b; };
constexpr Profile kProfiles[] = {
  {"ASCII hello", U"Hello World 123", Mode::Ascii, 0,0,24},
  {"GTK U+4E2D", U"中", Mode::GtkAll, 20,0,24},
  {"GTK Chinese", U"中文测试", Mode::GtkAll, 0,24,24},
  {"GTK hybrid", U"中文 Scala RC32 NoC Kalman 123", Mode::GtkHybrid, 24,12,0},
  {"GTK all codepoints", U"中文 Scala RC32 NoC Kalman 123", Mode::GtkAll, 24,0,12},
  {"ASCII code symbols", U"aA zZ 09 !@#$%^&*()_+-=[]{};:'\",.<>/?\\|`~", Mode::Ascii, 12,24,0},
  {"ASCII numbered stress", U"[01]Aa01 [02]Bb02 [03]Cc03 [04]Dd04 [05]Ee05 [06]Ff06 [07]Gg07 [08]Hh08 [09]Ii09 [10]Jj10", Mode::Ascii, 12,12,24}
};
constexpr size_t kProfileCount = sizeof(kProfiles)/sizeof(kProfiles[0]);
} // namespace bridge
