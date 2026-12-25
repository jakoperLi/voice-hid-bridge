#pragma once
#include "../common/runner.h"
#include <algorithm>
#include <array>
#include <cstring>
#include <string>

namespace voice {
constexpr uint8_t kVersion = 1, kPacket = 20;
constexpr uint16_t kMaxText = 1024;
constexpr uint8_t kEnter = 0x28, kBackspace = 0x2a;
constexpr uint8_t kFastUnicodeSpeed = 3;
constexpr bridge::UnicodeSettle kFastUnicodeSettle{20, 20};
constexpr uint32_t kPairHoldMS = 2000, kConfigTapLimitMS = 650, kBackspacePulseMS = 40;
constexpr uint32_t kBackspaceInitialRepeatMS = 400, kBackspaceRepeatPeriodMS = 90;
enum Mode : uint8_t { Unknown, Hold, Toggle, Configuration, Reserved };
enum Position : uint8_t { InvalidPosition, Center, LeftConfig, RightReserved };
enum Stage : uint8_t { Idle, Starting, Recording, Finalizing, Receiving, Typing, Entering };
enum Result : uint8_t { Okay, Denied, BadFrame, BadState, Encoding, USBError, Cancelled, Timeout, Empty, Unavailable, StorageError };
enum Op : uint8_t { Authenticate = 1, Enroll, Configure, RecordAck, Skip, Begin, Chunk, End, Cancel, SetKey, SetLights, ReadLights, Heartbeat, SetBindings, ReadBindings, ProbeFastTyping, StageShortcuts, SetShortcutBindings, ReadShortcutBindings, ProbeParts = 21, BeginPart };
enum KeyField : uint8_t { VoiceModeField = 1, Key1Field };
enum Key1Action : uint8_t { RepeatBackspace = 1, SingleBackspace, NoBackspace };
enum Light : uint8_t { Off, HoldLight, ToggleLight, ConnectedLight, PairLight,
                       RecordLight, ProcessLight, ReadyLight, ErrorLight, UsbLight };
constexpr uint8_t kBlink = 0x80;
constexpr uint8_t kPalettePages = 5;
enum Action : uint8_t { DefaultAction, Unassigned, Voice, RepeatErase, SingleErase, CancelInput, SwitchMode, PairBLE, SwitchAndPair, Shortcut };
constexpr uint16_t kDefaultBindingColor = 0x8000;

struct BLELease {
  uint32_t connectedAt = 0, activityAt = 0;
  void start(uint32_t now) { connectedAt = activityAt = now; }
  void touch(uint32_t now) { activityAt = now; }
  bool expired(uint32_t now, bool authorized) const {
    return now-(authorized ? activityAt : connectedAt) >= 25000;
  }
};

inline uint32_t readLE(const uint8_t* p, unsigned n) {
  uint32_t v = 0; for (unsigned i = 0; i < n; ++i) v |= uint32_t(p[i]) << (8*i); return v;
}
inline void writeLE(uint8_t* p, uint32_t v, unsigned n) {
  for (unsigned i = 0; i < n; ++i) p[i] = v >> (8*i);
}

constexpr uint16_t rgb5(uint8_t r, uint8_t g, uint8_t b) { return (r << 10) | (g << 5) | b; }

struct Bindings {
  // Storage order: left, center, right. Within each position: Key2, then Key1 (physical pixel order).
  static constexpr size_t kLayoutBytes = 18, kShortcutBytes = 12, kBytes = kLayoutBytes+kShortcutBytes;
  static constexpr uint8_t kPages = (kBytes+3)/4;
  std::array<uint8_t,kBytes> packed{0,0,0x80, 0,0,0x80, 0,0,0x80, 0,0,0x80, 0,0,0x80, 0,0,0x80};
  bool read(const uint8_t* p, size_t n) {
    if (n != kLayoutBytes && n != kBytes) return false;
    for (size_t i=0; i<kLayoutBytes; i+=3) {
      if (p[i] > Shortcut || readLE(p+i+1,2) > kDefaultBindingColor) return false;
      const auto at = shortcutOffset(i);
      if (p[i] == Shortcut) {
        if (n != kBytes || (p[at] & 0xf0) || p[at+1] < 0x04 || p[at+1] > 0x52 ||
            p[at+1] == 0x32 || p[at+1] == 0x39) return false;
      } else if (n == kBytes && (p[at] || p[at+1])) return false;
    }
    std::memcpy(packed.data(),p,n);
    if (n == kLayoutBytes) std::fill(packed.begin()+kLayoutBytes,packed.end(),0);
    return true;
  }
  static constexpr size_t shortcutOffset(size_t entry) { return kLayoutBytes + (entry/3)*2; }
  static size_t offset(Position pos, size_t pixel) {
    return (pos == LeftConfig ? 0 : pos == Center ? 6 : 12) + 3*pixel;
  }
  Action action(Position pos, size_t pixel) const { return static_cast<Action>(packed[offset(pos,pixel)]); }
  uint16_t color(Position pos, size_t pixel) const { return readLE(packed.data()+offset(pos,pixel)+1,2); }
  bridge::Stroke shortcut(Position pos, size_t pixel) const {
    const auto at = shortcutOffset(offset(pos,pixel));
    return {packed[at],packed[at+1],0};
  }
  void preserveLegacyShortcuts(const Bindings& current) {
    for (size_t i=0; i<kLayoutBytes; i+=3) {
      // Legacy readers see shortcuts as unassigned. Preserve entries they leave that way.
      if (packed[i] != Unassigned || current.packed[i] != Shortcut) continue;
      std::copy_n(current.packed.data()+i,3,packed.data()+i);
      const auto at = shortcutOffset(i);
      std::copy_n(current.packed.data()+at,2,packed.data()+at);
    }
  }
};

struct Palette {
  static constexpr size_t kBytes = 18;
  // Hold, toggle, connected, pairing, recording, processing, ready, error, USB offline.
  std::array<uint16_t,kBytes/2> colors{
    rgb5(0,0,16), rgb5(13,0,20), rgb5(0,6,0), rgb5(0,12,26), rgb5(26,0,0),
    rgb5(24,12,0), rgb5(0,22,0), rgb5(24,0,0), rgb5(5,5,5)
  };
  bool read(const uint8_t* p, size_t n) {
    if (n != kBytes) return false;
    auto values = colors;
    for (size_t i = 0; i < values.size(); ++i) {
      values[i] = readLE(p + 2*i, 2);
      if (values[i] > 0x7fff) return false;
    }
    colors = values; return true;
  }
  std::array<uint8_t,kBytes> bytes() const {
    std::array<uint8_t,kBytes> packed{};
    for (size_t i = 0; i < colors.size(); ++i) writeLE(packed.data()+2*i, colors[i], 2);
    return packed;
  }
  uint16_t color(uint8_t lamp) const {
    const auto index = static_cast<size_t>(lamp & ~kBlink);
    return index && index <= colors.size() ? colors[index-1] : 0;
  }
  std::array<uint8_t,kPacket> snapshot(const std::array<uint8_t,2>& lamps) const {
    std::array<uint8_t,kPacket> out{lamps[0], lamps[1]};
    const auto packed = bytes();
    std::memcpy(out.data()+2, packed.data(), packed.size());
    return out;
  }
};
inline uint32_t crc32(const uint8_t* p, size_t n) {
  uint32_t crc = 0xffffffffu;
  while (n--) {
    crc ^= *p++;
    for (unsigned b = 0; b < 8; ++b) crc = (crc >> 1) ^ ((crc & 1) ? 0xedb88320u : 0);
  }
  return ~crc;
}
inline bool decode(const uint8_t* p, size_t size, std::u32string& text) {
  text.clear();
  for (size_t i = 0; i < size;) {
    uint32_t cp = p[i++], min = 0; unsigned rest = 0;
    if (cp >= 0xc2 && cp <= 0xdf) { cp &= 31; min = 0x80; rest = 1; }
    else if (cp >= 0xe0 && cp <= 0xef) { cp &= 15; min = 0x800; rest = 2; }
    else if (cp >= 0xf0 && cp <= 0xf4) { cp &= 7; min = 0x10000; rest = 3; }
    else if (cp >= 0x80) return false;
    if (rest > size-i) return false;
    while (rest--) { const auto b = p[i++]; if ((b & 0xc0) != 0x80) return false; cp = (cp << 6) | (b & 63); }
    if (cp < min || !bridge::allowedScalar(cp)) return false;
    text.push_back(cp);
  }
  return !text.empty();
}

template<class T> struct Stable {
  T value{}, raw{};
  uint32_t changed = 0;
  bool update(T next, uint32_t now, uint32_t ms) {
    if (next != raw) { raw = next; changed = now; }
    if (value == raw || now-changed < ms) return false;
    value = raw; return true;
  }
};

class Controller {
 public:
  Stage stage() const { return stage_; }
  Mode mode() const { return mode_; }
  Mode preferredMode() const { return preferred_; }
  Key1Action key1Action() const { return key1_action_; }
  void restoreMode(uint8_t saved) { selectMode(saved == Toggle ? Toggle : Hold); }
  void restoreKey1(uint8_t saved) {
    key1_action_ = saved == SingleBackspace ? SingleBackspace : saved == NoBackspace ? NoBackspace : RepeatBackspace;
  }
  bool draft() const { return draft_; }
  bool authorized() const { return auth_; }
  Result result() const { return result_; }
  bool pairOpen(uint32_t now) const { return pair_window_ && now-pair_at_ < 60000; }
  void restoreBindings(const Bindings& value) { bindings_ = value; }
  Action action(size_t pixel) const {
    if (position_ == InvalidPosition) return Unassigned;
    const auto configured = bindings_.action(position_,pixel);
    if (configured != DefaultAction) return configured;
    if (position_ == LeftConfig) return pixel == 0 ? SwitchAndPair : Unassigned;
    if (position_ != Center) return Unassigned;
    if (pixel == 0) return Voice;
    return key1_action_ == RepeatBackspace ? RepeatErase : key1_action_ == SingleBackspace ? SingleErase : CancelInput;
  }
  uint16_t lampColor(size_t pixel, uint8_t role, const Palette& palette) const {
    // Pairing and task feedback remain visible even if the idle color was changed.
    if (role == (PairLight|kBlink) || (pixel == 1 && working() &&
        (stage_ != Idle || result_ != Okay || draft_))) return palette.color(role);
    const auto configured = position_ == InvalidPosition ? kDefaultBindingColor : bindings_.color(position_,pixel);
    const auto assigned = action(pixel);
    if (assigned == Unassigned) return 0;
    if (configured != kDefaultBindingColor) return configured;
    if (position_ == Center && bindings_.action(position_,pixel) == DefaultAction) return palette.color(role);
    if (assigned == PairBLE) return palette.color(PairLight);
    if (assigned == CancelInput) return palette.color(ErrorLight);
    if (assigned == RepeatErase || assigned == SingleErase || assigned == Shortcut) return palette.color(ConnectedLight);
    return palette.color(preferred_ == Hold ? HoldLight : ToggleLight);
  }
  void connected(bool yes) {
    if (auth_ || stage_ != Idle) interrupt(Cancelled);
    link_ = yes; auth_ = submit_enabled_ = draft_ = false;
    last_manual_ = 0; ack(0, Okay);
    job_ = last_job_ = 0; result_ = Okay;
  }
  void setAuth(bool yes) { auth_ = yes && link_; }
  void newHostSession() {
    if (!link_) return;
    interrupt(Cancelled);
    last_manual_ = last_job_ = 0;
    result_ = Okay;
    submit_enabled_ = false;
    auth_ = true;
  }
  void enrolled() { pair_window_ = false; draft_ = submit_enabled_ = false; }
  void ack(uint8_t seq, Result r) {
    if (r != Okay || shortcut_commit_seq_ != nextSequence(seq)) shortcut_commit_seq_ = 0;
    ack_ = seq; ack_result_ = r; page_ = UINT8_MAX;
  }
  void interrupt(Result why) {
    if (stage_ == Typing || part_ == Typing || stage_ == Entering || eraseActive()) runner_.cancel();
    part_ = Idle;
    enter_down_ = false; erase_ = ErasePhase::Idle;
    shortcut_commit_seq_ = 0;
    if (stage_ != Idle) finish(why);
    draft_ = submit_after_ = false; gesture_ = false; armed_ = false;
    config_pressed_[0] = config_pressed_[1] = false;
  }

