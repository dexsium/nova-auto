#include "driver/i2c_master.h"
#include "driver/rtc_io.h"
#include "driver/twai.h"
#include "esp_sleep.h"
#include "runtime.hpp"
namespace nova {
BoardProfile io;
std::atomic<uint32_t> framesSeen{0};
namespace {
struct Device {
  i2c_master_dev_handle_t h = nullptr;
  bool read(uint8_t reg, uint8_t *out, int len) {
    return h && i2c_master_transmit_receive(h, &reg, 1, out, len, 15) == ESP_OK;
  }
  bool write(uint8_t a, uint8_t b) {
    uint8_t d[] = {a, b};
    return h && i2c_master_transmit(h, d, sizeof d, 15) == ESP_OK;
  }
  bool detect(i2c_master_bus_handle_t bus, int addr, uint8_t reg, uint8_t id) {
    if (h) {
      i2c_master_bus_rm_device(h);
      h = nullptr;
    }
    if (i2c_master_probe(bus, addr, 15) != ESP_OK)
      return false;
    i2c_device_config_t cfg{};
    cfg.device_address = addr;
    cfg.scl_speed_hz = 100000;
    if (i2c_master_bus_add_device(bus, &cfg, &h) != ESP_OK)
      return false;
    uint8_t x = 0;
    if (!id || (read(reg, &x, 1) && x == id))
      return true;
    i2c_master_bus_rm_device(h);
    h = nullptr;
    return false;
  }
};
int16_t word(const uint8_t *p) { return int16_t(p[0] | (p[1] << 8)); }
int signed12(int n) { return (n & 2048) ? n - 4096 : n; }
struct Bme280 : Device {
  uint8_t a[26]{}, b[7]{};
  bool start(i2c_master_bus_handle_t bus) {
    return (detect(bus, 0x76, 0xd0, 0x60) || detect(bus, 0x77, 0xd0, 0x60)) &&
           read(0x88, a, 26) && read(0xe1, b, 7) && word(a + 6) &&
           write(0xf2, 1) && write(0xf5, 0xa0) && write(0xf4, 0x27);
  }
  bool sample(double &t, double &hum, double &pressureHpa) {
    uint8_t d[8];
    if (!read(0xf7, d, 8))
      return false;
    auto val = [](uint8_t *p) {
      return (int(p[0]) << 12) + (int(p[1]) << 4) + (p[2] >> 4);
    };
    double T = val(d + 3), P = val(d), H = 256 * d[6] + d[7];
    if (T == 524288 || P == 524288 || H == 32768)
      return false;
    double u = uint16_t(word(a));
    double fine = (T / 16384 - u / 1024) * word(a + 2) +
                  pow(T / 131072 - u / 8192, 2) * word(a + 4);
    t = fine / 5120;
    double x = fine / 2 - 64000;
    double y = x * x * word(a + 16) / 32768 + 2 * x * word(a + 14) +
               65536. * word(a + 12);
    x = (x * x * word(a + 10) / 524288 + x * word(a + 8)) / 524288;
    x = (1 + x / 32768) * uint16_t(word(a + 6));
    if (fabs(x) < 1e-6)
      return false;
    double p = (1048576 - P - y / 4096) * 6250 / x;
    pressureHpa = (p + (word(a + 22) * p * p / 2147483648. +
                        p * word(a + 20) / 32768 + word(a + 18)) /
                           16) /
                  100;
    double h = fine - 76800;
    double h4 = signed12((b[3] << 4) | (b[4] & 15)),
           h5 = signed12((b[5] << 4) | (b[4] >> 4));
    h = (H - (64 * h4 + h5 * h / 16384)) *
        (word(b) / 65536. *
         (1 + int8_t(b[6]) * h / 67108864. * (1 + b[2] * h / 67108864.)));
    hum = h * (1 - a[25] * h / 524288.);
    if (t < -40 || t > 85 || pressureHpa < 300 || pressureHpa > 1100 ||
        !std::isfinite(t + hum + pressureHpa) || hum < -5 || hum > 105)
      return false;
    hum = std::clamp(hum, 0., 100.);
    return true;
  }
} bme;
Device lis, adc;
i2c_master_bus_handle_t bus = nullptr;
bool climate = false, acc = false, voltage = false, can = false;
struct VehicleDiagnostics {

