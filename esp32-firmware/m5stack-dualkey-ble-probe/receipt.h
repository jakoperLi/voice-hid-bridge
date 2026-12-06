#pragma once
#include <array>
#include <cstddef>
#include <cstdint>

namespace ble_probe {
constexpr size_t kFrameMax = 20;
constexpr uint16_t kTextMax = 2048;
enum class State : uint8_t { Idle, Receiving, Complete, Rejected };

inline uint32_t readLE(const uint8_t* p, unsigned length) {
  uint32_t n = 0;
  for (unsigned i = 0; i < length; ++i) n |= uint32_t(p[i]) << (8 * i);
  return n;
}

class Receiver {
 public:
  void reset() { *this = Receiver{}; }

  void write(const uint8_t* p, size_t n) {
    if (state_ == State::Complete || state_ == State::Rejected) return;
    if (n < 5 || n > kFrameMax) return reject();
    const uint32_t id = readLE(p + 1, 4);
    if (state_ == State::Idle) {
      id_ = id;
      if (p[0] != 1 || n != 7 || id == 0) return reject();
      size_ = readLE(p + 5, 2);
      if (size_ == 0 || size_ > kTextMax) return reject();
      state_ = State::Receiving;
      return;
    }
    if (id != id_) return reject();
    if (p[0] == 3 && n == 5 && received_ == size_) {
      state_ = State::Complete;
      return;
    }
    if (p[0] != 2 || n <= 7 || readLE(p + 5, 2) != received_ ||
        n - 7 > size_t(size_ - received_)) return reject();
    for (size_t i = 7; i < n; ++i) {
      crc_ ^= p[i];
      for (unsigned bit = 0; bit < 8; ++bit) {
        crc_ = (crc_ >> 1) ^ ((crc_ & 1) ? 0xedb88320u : 0);
      }
    }
    received_ += n - 7;
  }

  std::array<uint8_t, 12> receipt() const {
    std::array<uint8_t, 12> r{1, static_cast<uint8_t>(state_)};
    for (unsigned i = 0; i < 4; ++i) r[2 + i] = id_ >> (8 * i);
    for (unsigned i = 0; i < 2; ++i) r[6 + i] = received_ >> (8 * i);
    const uint32_t crc = state_ == State::Complete ? ~crc_ : 0;
    for (unsigned i = 0; i < 4; ++i) r[8 + i] = crc >> (8 * i);
    return r;
  }

 private:
  void reject() { state_ = State::Rejected; }
  State state_ = State::Idle;
  uint32_t id_ = 0, crc_ = 0xffffffffu;
  uint16_t size_ = 0, received_ = 0;
};
}  // namespace ble_probe
