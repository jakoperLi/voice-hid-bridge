#include "receipt.h"
#include <algorithm>
#include <cassert>
#include <cstdio>
#include <string>
#include <vector>

using ble_probe::Receiver;
using ble_probe::State;
using ble_probe::readLE;

int main() {
  // CRC oracle: zlib.crc32 of this identical UTF-8 byte sequence.
  const std::string text = u8"中文测试 Scala NoC RC32 Kalman — 你好，DualKey ☕\n第二行 dependency / package";
  const uint8_t begin[] = {1, 0x78, 0x56, 0x34, 0x12, uint8_t(text.size()), 0};
  const uint8_t end[] = {3, 0x78, 0x56, 0x34, 0x12};
  auto data = [&](size_t offset) {
    std::vector<uint8_t> frame{2, 0x78, 0x56, 0x34, 0x12, uint8_t(offset), 0};
    frame.insert(frame.end(), text.begin() + offset, text.begin() + std::min(offset + 13, text.size()));
    return frame;
  };
  auto state = [](const Receiver& r) { return static_cast<State>(r.receipt()[1]); };
  Receiver r;
  assert(state(r) == State::Idle);
  r.write(begin, sizeof begin);
  for (size_t offset = 0; offset < text.size(); offset += 13) {
    const auto frame = data(offset);
    r.write(frame.data(), frame.size());
  }
  r.write(end, sizeof end);
  auto pass = r.receipt();
  assert(state(r) == State::Complete && pass[0] == 1);
  assert(readLE(pass.data() + 2, 4) == 0x12345678 && readLE(pass.data() + 6, 2) == text.size());
  r.write(end, sizeof end);
  assert(r.receipt() == pass); // Completion is stable; no second transaction.

  r.reset();
  r.write(begin, sizeof begin);
  r.write(end, sizeof end);
  assert(state(r) == State::Rejected); // Missing data cannot pass.
  r.reset();
  r.write(begin, sizeof begin);
  auto bad = data(13);
  r.write(bad.data(), bad.size());
  assert(state(r) == State::Rejected); // A gap is rejected.
  r.reset();
  r.write(begin, sizeof begin);
  const auto first = data(0);
  r.write(first.data(), first.size());
  r.write(first.data(), first.size());
  assert(state(r) == State::Rejected); // Duplicate data is rejected.
  r.reset();
  r.write(begin, sizeof begin);
  auto wrong = first;
  wrong[1] ^= 1;
  r.write(wrong.data(), wrong.size());
  assert(state(r) == State::Rejected); // Old or unrelated packet.
  r.reset();
  assert(state(r) == State::Idle && r.receipt()[2] == 0 && r.receipt()[6] == 0);
  std::printf("%zu %08x\n", text.size(), readLE(pass.data() + 8, 4));
}