  void start() {
    if (io.can_rx < 0 || io.can_tx < 0 || !io.bus_kbit)
      return;
    twai_general_config_t g = TWAI_GENERAL_CONFIG_DEFAULT(
        gpio_num_t(io.can_tx), gpio_num_t(io.can_rx), TWAI_MODE_LISTEN_ONLY);
    g.tx_queue_len = 0;
    g.rx_queue_len = 32;
    twai_timing_config_t t = TWAI_TIMING_CONFIG_500KBITS();
    if (io.bus_kbit == 250)
      t = TWAI_TIMING_CONFIG_250KBITS();
    else if (io.bus_kbit == 125)
      t = TWAI_TIMING_CONFIG_125KBITS();
    else if (io.bus_kbit != 500)
      return;
    twai_filter_config_t f = TWAI_FILTER_CONFIG_ACCEPT_ALL();
    can = twai_driver_install(&g, &t, &f) == ESP_OK && twai_start() == ESP_OK;
  }
  void poll() {
    twai_message_t packet{};
    for (int i = 0; i < 32 && twai_receive(&packet, 0) == ESP_OK; i++)
      framesSeen++;
  }
} diagnostics;
void detect() {
  if (!climate)
    climate = bme.start(bus);
  if (!acc)
    acc = (lis.detect(bus, 0x18, 0x0f, 0x33) ||
           lis.detect(bus, 0x19, 0x0f, 0x33)) &&
          lis.write(0x23, 0x88) && lis.write(0x20, 0x37);
  if (!voltage)
    voltage = adc.detect(bus, 0x48, 0, 0);
}
bool validPin(int p) {
#if CONFIG_IDF_TARGET_ESP32S3
  return s3::external(p);
#else
  return p == -1 ||
         (p >= 0 && p < 40 && p != 37 && p != 38 && GPIO_IS_VALID_GPIO(p) &&
          p != 0 && p != 1 && p != 2 && p != 3 && p != 5 && p != 12 &&
          p != 15 && (p < 6 || p > 11));
#endif
}
} // namespace
bool pinsSafe(const BoardProfile &io) {
  const int pins[] = {io.sda,    io.scl,    io.rx,   io.tx,
                      io.can_rx, io.can_tx, io.wake, CONFIG_NOVA_RESET};
  for (auto p : pins)
    if (!validPin(p) ||
        (p >= 0 && std::count(std::begin(pins), std::end(pins), p) > 1))
      return false;
  for (auto p : {io.sda, io.scl, io.tx, io.can_tx, CONFIG_NOVA_RESET})
    if (p >= 0 && !GPIO_IS_VALID_OUTPUT_GPIO(p))
      return false;
#if CONFIG_IDF_TARGET_ESP32S3
  if (!s3::wakeup(io.wake))
    return false;
#endif
  return (io.sda < 0) == (io.scl < 0) && (io.tx < 0) == (io.rx < 0) &&
         (io.can_rx < 0) == (io.can_tx < 0) &&
         (io.bus_kbit == 0 || io.bus_kbit == 125 || io.bus_kbit == 250 ||
          io.bus_kbit == 500);
}
void initHardware() {
  if (!pinsSafe(io)) {
    event("SYSTEM", "invalid_pins", "ERROR");
    return;
  }
  diagnostics.start();
  if (io.sda < 0 || io.scl < 0)
    return;
  i2c_master_bus_config_t b{};
  b.i2c_port = I2C_NUM_0;
  b.sda_io_num = gpio_num_t(io.sda);
  b.scl_io_num = gpio_num_t(io.scl);
  b.clk_source = I2C_CLK_SRC_DEFAULT;
  b.glitch_ignore_cnt = 7;
  if (i2c_new_master_bus(&b, &bus) == ESP_OK)
    detect();
  else
    event("SENSORS", "i2c_unavailable", "WARN");
}
void sensors() {
  if (can)
    diagnostics.poll();
  if (!bus)
    return;
  static Sec retry = 20;
  auto now = seconds();
  if (now >= retry) {
    detect();
    retry = now + 20;
  }
  if (acc) {
    uint8_t d[6];
    if (!lis.read(0xa8, d, 6)) {
      acc = false;
      event("SENSORS", "motion_lost", "WARN");
    } else {
      Guard l(sys.guard);
      auto result =
          sys.motion.sample(sys.v, sys.cfg, word(d) / 16000.,
                            word(d + 2) / 16000., word(d + 4) / 16000.);
      if (result)
        sys.log("SENSORS", result);
    }
  }
  static Sec next = 2;
  if (now < next)
    return;
  next = now + 5;
  if (can) {
    twai_status_info_t info{};
    static uint32_t missed = 0;
    if (twai_get_status_info(&info) == ESP_OK &&
        info.rx_missed_count != missed) {
      missed = info.rx_missed_count;
      event("DIAGNOSTICS", "rx_overrun", "WARN");
    }
  }
  if (climate) {
    double t, h, p;
    if (!bme.sample(t, h, p)) {
      climate = false;
      event("SENSORS", "climate_lost", "WARN");
    } else {
      Guard l(sys.guard);
      sys.v.put(cabinTemperature, t + sys.cfg.offset, Climate, 16);
      sys.v.put(cabinHumidity, h, Climate, 16);
      sys.v.put(pressure, p, Climate, 16);
      if (!std::isfinite(sys.history.cabin) ||
          fabs(sys.history.cabin - t - sys.cfg.offset) >= .5)
        sys.dirty = true;
    }
  }
  if (voltage) {
    for (int i = 0; i < 2; i++) {
      float scale;
      {
        Guard l(sys.guard);
        scale = i ? sys.cfg.backupScale : sys.cfg.scale;
      }
      if (scale <= 0)
        continue;
      // ADS1115, single ended AIN0/1, 4.096 V full scale, single shot, 128 SPS.
      uint8_t cfg[] = {1, uint8_t(i ? 0xd3 : 0xc3), 0x83}, raw[2];
      if (i2c_master_transmit(adc.h, cfg, 3, 15) != ESP_OK) {
        voltage = false;
        break;
      }
      waitMs(20);
      if (!adc.read(1, raw, 2) || !(raw[0] & 0x80) || !adc.read(0, raw, 2)) {
        voltage = false;
        break;
      }
      int16_t counts = int16_t((raw[0] << 8) | raw[1]);
      if (counts < 0 || counts > 26400)
        continue;
      Guard l(sys.guard);
      if (sys.battery.sample(sys.v, sys.cfg, counts * .000125 * scale, i != 0))
        sys.log("BATTERY", "low_voltage", "WARN");
      if (!i && (!std::isfinite(sys.history.battery) ||
                 fabs(sys.history.battery - sys.v.num(batteryVoltage)) >= .1))
        sys.dirty = true;
    }
  }
}
void suspendHardware() {
  if (can)
    twai_stop();
  if (climate)
    bme.write(0xf4, 0);
  if (acc && io.wake >= 0 && rtc_gpio_is_valid_gpio(gpio_num_t(io.wake))) {
    lis.write(0x20, 0x2f);
    lis.write(0x21, 0x01);
    lis.write(0x32, 12);
    lis.write(0x33, 2);
    lis.write(0x30, 0x2a);
    lis.write(0x22, 0x40);
    esp_sleep_enable_ext0_wakeup(gpio_num_t(io.wake), 1);
  } else if (acc)
    lis.write(0x20, 0);
}
} // namespace nova