  std::array<uint8_t, kPacket> status(uint32_t now, bool bound) const {
    std::array<uint8_t,kPacket> s{ kVersion, mode_, stage_, uint8_t((auth_?1:0) | (pairOpen(now)?2:0) |
       (draft_?4:0) | (online_?8:0) | (bound?16:0) | (submit_enabled_?32:0) | (key1_action_ << 6)), preferred_, result_ };
    writeLE(s.data()+6, job_, 4); writeLE(s.data()+10, last_job_, 4);
    const uint16_t progress = stage_ == Receiving ? received_ : stage_ == Typing ? runner_.completed() : 0;
    const uint16_t total = stage_ == Receiving ? size_ : stage_ == Typing ? runner_.total() : 0;
    writeLE(s.data()+14, progress, 2); writeLE(s.data()+16, total, 2);
    s[18] = ack_; s[19] = ack_result_; return s;
  }

  // Older macOS GATT caches may omit the dedicated lights characteristic. Put a
  // read-only page in the idle status counters, guarded by the usual sequence ACK.
  Result requestPage(const uint8_t* p, size_t n, Op op) {
    if (!auth_) return Denied;
    const auto pages = op == ReadShortcutBindings ? Bindings::kPages : kPalettePages;
    if (n != 3 || p[0] != op || p[2] >= pages) return BadFrame;
    if (stage_ != Idle) return BadState;
    return Okay;
  }
  Result requestPalettePage(const uint8_t* p, size_t n) { return requestPage(p,n,ReadLights); }
  void palettePage(uint8_t page) { page_ = page; read_op_ = ReadLights; }
  void bindingsPage(uint8_t page, Op op = ReadBindings) { page_ = page; read_op_ = op; }
  std::array<uint8_t,kPacket> statusWithPalette(uint32_t now, bool bound, const Palette& palette) const {
    auto packet = status(now, bound);
    const auto pages = read_op_ == ReadShortcutBindings ? Bindings::kPages : kPalettePages;
    if (auth_ && stage_ == Idle && page_ < pages) {
      const size_t offset = size_t(page_)*4;
      if (read_op_ == ReadLights) {
        const auto bytes = palette.bytes();
        std::memcpy(packet.data()+14,bytes.data()+offset,std::min<size_t>(4,bytes.size()-offset));
      } else {
        const size_t size = read_op_ == ReadBindings ? Bindings::kLayoutBytes : Bindings::kBytes;
        const auto count = std::min<size_t>(4,size-offset);
        std::memcpy(packet.data()+14,bindings_.packed.data()+offset,count);
        if (read_op_ == ReadBindings) {
          for (size_t i=0; i<count; ++i)
            if ((offset+i)%3 == 0 && packet[14+i] == Shortcut) packet[14+i] = Unassigned;
        }
      }
    }
    return packet;
  }

