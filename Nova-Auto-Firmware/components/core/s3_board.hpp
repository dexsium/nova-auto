#pragma once
#include <cstddef>
namespace nova::s3 {
inline constexpr char name[] = "ESP32-S3-DevKitC-1-N16R8";
// Only pins on the headers that are not boot straps, storage, console,
// USB, JTAG, optional 32 kHz crystal, or RGB on either revision.
constexpr bool external(int gpio) {
  return gpio == -1 ||
         (gpio >= 1 && gpio <= 18 && gpio != 3 && gpio != 15 && gpio != 16) ||
         gpio == 21 || gpio == 47;
}
constexpr bool wakeup(int gpio) { return external(gpio) && gpio <= 21; }
constexpr bool capacity(size_t flash, size_t psram) {
  return flash == 16u * 1048576u && psram == 8u * 1048576u;
}
static_assert(!external(35) && !external(36) && !external(37));
static_assert(!external(19) && !external(20) && !external(43) && !external(44));
static_assert(!external(0) && !external(3) && !external(45) && !external(46));
static_assert(external(8) && external(9) && external(17) && external(18) &&
              wakeup(4));
} // namespace nova::s3
