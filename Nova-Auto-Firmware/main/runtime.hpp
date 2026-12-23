#pragma once
#include "engine.hpp"
#include "esp_log.h"
#include "esp_random.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "nvs.h"
#include "sdkconfig.h"
#include <atomic>
namespace nova {
#ifdef NOVA_SIMULATION
constexpr bool simulated = true;
#else
constexpr bool simulated = false;
#endif
#if NOVA_FLASH == 16
constexpr char board[] = "ESP32-WROOM-32E-N16";
#elif NOVA_FLASH == 8
constexpr char board[] = "ESP32-WROOM-32E-N8";
#else
constexpr char board[] = "ESP32-WROOM-32E-N4";
#endif
inline Sec seconds() { return esp_timer_get_time() / 1000000; }
inline void waitMs(unsigned ms) { vTaskDelay(pdMS_TO_TICKS(ms)); }
extern SystemManager sys;
using Guard = std::lock_guard<std::mutex>;
extern std::atomic<bool> linked, ipReady;
extern std::atomic<unsigned> pairUntil, modemBeat;
extern nvs_handle_t configStore;
extern char identity[32];
bool loadString(const char *key, char *dest, size_t cap);
bool setConfig(const string &data, bool usb);
string health();
void initHardware();
void sensors();
void suspendHardware();
void startBle();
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