  std::array<uint8_t,2> lights(uint32_t now) const {
    const auto chosen = preferred_ == Hold ? HoldLight : ToggleLight;
    uint8_t mode = working() ? (online_ ? chosen : UsbLight) : Off;
    uint8_t status = auth_ ? ConnectedLight : Off;
    if (pairOpen(now)) { mode = chosen; status = PairLight | kBlink; }
    else if (stage_ == Recording) status = RecordLight;
    else if (stage_ != Idle) status = ProcessLight | kBlink;
    else if (result_ != Okay) status = ErrorLight | kBlink;
    else if (draft_) status = ReadyLight;
    else if (mode_ == Configuration) mode = status = chosen;
    else if (mode_ == Reserved) mode = status = Off;
    return {mode,status};
  }

  template<class Save> Result configureKey(const uint8_t* p, size_t n, bool inputHeld, Save save) {
    if (!auth_) return Denied;
    if (n != 4 || p[0] != SetKey) return BadFrame;
    const auto field = p[2], value = p[3];
    if (!((field == VoiceModeField && (value == Hold || value == Toggle)) ||
          (field == Key1Field && value >= RepeatBackspace && value <= NoBackspace))) return BadFrame;
    if (!canConfigure(inputHeld)) return BadState;
    if ((field == VoiceModeField && value == preferred_) || (field == Key1Field && value == key1_action_)) return Okay;
    if (!save(static_cast<KeyField>(field), value)) return StorageError;
    if (field == VoiceModeField) selectMode(static_cast<Mode>(value));
    else restoreKey1(value);
    return Okay;
  }

