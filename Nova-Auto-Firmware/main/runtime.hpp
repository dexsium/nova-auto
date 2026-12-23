#pragma once
#include "engine.hpp"
#include "esp_log.h"
#include "esp_random.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "nvs.h"
#include "s3_board.hpp"
#include "sdkconfig.h"
#include <atomic>
namespace nova {
#ifdef NOVA_SIMULATION
constexpr bool simulated = true;
#else
constexpr bool simulated = false;
#endif
#if CONFIG_IDF_TARGET_ESP32S3
#if !CONFIG_SPIRAM_MODE_OCT || !CONFIG_SPIRAM_USE_CAPS_ALLOC ||                \
    !CONFIG_SPIRAM_MEMTEST || !CONFIG_ESPTOOLPY_FLASHSIZE_16MB ||              \
    NOVA_FLASH != 16
#error "ESP32-S3 N16R8 requires 16MB flash and Octal PSRAM with boot test"
#endif
inline constexpr auto &board = s3::name;
#elif NOVA_FLASH == 16
constexpr char board[] = "ESP32-WROOM-32E-N16";
#elif NOVA_FLASH == 8
constexpr char board[] = "ESP32-WROOM-32E-N8";
#else
constexpr char board[] = "ESP32-WROOM-32E-N4";
#endif
inline Sec seconds() { return esp_timer_get_time() / 1000000; }
inline void waitMs(unsigned ms) { vTaskDelay(pdMS_TO_TICKS(ms)); }
extern SystemManager sys;
struct BoardProfile {
  int sda = CONFIG_NOVA_SDA, scl = CONFIG_NOVA_SCL, rx = CONFIG_NOVA_RX,
      tx = CONFIG_NOVA_TX;
  int can_rx = CONFIG_NOVA_CAN_RX, can_tx = CONFIG_NOVA_CAN_TX,
      bus_kbit = CONFIG_NOVA_BUS_KBIT, wake = CONFIG_NOVA_WAKE;
  bool cmux =
#ifdef CONFIG_NOVA_CMUX
      true;
#else
      false;
#endif
};
extern BoardProfile io;
bool pinsSafe(const BoardProfile &config);
extern std::atomic<uint32_t> framesSeen;

using Guard = std::lock_guard<std::mutex>;
extern std::atomic<bool> linked, ipReady;
extern std::atomic<unsigned> pairUntil, modemBeat;
extern nvs_handle_t configStore;
extern char identity[32];
bool loadCloud(char *host, char *token);
bool loadString(const char *key, char *dest, size_t cap);
bool setConfig(const string &data, bool usb);
string health();
void initHardware();
void sensors();
void suspendHardware();
void startBle();
bool okToResetOwner();
bool otaPacket(const uint8_t *, size_t);
void expireTransfer(bool disconnected);
void startNetwork();
void checkUpdate();
void confirmBoot(bool ok);
void saveSnapshot();
inline void event(const char *which, const char *what,
                  const char *level = "INFO") {
  Guard l(sys.guard);
  sys.log(which, what, level);
}
} // namespace nova
