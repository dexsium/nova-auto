#include "cJSON.h"
#include "driver/uart.h"
#include "esp_flash.h"
#include "esp_heap_caps.h"
#include "recovery.hpp"
#include "sdkconfig.h"
#if CONFIG_IDF_TARGET_ESP32S3
#include "esp_psram.h"
#include <new>
#endif
#include "esp_mac.h"
#include "esp_pm.h"
#include "esp_sleep.h"
#include "esp_spiffs.h"
#include "esp_system.h"
#include "esp_task_wdt.h"
#include "nvs_flash.h"
#include "runtime.hpp"
#include <ctime>
#include <fcntl.h>
#include <unistd.h>
namespace nova {
SystemManager sys;
std::atomic<bool> linked{false}, ipReady{false};
std::atomic<unsigned> pairUntil{0}, modemBeat{0};
nvs_handle_t configStore = 0;
char identity[32]{};
static nvs_handle_t diag = 0;
static bool journal = false;
static const char *historyFile(unsigned n) {
  if (simulated)
    return n % 2 ? "/data/sim2A" : "/data/sim2B";
  return n % 2 ? "/data/real2A" : "/data/real2B";
}
static uint32_t generation = 0, settingsGeneration = 0;
static std::mutex stores;
static uint32_t flashBytes = 0, ramBytes = 0;
#if CONFIG_IDF_TARGET_ESP32S3
static Record<History> *checkpoint = nullptr;
#else
static Record<History> internalCopy;
static Record<History> *checkpoint = &internalCopy;
#endif
static bool readBlob(nvs_handle_t db, const char *name, void *p, size_t n) {
  size_t len = n;
  return nvs_get_blob(db, name, p, &len) == ESP_OK && len == n;
}
static bool storeBlob(nvs_handle_t db, const char *key, const void *p,
                      size_t n) {
  return db && nvs_set_blob(db, key, p, n) == ESP_OK &&
         nvs_commit(db) == ESP_OK;
}
struct CloudCredentials {
  char host[104], token[192];
};
bool loadCloud(char *host, char *token) {
  CloudCredentials pair{};
  if (!configStore || !readBlob(configStore, "cloud2", &pair, sizeof pair) ||
      !pair.host[0] || !pair.token[0] || pair.host[103] || pair.token[191])
    return false;
  memcpy(host, pair.host, sizeof pair.host);
  if (token)
    memcpy(token, pair.token, sizeof pair.token);
  return true;
}
bool loadString(const char *key, char *dest, size_t cap) {
  return configStore && nvs_get_str(configStore, key, dest, &cap) == ESP_OK &&
         *dest;
}
static bool setBoard(const string &data) {
  if (simulated || !configStore)
    return false;
  cJSON *j =
      cJSON_ParseWithLengthOpts(data.c_str(), data.size() + 1, nullptr, true);
  if (!cJSON_IsObject(j)) {
    cJSON_Delete(j);
    return false;
  }
  BoardProfile b{};
  bool confirm = false, valid = true;
  for (auto i = j->child; i; i = i->next) {
    string key = i->string;
    if (key == "confirm") {
      confirm = cJSON_IsString(i) && !strcmp(i->valuestring, identity);
      continue;
    }
    if (!cJSON_IsNumber(i) || i->valuedouble != i->valueint) {
      valid = false;
      break;
    }
    int n = i->valueint;
    if (key == "sda")
      b.sda = n;
    else if (key == "scl")
      b.scl = n;
    else if (key == "rx")
      b.rx = n;
    else if (key == "tx")
      b.tx = n;
    else if (key == "can_rx")
      b.can_rx = n;
    else if (key == "can_tx")
      b.can_tx = n;
    else if (key == "bus_kbit")
      b.bus_kbit = n;
    else if (key == "wake")
      b.wake = n;
    else if (key == "cmux" && (n == 0 || n == 1))
      b.cmux = n != 0;
    else
      valid = false;
  }
  cJSON_Delete(j);
  if (!valid || !confirm || !pinsSafe(b))
    return false;
  Record<BoardProfile> r{1, b};
  r.seal();
  return storeBlob(configStore, "pins", &r, sizeof r);
}
static bool storage() {
  auto &snapshot = *checkpoint;
  if (nvs_flash_init() != ESP_OK ||
      nvs_open(simulated ? "sim" : "nova", NVS_READWRITE, &configStore) !=
          ESP_OK)
    return false;
  Record<BoardProfile> bp{};
  if (!simulated && readBlob(configStore, "pins", &bp, sizeof bp) &&
      bp.valid() && pinsSafe(bp.body))
    io = bp.body;
  Record<Settings> a{}, b{};
  bool ra = readBlob(configStore, "cfgA", &a, sizeof a),
       rb = readBlob(configStore, "cfgB", &b, sizeof b);
  const auto *cur = recoverSettings(a, b, sys.cfg);
  if (cur)
    settingsGeneration = cur->generation;
  const bool configDamage =
      (ra && !a.valid()) || (rb && !b.valid()) || cur != newest(a, b);
  if (nvs_flash_init_partition("diag") == ESP_OK &&
      nvs_open_from_partition("diag", "health", NVS_READWRITE, &diag) ==
          ESP_OK) {
    uint32_t count = 0;
    nvs_get_u32(diag, "boots", &count);
    nvs_set_u32(diag, "boots", count + 1);
    nvs_set_i32(diag, "reset", esp_reset_reason());
    nvs_commit(diag);
  }
  esp_vfs_spiffs_conf_t fs{};
  fs.base_path = "/data";
  fs.partition_label = "history";
  fs.max_files = 2;
  fs.format_if_mount_failed = false;
  journal = esp_vfs_spiffs_register(&fs) == ESP_OK;
  if (!journal) {
    sys.log("STORAGE", "history_unavailable", "ERROR");
    return true; // Keep the BLE diagnostic interface available.
  }
  bool corrupt = false;
  for (int i = 0; i < 2; ++i) {
    auto f = fopen(historyFile(i), "rb");
    if (!f)
      continue;
    bool valid = fread(&snapshot, sizeof snapshot, 1, f) == 1 &&
                 fgetc(f) == EOF && !ferror(f) && snapshot.valid() &&
                 snapshot.body.valid() &&
                 snapshot.generation % 2 == unsigned(i);
    fclose(f);
    if (!valid)
      corrupt = true;
    else if (!generation || int32_t(snapshot.generation - generation) > 0) {
      generation = snapshot.generation;
      sys.history = snapshot.body;
    }
  }
  if (configDamage)
    sys.log("STORAGE", cur ? "config_recovered" : "config_invalid", "WARN",
            cur ? "restored" : "defaults", cur != nullptr);
  if (corrupt)
    sys.log("STORAGE", generation ? "history_recovered" : "history_corrupt",
            "WARN", generation ? "restored" : "invalid", generation != 0);
  return true;
}
void saveSnapshot() {
  auto &snapshot = *checkpoint;
  if (!journal)
    return;
  {
    Guard g(sys.guard);
    if (!sys.dirty)
      return;
    auto &v = sys.v;
    auto &h = sys.history;
    h.lastUpdate = v.clock;
    h.battery = v.num(batteryVoltage);
    h.cabin = v.num(cabinTemperature);
    snapshot.body = h;
    snapshot.generation = generation + 1;
    snapshot.seal();
    sys.dirty = false;
  }
  // Overwrite only the older copy. Advance generation only after close.
  auto f = fopen(historyFile(snapshot.generation), "wb");
  bool ok = f && fwrite(&snapshot, sizeof snapshot, 1, f) == 1;
  if (f && fclose(f) != 0)
    ok = false;
  if (ok)
    generation = snapshot.generation;
  else
    event("STORAGE", "write_failed", "ERROR");
}
static bool simple(const char *s, const char *extra, size_t max) {
  if (!s || !*s || strlen(s) > max)
    return false;
  for (; *s; s++)
    if (!isalnum(static_cast<unsigned char>(*s)) && !strchr(extra, *s))
      return false;
  return true;
}
bool setConfig(const string &data, bool usb) {
  if (!configStore || data.size() > 1024 ||
      data.find("\\u0000") != string::npos)
    return false;
  Guard lock(stores);
  cJSON *j =
      cJSON_ParseWithLengthOpts(data.c_str(), data.size() + 1, nullptr, true);
  if (!cJSON_IsObject(j) || !j->child) {
    cJSON_Delete(j);
    return false;
  }
  Settings c;
  {
    Guard g(sys.guard);
    c = sys.cfg;
  }
  bool ok = true, changed = false;
  for (auto i = j->child; i; i = i->next) {
    string k = i->string;
    if (i != cJSON_GetObjectItemCaseSensitive(j, k.c_str()))
      ok = false;
    if (cJSON_IsNumber(i)) {
      double d = i->valuedouble;
      if (k == "tank")
        c.tank = d;
      else if (k == "offset")
        c.offset = d;
      else if (k == "shock")
        c.shock = d;
      else if (k == "economy" && d >= 0 && d <= 2 && d == int(d))
        c.economy = int(d);
      else if (k == "threshold")
        c.threshold = d;
      else if (k == "runningMin")
        c.runningMin = d;
      else if (k == "scale" && usb)
        c.scale = d;
      else if (k == "backupScale" && usb)
        c.backupScale = d;
      else
        ok = false;
      changed = true;
    } else if ((usb || (!simulated && linked)) && cJSON_IsString(i)) {
      const char *s = i->valuestring;
      if (k == "apn")
        ok &= simple(s, ".-_", 60);
      else if (k == "host")
        ok &= simple(s, ".-", 100);
      else if (k == "token")
        ok &= simple(s, "_-.+=/", 190);
      else if (k == "vehicle" && usb)
        ok &= simple(s, "-_", 40);
      else
        ok = false;
    } else
      ok = false;
  }
  if (!c.valid())
    ok = false;
  if (!!cJSON_GetObjectItemCaseSensitive(j, "host") !=
      !!cJSON_GetObjectItemCaseSensitive(j, "token"))
    ok = false;
  if (ok && cJSON_GetObjectItemCaseSensitive(j, "host")) {
    CloudCredentials pair{};
    strcpy(pair.host, cJSON_GetObjectItemCaseSensitive(j, "host")->valuestring);
    strcpy(pair.token,
           cJSON_GetObjectItemCaseSensitive(j, "token")->valuestring);
    ok = storeBlob(configStore, "cloud2", &pair, sizeof pair);
  }
  if (ok) {
    for (auto i = j->child; i; i = i->next)
      if (cJSON_IsString(i) && strcmp(i->string, "host") &&
          strcmp(i->string, "token"))
        ok &= nvs_set_str(configStore, i->string, i->valuestring) == ESP_OK;
    if (ok)
      ok = nvs_commit(configStore) == ESP_OK;
  }
  if (ok && changed) {
    Record<Settings> r{settingsGeneration + 1, c};
    r.seal();
    ok = storeBlob(configStore, r.generation % 2 ? "cfgA" : "cfgB", &r,
                   sizeof r);
    if (ok) {
      settingsGeneration = r.generation;
      Guard g(sys.guard);
      sys.cfg = c;
      sys.v.put(fuelTankCapacity, c.tank);
      sys.log("SYSTEM", "settings");
    }
  }
  cJSON_Delete(j);
  return ok;
}
string health() {
  uint32_t boots = 0;
  if (diag)
    nvs_get_u32(diag, "boots", &boots);
  Guard g(sys.guard);
  char b[384];
  snprintf(
      b, sizeof b,
      "{\"schemaVersion\":1,\"boots\":%u,\"reset\":%d,\"heap\":%u,"
      "\"minHeap\":%u,\"stack\":%u,\"ota\":%d,\"eventsLost\":%u,"
      "\"pointsLost\":%u,\"tripsLost\":%u,\"modemAge\":%u}",
      unsigned(boots), int(esp_reset_reason()),
      unsigned(heap_caps_get_free_size(MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT)),
      unsigned(heap_caps_get_minimum_free_size(MALLOC_CAP_INTERNAL |
                                               MALLOC_CAP_8BIT)),
      unsigned(uxTaskGetStackHighWaterMark(nullptr)), sys.update.percent,
      sys.history.events.overflow, sys.history.points.overflow,
      sys.history.trips.overflow,
      modemBeat ? unsigned(seconds()) - modemBeat : 0);
  string out = b;
  if (out.empty() || out.back() != '}')
    return "{}";
  out.pop_back();
  out += ",\"flash\":" + std::to_string(flashBytes) +
         ",\"psram\":" + std::to_string(ramBytes);
  if (sys.v.equals(gpsFix, true) && std::isfinite(sys.gps.hdop))
    out += ",\"hdop\":" + std::to_string(sys.gps.hdop);
  out += ",\"mqtt\":" + string(sys.connected ? "true" : "false") +
         ",\"ip\":" + (ipReady ? "true" : "false") + ",\"otaSafe\":" +
         (sys.update.safe(sys.v) && !sys.critical ? "true" : "false");
  if (sys.v.has(signalStrength))
    out += ",\"signalDbm\":" + sys.v[signalStrength].value();
  return out + ",\"canFrames\":" + std::to_string(framesSeen.load()) +
         ",\"storageMounted\":" + (journal ? "true" : "false") + "}";
}
static bool uartOk = false;
static void console() {
  static string buf;
  static bool skip = false;
  char ch;
  for (int n = 0; n < 128 && (uartOk ? uart_read_bytes(UART_NUM_0, &ch, 1, 0)
                                     : read(STDIN_FILENO, &ch, 1)) == 1;
       n++) {
    if (ch != '\r' && ch != '\n') {
      if (buf.size() < 1024)
        buf += ch;
      else
        skip = true;
      continue;
    }
    if (!skip && !buf.empty()) {
      if (buf == "health")
        puts(health().c_str());
      else if (buf == "owner-reset " + string(identity) && !linked &&
               okToResetOwner()) {
        puts("BLE owner removed. Restarting.");
        esp_restart();
      } else if (buf == "pair") {
        pairUntil = seconds() + 90;
        puts("Pairing window 90s");
      } else if (buf == "log") {
        Guard g(sys.guard);
        auto &r = sys.history.events;
        for (unsigned i = 0; i < r.used; i++)
          puts(r.at(i).json().c_str());
      } else if (buf == "state") {
        Guard g(sys.guard);
        puts(sys.v.compact().c_str());
      } else if (simulated && buf.rfind("sim ", 0) == 0) {
        Guard g(sys.guard);
        sys.scenario(atoi(buf.c_str() + 4));
      } else if (buf.rfind("board ", 0) == 0)
        puts(setBoard(buf.substr(6)) ? "Board stored. Restart to apply."
                                     : "Board rejected");
      else if (buf.rfind("cfg ", 0) == 0)
        puts(setConfig(buf.substr(4), true)
                 ? "Saved. Reboot for network changes."
                 : "Invalid configuration");
      else if (!simulated && buf == "update")
        checkUpdate();
      else
        puts("health log state pair cfg board update sim");
    }
    buf.clear();
    skip = false;
  }
}
} // namespace nova
extern "C" void app_main() {
  using namespace nova;
  setenv("TZ", "UTC0", 1);
  tzset();
  bool memoryOk = esp_flash_get_physical_size(nullptr, &flashBytes) == ESP_OK &&
                  flashBytes == NOVA_FLASH * 1048576u;
#if CONFIG_IDF_TARGET_ESP32S3
  if (esp_psram_is_initialized())
    ramBytes = esp_psram_get_size();
  memoryOk = memoryOk && s3::capacity(flashBytes, ramBytes);
  if (memoryOk) {
    void *buffer = heap_caps_malloc(sizeof(Record<History>),
                                    MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
    if (buffer)
      checkpoint = new (buffer) Record<History>{};
    memoryOk = checkpoint != nullptr;
  }
#endif
  printf("Nova memory board=%s flash=%u psram=%u checkpoint=%u status=%s\n",
         board, unsigned(flashBytes), unsigned(ramBytes),
         unsigned(sizeof(Record<History>)), memoryOk ? "OK" : "FAIL");
  if (!memoryOk) {
    confirmBoot(false);
    puts("Memory check failed. Peripherals disabled.");
    return;
  }
  uint8_t mac[6]{};
  esp_efuse_mac_get_default(mac);
  snprintf(identity, sizeof identity, "nova-%02x%02x%02x%02x%02x%02x", mac[5],
           mac[4], mac[3], mac[2], mac[1], mac[0]);
  if (simulated)
    strcpy(identity, "NOVA-DEMO-001");
  bool ok = storage();
  sys.boot(identity, board, std::to_string(esp_random()), simulated);
  char vehicle[48]{};
  if (!simulated && loadString("vehicle", vehicle, sizeof vehicle))
    sys.v.set(vehicleId, vehicle);
  if (!ok) {
    sys.critical = true;
    sys.log("STORAGE", "recovery", "ERROR");
  }
  switch (esp_reset_reason()) {
  case ESP_RST_BROWNOUT:
    sys.log("POWER", "brownout", "WARN");
    break;
  case ESP_RST_PANIC:
    sys.log("SYSTEM", "reset_panic", "ERROR");
    break;
  case ESP_RST_INT_WDT:
  case ESP_RST_TASK_WDT:
  case ESP_RST_WDT:
    sys.log("WATCHDOG", "reset_watchdog", "WARN");
    break;
  case ESP_RST_POWERON:
    sys.log("SYSTEM", "power_on");
    break;
  case ESP_RST_SW:
    sys.log("SYSTEM", "reset_software");
    break;
  case ESP_RST_DEEPSLEEP:
    sys.log("POWER", "wake_sleep");
    break;
  default:
    sys.log("SYSTEM", "reset_other");
    break;
  }
  esp_pm_config_t pm{};
  pm.min_freq_mhz = 80;
  pm.max_freq_mhz = 240;
  esp_pm_configure(&pm);
  fcntl(STDIN_FILENO, F_SETFL, O_NONBLOCK);
  uartOk = uart_is_driver_installed(UART_NUM_0) ||
           uart_driver_install(UART_NUM_0, 2048, 0, 0, nullptr, 0) == ESP_OK;
  printf("Nova Auto %s %s %s. USB: pair\n", version, board, identity);
  if (!simulated && ok)
    initHardware();
  if (ok) {
    startBle();
    if (!simulated)
      startNetwork();
  }
  esp_task_wdt_add(nullptr);
  Sec prev = -1, saved = 0;
  bool checked = false;
  bool stale = false;
  while (true) {
    esp_task_wdt_reset();
    console();
    auto t = seconds();
    if (prev != t) {
      prev = t;
      expireTransfer(false);
      bool sleep = false;
      {
        Guard g(sys.guard);
        auto utc = time(nullptr);
        sys.tick(t, utc > 1700000000 ? utc : 0, linked);
        if (!memoryHealthy(
                heap_caps_get_free_size(MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT),
                uxTaskGetStackHighWaterMark(nullptr))) {
          if (!sys.critical)
            sys.log("WATCHDOG", "low_memory", "ERROR");
          sys.critical = true;
        }
        if (modemBeat && t - modemBeat > 90) {
          if (!stale)
            sys.log("WATCHDOG", "modem_stale", "WARN");
          stale = true;
        } else {
          if (stale)
            sys.log("WATCHDOG", "modem_recovered", "INFO", "ok", true);
          stale = false;
        }
        sleep = sys.mode == DEEP_SLEEP && !sys.critical && !linked && journal &&
                !sys.updating && t >= 120;
      }
      if (!checked && t >= 15) {
        Guard g(sys.guard);
        confirmBoot(ok && journal && !sys.critical && sys.v.has(deviceId) &&
                    sys.v.now >= 15);
        checked = true;
      }
      if (t - saved >= 60 || sleep) {
        saveSnapshot();
        saved = t;
      }
#ifdef CONFIG_NOVA_SLEEP
      if (sleep && !simulated) {
        suspendHardware();
        esp_sleep_enable_timer_wakeup(300000000ULL);
        esp_deep_sleep_start();
      }
#endif
    }
    if (!simulated && ok)
      sensors();
    waitMs(50);
  }
}