  template<class Save> Result configureLights(const uint8_t* p, size_t n, bool inputHeld, Palette& palette, Save save) {
    if (!auth_) return Denied;
    Palette next;
    if (n != kPacket || p[0] != SetLights || !next.read(p+2,n-2)) return BadFrame;
    if (!canConfigure(inputHeld)) return BadState;
    if (next.colors == palette.colors) return Okay;
    if (!save(next.bytes())) return StorageError;
    palette = next; return Okay;
  }

  Result stageShortcuts(const uint8_t* p, size_t n, bool inputHeld) {
    shortcut_commit_seq_ = 0;
    if (!auth_) return Denied;
    if (n != 2+Bindings::kShortcutBytes || p[0] != StageShortcuts || !p[1]) return BadFrame;
    if (!canConfigure(inputHeld)) return BadState;
    std::copy_n(p+2,Bindings::kShortcutBytes,staged_shortcuts_.begin());
    shortcut_commit_seq_ = nextSequence(p[1]);
    return Okay;
  }

  template<class Save> Result configureBindings(const uint8_t* p, size_t n, bool inputHeld, Save save) {
    const auto expected = std::exchange(shortcut_commit_seq_,0);
    if (!auth_) return Denied;
    if (n != kPacket) return BadFrame;
    Bindings next;
    if (p[0] == SetShortcutBindings) {
      if (!expected || p[1] != expected) return BadFrame;
      std::array<uint8_t,Bindings::kBytes> bytes{};
      std::copy_n(p+2,Bindings::kLayoutBytes,bytes.begin());
      std::copy(staged_shortcuts_.begin(),staged_shortcuts_.end(),bytes.begin()+Bindings::kLayoutBytes);
      if (!next.read(bytes.data(),bytes.size())) return BadFrame;
    } else {
      if (p[0] != SetBindings || !next.read(p+2,n-2)) return BadFrame;
      next.preserveLegacyShortcuts(bindings_);
    }
    if (!canConfigure(inputHeld)) return BadState;
    if (next.packed == bindings_.packed) return Okay;
    if (!save(next.packed)) return StorageError;
    interrupt(Cancelled); pair_window_ = false;
    bindings_ = next;
    return Okay;
  }

