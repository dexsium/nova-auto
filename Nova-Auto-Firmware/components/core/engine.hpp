#pragma once
#include "state.hpp"
#include <atomic>
namespace nova {
enum Mode {
  BOOTING,
  INITIALIZING,
  NORMAL,
  PARKED,
  DRIVING,
  LOW_POWER,
  DEEP_SLEEP,
  OFFLINE,
  UPDATING,
  RECOVERY,
  SIMULATION,
  FAULT
};
enum Economy { Fast, Balanced, Saver };
struct Settings {
  int schema = 2;
  float tank = 50, offset = 0, threshold = 11.8f, runningMin = 12.5f,
        shock = 1.1f, scale = 0, backupScale = 0;
  int economy = Balanced;
  bool valid() const {
    return schema == 2 && tank > 0 && tank <= 150 && fabs(offset) <= 15 &&
           threshold >= 9 && threshold < 15 && runningMin >= 10 &&
           runningMin < 16 && shock >= .3 && shock <= 5 && scale >= 0 &&
           scale <= 100 && backupScale >= 0 && backupScale <= 100 &&
           economy >= 0 && economy <= 2;
  }
  bool migrate() {
    if (schema == 1) {
      schema = 2;
      runningMin = 12.5f;
      backupScale = 0;
    }
    return valid();
  }
};
struct Backoff {
  unsigned tries = 0;
  Sec until = 0;
  void fail(Sec now, uint32_t jitter) {
    unsigned d = 1u << std::min(tries, 8u);
    tries = std::min(tries + 1, 9u);
    until = now + d + jitter % (d / 4 + 1);
  }
  void reset() { *this = {}; }
};
struct Event {
  uint32_t id;
  Sec when;
  char component[16], code[32], level[8], result[12];
  unsigned ms;
  bool recovered;
  uint32_t bootTag;
  string json() const;
};
struct Point {
  double lat, lon;
  Sec when;
};
struct Trip {
  uint32_t id = 0;
  Sec start = 0, end = 0, stopped = 0;
  double km = 0, peak = 0;
  bool closed = false;
  string json() const;
};
struct Sample {
  uint32_t trip;
  Point point;
  string json() const;
};
struct History {
  Ring<Event, 24> events;
  Ring<Trip, 12> trips;
  Ring<Sample, 256> points;
  Trip interrupted{};
  Sec checkpoint = 0;
  Point last{};
  Sec lastUpdate = 0;
  float battery = 0, cabin = 0;
  uint32_t counter = 0;
  uint32_t lastSentEvent = 0;
  const Event *unsentEvent() const {
    for (unsigned i = 0; i < events.used; ++i)
      if (int32_t(events.at(i).id - lastSentEvent) > 0)
        return &events.at(i);
    return nullptr;
  }
  bool valid() const {
    return events.used <= 24 && points.used <= 256 && trips.used <= 12 &&
           events.first < 24 && points.first < 256 && trips.first < 12;
  }
};
struct Fix {
  double lat, lon, kmh, alt, bearing, accuracy = NAN;
  int sats = -1;
  Sec utc = 0;
  double hdop = NAN;
};
double distance(const Point &a, const Point &b);
bool parseFix(const char *line, Fix &out);
struct TripRecorder {
  Trip active{};
  Sec last = 0, idle = -1, lastPoint = -1;
  Point prev{};
  bool update(VehicleState &v, History &h);
};
struct GnssService {
  Sec last = -1;
  double hdop = NAN;
  Point prev{};
  bool apply(VehicleState &, History &, const Fix &);
};
struct PowerManager {
  const char *mode = "ACTIVE";
  unsigned publish = 5, gnss = 1;
  void update(const VehicleState &, const Settings &, bool);
};
struct BatteryMonitor {
  Ring<float, 32> history;
  float min = 100, max = 0;
  bool warning = false;
  bool sample(VehicleState &, const Settings &, double v, bool backup = false);
};
struct MotionService {
  double baseline[3]{};
  int hits = 0;
  bool initial = true;
  Sec last = -100;
  const char *sample(VehicleState &, const Settings &, double x, double y,
                     double z);
};
enum Delivery {
  RECEIVED,
  VALIDATING,
  ACCEPTED,
  EXECUTING,
  COMPLETED,
  REJECTED,
  EXPIRED,
  FAILED,
  UNKNOWN
};
inline constexpr const char *resultName[] = {
    "RECEIVED", "VALIDATING", "ACCEPTED", "EXECUTING", "COMPLETED",
    "REJECTED", "EXPIRED",    "FAILED",   "UNKNOWN"};
struct Command {
  string id, target, op;
  Sec created, expires;
  bool authorized = false, retained = false;
  int schema = 1, minutes = 15;
};
struct AlarmAdapter {
  virtual ~AlarmAdapter() = default;
  virtual bool supported() const = 0;
  virtual Delivery request(VehicleState &, const Command &) = 0;
  virtual void tick(VehicleState &) = 0;
};
struct DisabledAlarmAdapter : AlarmAdapter {
  bool supported() const override { return false; }
  Delivery request(VehicleState &, const Command &) override {
    return REJECTED;
  }
  void tick(VehicleState &) override {}
};
// Integration boundary only. No physical actuator is registered by this
// firmware.
struct SupportedAlarmAdapter final : DisabledAlarmAdapter {
  using Receiver = bool (*)(VehicleState &);
  explicit SupportedAlarmAdapter(Receiver fn) : read(fn) {}
  Receiver read;
  void tick(VehicleState &v) override {
    if (read && !v.simulation)
      read(v);
  }
};
struct MockAlarmAdapter final : AlarmAdapter {
  Sec end = 0;
  bool supported() const override { return true; }
  Delivery request(VehicleState &, const Command &) override;
  void tick(VehicleState &) override;
  void stop(VehicleState &);
};
struct CommandTrace {
  std::array<Delivery, 5> stages{};
  size_t count = 0;
  void add(Delivery stage) {
    if (count < stages.size())
      stages[count++] = stage;
  }
};
struct CommandManager {
  Ring<string, 64> seen;
  std::atomic_flag lock = ATOMIC_FLAG_INIT;
  Delivery phase = RECEIVED;
  Delivery apply(VehicleState &, AlarmAdapter &, const Command &,
                 CommandTrace *trace = nullptr);
};
struct UpdateManager {
  bool pending = false, rollback = false;
  int percent = 0;
  bool safe(const VehicleState &v) const;
  bool allowed(const VehicleState &, const string &, const string &, size_t,
               size_t, bool) const;
  void selftest(bool success) {
    rollback = pending && !success;
    pending = false;
  }
};
struct SystemManager {
  std::mutex guard;
  Settings cfg;
  VehicleState v;
  History history;
  TripRecorder recorder;
  GnssService gps;
  PowerManager power;
  BatteryMonitor battery;
  MotionService motion;
  CommandManager commands;
  MockAlarmAdapter fake;
  DisabledAlarmAdapter disabled;
  UpdateManager update;
  Mode mode = BOOTING;
  bool recovering = false;
  bool dirty = false, connected = false, updating = false, critical = false;
  void log(const char *component, const char *code, const char *level = "INFO",
           const char *result = "ok", bool recovery = false, unsigned ms = 0);
  void boot(const string &id, const string &board, const string &boot,
            bool sim);
  void tick(Sec now, Sec utc, bool linked = false);
  void scenario(int n);
  Delivery invoke(const Command &cmd, CommandTrace *trace = nullptr);
};
struct MockModem {
  static void set(VehicleState &v, bool up);
};
struct MockGnss {
  static void set(VehicleState &v, bool fix);
};
struct MockVehicleDiagnostics {
  static void base(VehicleState &v);
};
struct MockTemperatureSensor {
  static void set(VehicleState &v, double t);
};
struct MockMotionSensor {
  static void move(VehicleState &v);
};
struct MockBatteryMonitor {
  static void set(VehicleState &v, double value);
};
struct MockCloudTransport {
  bool connected = false;
  string retainedState;
  bool send(const VehicleState &v) {
    if (!connected)
      return false;
    retainedState = v.json();
    return true;
  }
};
} // namespace nova