  Result input(const uint8_t* p, size_t n, uint32_t now, bool caps, bool allowMacHex = false) {
    if (!auth_) return Denied;
    if (n < 2 || n > kPacket) return BadFrame;
    // The transport renews the link lease on success. A heartbeat never touches a job or HID state.
    if (p[0] == Heartbeat) return n == 2 && p[1] != 0 ? Okay : BadFrame;
    if (p[0] == ProbeFastTyping || p[0] == ProbeParts) return n == 2 && p[1] != 0 ? Okay : BadFrame;
    if (p[0] == Configure) {
      if (n != 3 || p[2] > 1) return BadFrame;
      if (stage_ != Idle) return BadState;
      submit_enabled_ = p[2]; return Okay;
    }
    if (n < 6) return BadFrame;
    const uint32_t id = readLE(p+2, 4);
    if (p[0] == Cancel) {
      if (n != 6 || (id && id != job_)) return BadState;
      interrupt(Cancelled); return Okay;
    }
    if (!working() || !online_ || runner_.releasePending()) return Unavailable;
    switch (p[0]) {
      case RecordAck:
        if (n != 6 || id != job_ || (stage_ != Starting && stage_ != Finalizing)) return BadState;
        if (stage_ == Starting) transition(Recording, now);
        return Okay;
      case Skip:
        if (part_ != Idle || n != 7 || !id || id != job_ || stage_ < Starting || stage_ > Finalizing) return BadState;
        if (p[6]) draft_ = false;
        finish(p[6] ? Empty : Okay); return Okay;
      case BeginPart:
      case Begin: {
        // Keep the parent recording job visible while a single child owns
        // the existing receive buffer and USB scheduler.
        const bool part = p[0] == BeginPart;
        if (part_ != Idle) return BadState;
        if (n != (part ? 18 : 14) || !id || p[12] > (allowMacHex ? 3 : 2) || p[13] > kFastUnicodeSpeed) return BadFrame;
        const bool manual = (id & 0x80000000u) != 0;
        const auto length = readLE(p+6, 2);
        if (part) {
          if (!manual || id <= last_manual_ || readLE(p+14,4) != job_ ||
              (stage_ != Recording && stage_ != Finalizing)) return BadState;
        } else if (manual && (stage_ != Idle || id <= last_manual_)) return BadState;
        if (!manual && (stage_ != Finalizing || id != job_)) return BadState;
        if (!length || length > kMaxText || eraseActive()) return BadFrame;
        if (manual) { last_manual_ = id; if (!part) job_ = id; submit_after_ = false; }
        size_ = length; crc_ = readLE(p+8, 4); strategy_ = static_cast<bridge::Mode>(p[12]);
        speed_ = p[13]; received_ = 0;
        if (part) { part_ = Receiving; partAt_ = now; }
        else transition(Receiving, now);
        return Okay;
      }
      case Chunk:
        if (part_ == Receiving ? id != last_manual_ : (stage_ != Receiving || id != job_)) return BadState;
        if (n <= 8 || readLE(p+6, 2) != received_ || n-8 > size_t(size_-received_)) {
          draft_ = false; finish(BadFrame); return BadFrame;
        }
        std::memcpy(bytes_.data()+received_, p+8, n-8); received_ += n-8;
        (part_ == Receiving ? partAt_ : since_) = now; return Okay;
      case End: {
        if (part_ == Receiving ? id != last_manual_ : (stage_ != Receiving || id != job_)) return BadState;
        Result error = Encoding;
        std::u32string text;
        std::vector<bridge::Stroke> plan;
        const bool fast = speed_ == kFastUnicodeSpeed;
        const auto settle = fast ? kFastUnicodeSettle : bridge::kCompatibleUnicodeSettle;
        const auto timing = bridge::kTimings[fast ? 2 : speed_];
        if (n != 6 || received_ != size_ || crc_ != crc32(bytes_.data(), size_)) error = BadFrame;
        else if (!caps && decode(bytes_.data(), size_, text) && bridge::encode(text.c_str(), strategy_, plan, settle)) {
          if (!eraseActive() && runner_.clearFault() && runner_.start(std::move(plan), timing, now)) {
            if (part_ == Receiving) part_ = Typing; else transition(Typing, now);
            return Okay;
          }
          error = USBError;
        }
        draft_ = false; finish(error); return error;
      }
      default: return BadFrame;
    }
  }

  template<class USB> void tick(uint32_t now, Position current, bool key1, bool key2, bool online, USB& usb) {
    if (online_ && !online) { interrupt(USBError); runner_.cancel(); }
    online_ = online;
    sw_.update(current, now, 80);
    const bool c1 = key1_.update(key1, now, 18), c2 = key2_.update(key2, now, 18);
    const bool raw[]{key2,key1}, changed[]{c2,c1};
    const Stable<bool>* keys[]{&key2_,&key1_};
    if (stage_ == Idle && !key1 && !key2 && !key1_.value && !key2_.value &&
        !gesture_ && !eraseActive() && !recovery_ && !config_pressed_[0] && !config_pressed_[1] && sw_.value != position_) {
      position_ = sw_.value;
      mode_ = position_ == Center ? preferred_ : position_ == LeftConfig ? Configuration :
              position_ == RightReserved ? Reserved : Unknown;
      pair_window_ = false; armed_ = false;
    }
    if (pair_window_ && now-pair_at_ >= 60000) pair_window_ = false;
    // Keep a physical recovery path even if both configurable pair actions are removed.
    if (position_ == LeftConfig && key1 && key2 && !recovery_) {
      interrupt(Cancelled); recovery_ = true; recovery_at_ = now; recovery_held_ = true;
    }
    if (recovery_) {
      if (recovery_held_ && (!key1 || !key2)) {
        recovery_held_ = false;
        if (now-recovery_at_ >= kPairHoldMS) { pair_window_ = true; pair_at_ = now; }
      }
      if (!key1 && !key2 && !key1_.value && !key2_.value) recovery_ = false;
      if (online && runner_.releasePending()) runner_.tick(now, usb);
      return;
    }
    if (position_ == InvalidPosition) {
      if (online && runner_.releasePending()) runner_.tick(now, usb);
      return;
    }
    const Action actions[]{action(0), action(1)};
    if (part_ != Idle || (stage_ != Idle && stage_ != Starting && stage_ != Recording)) {
      for (size_t i=0; i<2; ++i) if (raw[i] && (actions[i] == RepeatErase || actions[i] == SingleErase)) {
        interrupt(Cancelled); return;
      }
    }
    if (online && runner_.releasePending()) { runner_.tick(now, usb); return; }
    if (!armed_) {
      if (key1 || key2 || key1_.value || key2_.value) return;
      armed_ = true;
    }
    if ((part_ == Receiving && now-partAt_ >= 5000) || (stage_ == Starting && now-since_ >= 8000) || (stage_ == Recording && now-since_ >= 120000) ||
        (stage_ == Finalizing && now-since_ >= 90000) || (stage_ == Receiving && now-since_ >= 5000)) {
      interrupt(Timeout); return;
    }
    for (size_t i=0; i<2; ++i) {
      const auto a = actions[i];
      if (a == CancelInput && changed[i] && keys[i]->value && (stage_ != Idle || draft_)) {
        interrupt(Cancelled); return;
      }
      if (a != SwitchMode && a != PairBLE && a != SwitchAndPair) continue;
      if (changed[i] && keys[i]->value && stage_ == Idle && !raw[1-i]) {
        config_pressed_[i] = true; config_at_[i] = keys[i]->changed;
      } else if (changed[i] && !keys[i]->value && config_pressed_[i]) {
        config_pressed_[i] = false;
        if (stage_ != Idle || sw_.value != position_) continue;
        const auto duration = keys[i]->changed-config_at_[i];
        if (a != SwitchMode && duration >= kPairHoldMS) { pair_window_ = true; pair_at_ = now; }
        else if (a != PairBLE && duration < kConfigTapLimitMS) selectMode(preferred_ == Hold ? Toggle : Hold);
      }
    }
    if (!online) return;
    if (eraseActive() && !advanceErase(now, raw[back_pixel_], usb)) return;
    if (!eraseActive() && (stage_ == Idle || stage_ == Recording || stage_ == Starting)) {
      for (size_t i=0; i<2; ++i) {
        const auto action = actions[i];
        if (!changed[i] || !keys[i]->value) continue;
        if (action == Shortcut && stage_ == Idle) {
          const auto chord = bindings_.shortcut(position_,i);
          draft_ = false;
          if (!sendKey(usb,chord.usage,chord.modifiers)) return;
        } else if (action == RepeatErase || action == SingleErase) {
          if (!sendKey(usb,kBackspace)) return;
        } else continue;
        erase_ = ErasePhase::FirstDown; back_pixel_ = i; back_repeat_ = action == RepeatErase;
        back_due_ = usb.now()+kBackspacePulseMS;
        break;
      }
    }
    if (!gesture_ && !eraseActive() && (stage_ == Idle || (preferred_ == Toggle && (stage_ == Starting || stage_ == Recording)))) {
      for (size_t i=0; i<2; ++i) if (actions[i] == Voice && changed[i] && keys[i]->value) {
        gesture_ = true; long_ = false; voice_pixel_ = i; pressed_ = now; break;
      }
    }
    if (gesture_ && raw[voice_pixel_] && !long_ && preferred_ == Hold && now-pressed_ >= 300) {
      long_ = true; startRecord(now);
    }
    if (gesture_ && changed[voice_pixel_] && !keys[voice_pixel_]->value) {
      gesture_ = false;
      const auto duration = keys[voice_pixel_]->changed-pressed_;
      if (preferred_ == Hold) {
        if (long_) stopRecord(now, false);
        else if (duration < 180) requestSubmit(now, usb.capsLock());
      } else if (duration >= 650) {
        if (stage_ == Starting || stage_ == Recording) stopRecord(now, submit_enabled_);
        else requestSubmit(now, usb.capsLock());
      } else if (stage_ == Starting || stage_ == Recording) stopRecord(now, false);
      else if (stage_ == Idle) startRecord(now);
    }
    if (stage_ == Typing || part_ == Typing) {
      // Cancel before stepping the queue if Caps Lock changed after preflight.
      if (usb.capsLock()) { interrupt(USBError); return; }
      runner_.tick(now, usb);
      if (runner_.fault()) { interrupt(USBError); return; }
      if (!runner_.running() && !runner_.settling(now)) {
        draft_ = true;
        if (part_ == Typing) {
          part_ = Idle; last_job_ = last_manual_; result_ = Okay;
          return;
        }
        if (submit_after_ && submit_enabled_ && auth_) startEnter(now);
        else finish(Okay);
      }
    }
    if (stage_ == Entering && int32_t(now-enter_due_) >= 0) {
      if (!auth_ || !submit_enabled_ || usb.capsLock() || !usb.send(0, enter_down_ ? 0 : kEnter)) {
        interrupt(USBError); return;
      }
      if (!enter_down_) { enter_down_ = true; enter_due_ = usb.now()+30; }
      else { enter_down_ = false; draft_ = false; finish(Okay); }
    }
  }

 private:
  static uint8_t nextSequence(uint8_t seq) { return seq == UINT8_MAX ? 1 : seq+1; }
  enum class ErasePhase : uint8_t { Idle, FirstDown, RepeatGap, RepeatDown };
  bool eraseActive() const { return erase_ != ErasePhase::Idle; }
  template<class USB> bool sendKey(USB& usb, uint8_t usage, uint8_t modifiers = 0) {
    if (usb.send(modifiers,usage)) return true;
    erase_ = ErasePhase::Idle;
    runner_.cancel(true); draft_ = false; result_ = USBError;
    return false;
  }
  template<class USB> bool advanceErase(uint32_t now, bool held, USB& usb) {
    const bool down = erase_ != ErasePhase::RepeatGap;
    if (!held) {
      if (down && !sendKey(usb,0)) return false;
      erase_ = ErasePhase::Idle;
    } else if (int32_t(now-back_due_) >= 0) {
      // Send real down/up pairs; browser and remote desktop clients may discard OS auto-repeat.
      if (down) {
        const auto period = erase_ == ErasePhase::FirstDown ? kBackspaceInitialRepeatMS : kBackspaceRepeatPeriodMS;
        if (!sendKey(usb,0)) return false;
        erase_ = back_repeat_ ? ErasePhase::RepeatGap : ErasePhase::Idle;
        back_due_ = usb.now()+period-kBackspacePulseMS;
      } else {
        if (!sendKey(usb,kBackspace)) return false;
        erase_ = ErasePhase::RepeatDown;
        back_due_ = usb.now()+kBackspacePulseMS;
      }
    }
    return true;
  }
  bool working() const { return position_ == Center || action(0) == Voice || action(1) == Voice; }
  bool canConfigure(bool inputHeld) const {
    return stage_ == Idle && mode_ != Unknown && !inputHeld && !gesture_ && !eraseActive() && !recovery_ && !config_pressed_[0] && !config_pressed_[1] &&
      !key1_.value && !key2_.value && sw_.raw == position_ && (!online_ || !runner_.releasePending());
  }
  void selectMode(Mode next) {
    if (preferred_ == next) return;
    preferred_ = next;
    if (position_ == Center) mode_ = next;
    // A changed gesture must never submit text left pending under the old gesture.
    draft_ = submit_after_ = false;
    armed_ = false;
  }
  void transition(Stage s, uint32_t now) { stage_ = s; since_ = now; }
  void finish(Result r) { part_ = Idle; last_job_ = job_; job_ = 0; result_ = r; submit_after_ = false; stage_ = Idle; }
  void nextJob() { counter_ = (counter_ % 0x7fffffffu)+1; job_ = counter_; result_ = Okay; }
  void startRecord(uint32_t now) {
    if (!auth_ || eraseActive() || stage_ != Idle) return;
    nextJob(); transition(Starting, now);
  }
  void stopRecord(uint32_t now, bool submit) {
    if (stage_ != Starting && stage_ != Recording) return;
    submit_after_ = submit; transition(Finalizing, now);
  }
  void startEnter(uint32_t now) { enter_down_ = false; enter_due_ = now+80; transition(Entering, now); }
  void requestSubmit(uint32_t now, bool caps) {
    if (stage_ != Idle || !auth_ || !draft_ || !submit_enabled_ || eraseActive() || caps) return;
    nextJob(); startEnter(now);
  }

  bridge::Runner runner_;
  Bindings bindings_;
  std::array<uint8_t,Bindings::kShortcutBytes> staged_shortcuts_{};
  Stable<Position> sw_;
  Stable<bool> key1_, key2_;
  Position position_ = InvalidPosition;
  Mode mode_ = Unknown, preferred_ = Hold;
  Key1Action key1_action_ = RepeatBackspace;
  ErasePhase erase_ = ErasePhase::Idle;
  Stage stage_ = Idle, part_ = Idle;
  uint32_t partAt_ = 0;
  Result result_ = Okay, ack_result_ = Okay;
  bridge::Mode strategy_ = bridge::Mode::Ascii;
  std::array<uint8_t,kMaxText> bytes_{};
  uint32_t since_ = 0, counter_ = 0, job_ = 0, last_job_ = 0, last_manual_ = 0;
  uint32_t pressed_ = 0, crc_ = 0, pair_at_ = 0, enter_due_ = 0, back_due_ = 0;
  uint16_t size_ = 0, received_ = 0;
  uint8_t speed_ = 0, ack_ = 0;
  uint8_t page_ = UINT8_MAX, voice_pixel_ = 0, back_pixel_ = 1, shortcut_commit_seq_ = 0;
  Op read_op_ = ReadLights;
  uint32_t config_at_[2]{}, recovery_at_ = 0;
  bool config_pressed_[2]{}, back_repeat_ = false, recovery_ = false, recovery_held_ = false;
  bool link_ = false, auth_ = false, online_ = false, draft_ = false, submit_enabled_ = false;
  bool submit_after_ = false, enter_down_ = false, gesture_ = false, long_ = false;
  bool pair_window_ = false, armed_ = false;
};
} // namespace voice
