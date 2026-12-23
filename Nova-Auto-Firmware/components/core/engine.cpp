#include "engine.hpp"
#include <cstdlib>
#include <ctime>
namespace nova {
string Event::json() const {
  return "{\"boot\":" + std::to_string(bootTag) +
         ",\"id\":" + std::to_string(id) +
         ",\"timestamp\":" + (when ? quote(iso(when)) : "null") +
         ",\"level\":" + quote(level) + ",\"component\":" + quote(component) +
         ",\"code\":" + quote(code) + ",\"durationMs\":" + std::to_string(ms) +
         ",\"result\":" + quote(result) +
         ",\"recovered\":" + (recovered ? "true" : "false") + "}";
}
string Trip::json() const {
  Sec duration = end - start;
  return "{\"trip\":" + std::to_string(id) + ",\"start\":" + quote(iso(start)) +
         ",\"end\":" + quote(iso(end)) +
         ",\"seconds\":" + std::to_string(duration) +
         ",\"stopped\":" + std::to_string(stopped) +
         ",\"km\":" + std::to_string(km) +
         ",\"avg\":" + std::to_string(duration > 0 ? 3600 * km / duration : 0) +
         ",\"peak\":" + std::to_string(peak) + "}";
}
string Sample::json() const {
  return "{\"trip\":" + std::to_string(trip) +
         ",\"time\":" + quote(iso(point.when)) +
         ",\"lat\":" + std::to_string(point.lat) +
         ",\"lon\":" + std::to_string(point.lon) + "}";
}
void SystemManager::log(const char *component, const char *code,
                        const char *level, const char *result, bool recovery,
                        unsigned ms) {
  Event e{};
  e.id = ++history.counter;
  e.when = v.clock;
  e.bootTag = crc(v[bootId].text, strlen(v[bootId].text));
  e.ms = ms;
  e.recovered = recovery;
  auto copy = [](auto &to, const char *from) {
    snprintf(to, sizeof(to), "%s", from);
  };
  copy(e.component, component);
  copy(e.code, code);
  copy(e.level, level);
  copy(e.result, result);
  history.events.push(e);
  dirty = true;
  if (strcmp(level, "INFO"))
    v.set(lastError, code);
}
double distance(const Point &a, const Point &b) {
  constexpr double r = 0.017453292519943295;
  double x = sin((b.lat - a.lat) * r / 2), y = sin((b.lon - a.lon) * r / 2);
  return 12742 * asin(sqrt(std::clamp(
                     x * x + cos(a.lat * r) * cos(b.lat * r) * y * y, 0., 1.)));
}
static bool number(const string &s, double &out) {
  if (s.empty())
    return false;
  char *end = nullptr;
  out = strtod(s.c_str(), &end);
  return end == s.c_str() + s.size() && std::isfinite(out);
}
// SIM7600 +CGPSINFO. Do not invent accuracy or satellites from this response.
bool parseFix(const char *line, Fix &out) {
  if (auto q = strstr(line, "+CGNSSINFO:")) {
    q += 11;
    while (*q == ' ')
      ++q;
    string f[16];
    for (unsigned i = 0; i < 16; ++i) {
      auto len = strcspn(q, ",\r\n");
      if (len > 24 || (i < 15 && q[len] != ','))
        return false;
      f[i].assign(q, len);
      q += len;
      if (*q == ',')
        ++q;
    }
    if (f[0] != "2" && f[0] != "3")
      return false;
    string common = "+CGPSINFO: ";
    for (unsigned i = 4; i <= 12; ++i)
      common += (i == 4 ? "" : ",") + f[i];
    Fix parsed{};
    if (!parseFix(common.c_str(), parsed))
      return false;
    int total = 0;
    bool valid = true;
    for (unsigned i = 1; i <= 3; ++i) {
      double count;
      if (!number(f[i], count) || count < 0 || count > 64 ||
          floor(count) != count)
        valid = false;
      else
        total += int(count);
    }
    if (valid)
      parsed.sats = total;
    double dilution;
    if (number(f[14], dilution) && dilution > 0 && dilution < 100)
      parsed.hdop = dilution;
    out = parsed;
    return true;
  }
  auto p = strstr(line, "+CGPSINFO:");
  if (!p)
    return false;
  p += 10;
  while (*p == ' ')
    ++p;
  string f[9];
  for (auto &item : f) {
    size_t n = strcspn(p, ",\r\n");
    if (n > 24)
      return false;
    item.assign(p, n);
    p += n;
    if (*p == ',')
      ++p;
  }
  auto coord = [](const string &s, double &n) {
    double a;
    if (!number(s, a) || a < 0 || a > 18060 || fmod(a, 100) >= 60)
      return false;
    n = floor(a / 100) + fmod(a, 100) / 60;
    return true;
  };
  Fix t{};
  if (!coord(f[0], t.lat) || !coord(f[2], t.lon) || t.lat > 90 || t.lon > 180 ||
      !(f[1] == "N" || f[1] == "S") || !(f[3] == "E" || f[3] == "W"))
    return false;
  if (f[1] == "S")
    t.lat = -t.lat;
  if (f[3] == "W")
    t.lon = -t.lon;
  if (!number(f[6], t.alt))
    t.alt = NAN;
  if (!number(f[7], t.kmh))
    t.kmh = NAN;
  else
    t.kmh *= 1.852;
  if (!number(f[8], t.bearing))
    t.bearing = NAN;
  if (f[4].size() == 6 && f[5].size() >= 6) {
    int d, m, y, h, min, s;
    if (sscanf(f[4].c_str(), "%2d%2d%2d", &d, &m, &y) == 3 &&
        sscanf(f[5].c_str(), "%2d%2d%2d", &h, &min, &s) == 3 && y >= 20 &&
        y <= 80 && m > 0 && m <= 12 && d >= 1 && d <= 31 && h >= 0 && h < 24 &&
        min >= 0 && min < 60 && s >= 0 && s < 60) {
      tm utc{};
      utc.tm_mday = d;
      utc.tm_mon = m - 1;
      utc.tm_year = 100 + y;
      utc.tm_hour = h;
      utc.tm_min = min;
      utc.tm_sec = s;
#ifdef _WIN32
      t.utc = _mkgmtime(&utc);
#else
      t.utc = mktime(&utc); // process timezone fixed to UTC
#endif
      if (utc.tm_mon != m - 1)
        t.utc = 0;
    }
  }
  out = t;
  return true;
}
bool GnssService::apply(VehicleState &v, History &h, const Fix &f) {
  Point p{f.lat, f.lon, f.utc ? f.utc : v.clock};
  if (!std::isfinite(f.lat) || !std::isfinite(f.lon) || fabs(f.lat) > 90 ||
      fabs(f.lon) > 180 || f.kmh < 0 || f.kmh > 350 ||
      (last >= 0 &&
       (v.now <= last || distance(prev, p) > .08 + .105 * (v.now - last))) ||
      (v.clock && f.utc && llabs(v.clock - f.utc) > 120)) {
    v.flag(gpsFix, false, Gnss, 90);
    if (v[speed].source == Gnss)
      v.clear(speed);
    return false;
  }
  prev = p;
  last = v.now;
  h.last = p;
  hdop = f.hdop;
  v.flag(gpsFix, true, Gnss, 75);
  v.put(latitude, p.lat, Gnss, 75);
  v.put(longitude, p.lon, Gnss, 75);
  v.set(gpsTimestamp, iso(p.when), Gnss, 75);
  v.put(altitude, f.alt, Gnss, 75);
  v.put(speed, f.kmh, Gnss, 8);
  v.put(heading, f.bearing >= 0 && f.bearing <= 360 ? f.bearing : NAN, Gnss,
        75);
  if (f.sats >= 0)
    v.put(satellites, f.sats, Gnss, 75);
  else
    v.clear(satellites);
  if (f.accuracy >= 0)
    v.put(gpsAccuracy, f.accuracy, Gnss, 75);
  else
    v.clear(gpsAccuracy);
  return true;
}
bool TripRecorder::update(VehicleState &v, History &h) {
  if (!v.clock || !v.has(speed)) {
    idle = -1;
    last = v.now;
    return false;
  }
  const auto s = v.num(speed);
  if (!active.id) {
    if (s < 5)
      return false;
    active.id = ++h.counter;
    active.start = v.clock;
    last = v.now;
    lastPoint = -1;
    idle = -1;
  }
  auto dt = v.now - last;
  last = v.now;
  if (s < 2) {
    if (idle < 0)
      idle = v.now;
    else
      active.stopped += dt;
  } else
    idle = -1;
  active.peak = std::max(s, active.peak);
  if (v.equals(gpsFix, true) && v.has(latitude) && v.has(longitude) &&
      v[latitude].at > lastPoint) {
    Point p{v.num(latitude), v.num(longitude), v.clock};
    if (lastPoint < 0 || v.now - lastPoint >= 5) {
      if (lastPoint >= 0 && s >= 2 && v.now - lastPoint <= 60)
        active.km += distance(prev, p);
      lastPoint = v.now;
      prev = p;
      h.points.push({active.id, p});
      v.put(tripDistance, active.km, Calculated);
    }
  }
  if (idle < 0 || v.now - idle < 120)
    return false;
  active.closed = true;
  active.end = v.clock;
  h.trips.push(active);
  active = {};
  return true;
}
void PowerManager::update(const VehicleState &v, const Settings &c, bool busy) {
  mode = "ACTIVE";
  publish = 5;
  gnss = 1;
  if (v.equals(externalPower, false)) {
    mode = "EMERGENCY_POWER";
    publish = 60;
    gnss = 60;
    return;
  }
  if (v.num(speed) > 2 || v.equals(motion, true)) {
    mode = "DRIVING";
    return;
  }
  if (busy || !v.is(engineState, "off") || v.num(speed) != 0)
    return;
  mode = "PARKED";
  publish = 30;
  gnss = 5;
  if (c.economy == Fast)
    return;
  mode = "LOW_POWER";
  publish = 90;
  gnss = 30;
  if (c.economy == Saver && v.equals(parkingBrake, true) &&
      v.is(gearPosition, "P"))
    mode = "DEEP_SLEEP";
}
bool BatteryMonitor::sample(VehicleState &v, const Settings &c, double value,
                            bool backup) {
  if (!std::isfinite(value) || value < 0 || value > 24)
    return false;
  if (backup) {
    v.put(backupBatteryVoltage, value, Battery, 16);
    return false;
  }
  history.push(float(value));
  min = std::min(min, float(value));
  max = std::max(max, float(value));
  unsigned count = std::min(5u, history.used);
  double sum = 0;
  for (unsigned i = 0; i < count; i++)
    sum += history.at(history.used - i - 1);
  v.put(batteryVoltage, sum / count, Battery, 16);
  v.flag(externalPower, value > 3, Battery, 16);
  double threshold = v.is(engineState, "running") ? c.runningMin : c.threshold;
  bool low = sum / count < threshold;
  bool edge = low && !warning;
  if (low || sum / count > threshold + .25)
    warning = low;
  return edge;
}
const char *MotionService::sample(VehicleState &v, const Settings &c, double x,
                                  double y, double z) {
  if (!std::isfinite(x + y + z))
    return nullptr;
  double a[] = {x, y, z};
  double diff = 0;
  for (int i = 0; i < 3; i++) {
    if (initial)
      baseline[i] = a[i];
    double d = a[i] - baseline[i];
    diff += d * d;
    baseline[i] += .02 * d;
  }
  initial = false;
  diff = sqrt(diff);
  hits = diff > .12 ? std::min(hits + 1, 8) : std::max(0, hits - 1);
  if (hits >= 4)
    v.flag(motion, true, Accelerometer, 20);
  if (v.now - last < 3 || diff < .12)
    return nullptr;
  last = v.now;
  if (diff > c.shock)
    return "impact";
  if (hits >= 4 && fabs(sqrt(x * x + y * y + z * z) - 1) < .12)
    return "tilt";
  return hits >= 4 ? "motion" : "vibration";
}
void MockAlarmAdapter::stop(VehicleState &v) {
  v.set(engineState, "off", Demo);
  v.clear(engineStartedAt);
  v.clear(engineStopAt);
  v.clear(engineStartType);
  v.flag(headlights, false, Demo);
  v.put(rpm, 0, Demo);
  v.put(batteryVoltage, 12.7, Demo);
  end = 0;
}
void MockAlarmAdapter::tick(VehicleState &v) {
  if (v.simulation && end && v.now >= end)
    stop(v);
}
Delivery MockAlarmAdapter::request(VehicleState &v, const Command &c) {
  if (!v.simulation || v.num(speed) != 0 || !v.is(gearPosition, "P") ||
      !v.equals(parkingBrake, true) || !v.has(securityState))
    return REJECTED;
  if (c.op == "arm" || c.op == "start") {
    for (auto k : {driverDoor, frontPassengerDoor, rearLeftDoor, rearRightDoor,
                   trunk, hood})
      if (!v.equals(k, false))
        return REJECTED;
  }
  if (c.op == "arm")
    v.set(securityState, "armed", Demo);
  else if (c.op == "disarm")
    v.set(securityState, "open", Demo);
  else if (c.op == "trunk" && v.is(securityState, "open") &&
           v.is(engineState, "off"))
    v.flag(trunk, true, Demo);
  else if (c.op == "stop" || c.op == "extend") {
    if (!v.is(engineStartType, "remote") || !v.is(engineState, "running") ||
        end <= v.now)
      return REJECTED;
    if (c.op == "stop")
      stop(v);
    else {
      end = std::min(end + 300, v.now + 3600);
      v.set(engineStopAt, iso(v.clock + end - v.now), Demo);
    }
  } else if (c.op == "start") {
    if (!v.is(engineState, "off") || !v.is(securityState, "armed") ||
        !v.equals(alarmState, false) || !(v.num(batteryVoltage) >= 11.8) ||
        c.minutes < 1 || c.minutes > 60)
      return REJECTED;
    end = v.now + c.minutes * 60;
    v.set(engineState, "running", Demo);
    v.set(engineStartType, "remote", Demo);
    v.set(engineStartedAt, iso(v.clock), Demo);
    v.set(engineStopAt, v.clock ? iso(v.clock + c.minutes * 60) : "", Demo);
    v.flag(headlights, true, Demo);
    v.put(rpm, 950, Demo);
    v.put(batteryVoltage, 14.2, Demo);
  } else
    return REJECTED;
  return COMPLETED;
}
Delivery CommandManager::apply(VehicleState &v, AlarmAdapter &a,
                               const Command &c, CommandTrace *trace) {
  if (lock.test_and_set()) {
    if (trace)
      trace->add(REJECTED);
    return REJECTED;
  }
  auto step = [&](Delivery s) {
    if (trace)
      trace->add(s);
    return phase = s;
  };
  struct Release {
    std::atomic_flag &l;
    ~Release() { l.clear(); }
  } release{lock};
  step(RECEIVED);
  step(VALIDATING);
  if (!c.authorized || c.retained || c.schema != 1 ||
      c.target != v[deviceId].text || c.id.empty() || c.id.size() > 64 ||
      !v.clock || c.created > v.clock || c.created <= 0 ||
      c.expires <= c.created || c.expires - c.created > 30)
    return step(REJECTED);
  if (c.expires <= v.clock || v.clock - c.created > 10)
    return step(EXPIRED);
  for (unsigned i = 0; i < seen.used; i++)
    if (seen.at(i) == c.id)
      return step(REJECTED);
  if (c.op != "status" && (!a.supported() || !v.simulation))
    return step(REJECTED);
  seen.push(c.id);
  step(ACCEPTED);
  step(EXECUTING);
  return step(c.op == "status" ? COMPLETED : a.request(v, c));
}
bool UpdateManager::safe(const VehicleState &v) const {
  return !v.simulation && v.num(speed) == 0 && v.is(engineState, "off") &&
         v.is(gearPosition, "P") && v.equals(parkingBrake, true) &&
         v.equals(externalPower, true) && v.num(batteryVoltage) >= 12.2;
}
bool UpdateManager::allowed(const VehicleState &v, const string &board,
                            const string &ver, size_t size, size_t slot,
                            bool signedOk) const {
  unsigned a, b, c;
  char tail;
  if (sscanf(ver.c_str(), "%u.%u.%u%c", &a, &b, &c, &tail) != 3 || a > 99 ||
      b > 999 || c > 999)
    return false;
  if (ver !=
      std::to_string(a) + "." + std::to_string(b) + "." + std::to_string(c))
    return false;
  unsigned major, minor, patch;
  if (sscanf(version, "%u.%u.%u", &major, &minor, &patch) != 3)
    return false;
  const bool newer =
      a > major || (a == major && (b > minor || (b == minor && c > patch)));
  return safe(v) && signedOk && v.is(hardwareVersion, board.c_str()) &&
         size > 0 && size <= slot && newer;
}
void SystemManager::boot(const string &id, const string &board,
                         const string &bootIdValue, bool sim) {
  mode = INITIALIZING;
  recovering = !sim && history.interrupted.id != 0;
  v.simulation = sim;
  v.set(deviceId, sim ? "NOVA-DEMO-001" : id);
  v.set(bootId, bootIdValue);
  v.set(hardwareVersion, board);
  v.set(firmwareVersion, version);
  v.put(fuelTankCapacity, cfg.tank);
  v.set(capabilities,
        sim ? "simulation,telemetry,events" : "telemetry,events,settings");
  if (sim)
    scenario(1);
  mode = sim ? SIMULATION : OFFLINE;
  log("SYSTEM", "boot");
}
void SystemManager::tick(Sec now, Sec utc, bool linked) {
  v.now = now;
  v.clock = utc;
  v.put(uptime, now);
  v.set(timestamp, iso(utc));
  v.set(lastUpdated, iso(utc));
  if (v.simulation)
    fake.tick(v);
  // A last known point is never advertised as a live fix.
  if (!v.equals(gpsFix, true) && history.last.when > 0) {
    v.put(lastFixLatitude, history.last.lat, Gnss);
    v.put(lastFixLongitude, history.last.lon, Gnss);
    if (utc >= history.last.when)
      v.put(lastFixAge, utc - history.last.when, Calculated);
    else
      v.clear(lastFixAge);
  } else {
    v.clear(lastFixLatitude);
    v.clear(lastFixLongitude);
    v.clear(lastFixAge);
  }
  if (v.has(fuelLevelLiters))
    v.put(fuelPercentage,
          std::min(100., 100 * v.num(fuelLevelLiters) / cfg.tank), Calculated,
          10);
  else
    v.clear(fuelPercentage);
  if (recovering && utc && utc >= history.checkpoint) {
    if (utc - history.checkpoint <= 300) {
      recorder.active = history.interrupted;
      recorder.last = now;
      v.put(tripDistance, recorder.active.km, Calculated);
      log("STORAGE", "trip_resumed", "INFO", "ok", true);
    } else {
      auto t = history.interrupted;
      t.closed = true;
      t.end = history.checkpoint;
      history.trips.push(t);
      log("STORAGE", "trip_interrupted", "WARN", "partial", true);
    }
    history.interrupted = {};
    recovering = false;
  }
  unsigned points = history.points.used;
  if (!recovering && recorder.update(v, history))
    log("SYSTEM", "trip_finished");
  if (!v.simulation && !recovering && utc) {
    history.interrupted = recorder.active;
    if (recorder.active.id && v.has(speed))
      history.checkpoint = utc;
  }
  if (history.points.used != points || (recorder.active.id && v.has(speed)))
    dirty = true;
  power.update(v, cfg, linked || updating);
  v.set(powerMode, power.mode);
  mode = critical                            ? FAULT
         : updating                          ? UPDATING
         : v.simulation                      ? SIMULATION
         : !strcmp(power.mode, "DRIVING")    ? DRIVING
         : !strcmp(power.mode, "DEEP_SLEEP") ? DEEP_SLEEP
         : !strcmp(power.mode, "LOW_POWER")  ? LOW_POWER
         : !strcmp(power.mode, "PARKED")     ? PARKED
         : !connected && !linked             ? OFFLINE
                                             : NORMAL;
  static const char *labels[] = {"BOOTING",    "INITIALIZING", "NORMAL",
                                 "PARKED",     "DRIVING",      "LOW_POWER",
                                 "DEEP_SLEEP", "OFFLINE",      "UPDATING",
                                 "RECOVERY",   "SIMULATION",   "FAULT"};
  if (recovering && !critical && !updating)
    mode = RECOVERY;
  v.set(systemMode, labels[mode]);
  v.flag(isOnline, connected || linked);
}
Delivery SystemManager::invoke(const Command &cmd, CommandTrace *trace) {
  auto res =
      commands.apply(v,
                     v.simulation ? static_cast<AlarmAdapter &>(fake)
                                  : static_cast<AlarmAdapter &>(disabled),
                     cmd, trace);
  log("ALARM", "command", "INFO", resultName[res]);
  return res;
}
void MockModem::set(VehicleState &v, bool up) {
  v.flag(isOnline, up, Demo);
  v.set(connectionType, up ? "LTE" : "offline", Demo);
  if (up) {
    v.put(signalStrength, -75, Demo);
    v.set(networkType, "4G", Demo);
  } else
    v.clear(signalStrength);
}
void MockGnss::set(VehicleState &v, bool fix) {
  v.flag(gpsFix, fix, Demo);
  if (fix) {
    v.put(latitude, 54.9848, Demo);
    v.put(longitude, 73.3682, Demo);
    v.put(satellites, 11, Demo);
  } else {
    v.clear(latitude);
    v.clear(longitude);
    v.clear(satellites);
  }
}
void MockVehicleDiagnostics::base(VehicleState &v) {
  v.set(gearPosition, "P", Demo);
  v.put(speed, 0, Demo);
  v.put(rpm, 0, Demo);
  v.put(engineTemperature, -12, Demo);
  v.put(fuelLevelLiters, 32, Demo);
  v.put(odometer, 156284, Demo);
  v.put(estimatedRange, 385, Demo);
}
void MockTemperatureSensor::set(VehicleState &v, double t) {
  v.put(cabinTemperature, t, Demo);
  v.put(cabinHumidity, 38, Demo);
}
void MockMotionSensor::move(VehicleState &v) {
  v.flag(motion, true, Demo);
  v.put(speed, 45, Demo);
  v.flag(parkingBrake, false, Demo);
  v.set(gearPosition, "D", Demo);
  v.set(engineStartType, "driver", Demo);
  v.set(engineState, "running", Demo);
  v.put(rpm, 2000, Demo);
}
void MockBatteryMonitor::set(VehicleState &v, double value) {
  v.put(batteryVoltage, value, Demo);
}
void SystemManager::scenario(int n) {
  if (!v.simulation || n < 1 || n > 20)
    return;
  fake.end = 0;
  recorder = {};
  for (int i = securityState; i <= diagnosticErrors; i++)
    v.clear(Field(i));
  v.clear(Field::motion);
  v.clear(lastError);
  v.put(fuelTankCapacity, cfg.tank);
  v.set(vehicleId, "DEMO-GRANTA", Demo);
  v.set(securityState, "armed", Demo);
  v.flag(alarmState, false, Demo);
  v.set(engineState, "off", Demo);
  v.flag(parkingBrake, true, Demo);
  v.flag(headlights, false, Demo);
  for (auto k : {driverDoor, frontPassengerDoor, rearLeftDoor, rearRightDoor,
                 trunk, hood})
    v.flag(k, false, Demo);
  connected = n != 11;
  MockModem::set(v, connected);
  MockGnss::set(v, n != 12);
  if (n != 12)
    history.last = {v.num(latitude), v.num(longitude), v.clock};
  MockVehicleDiagnostics::base(v);
  MockTemperatureSensor::set(v, -8);
  MockBatteryMonitor::set(v, 12.7);
  switch (n) {
  case 2:
    v.set(securityState, "open", Demo);
    break;
  case 3:
    v.set(securityState, "open", Demo);
    v.clear(engineStartType);
    break;
  case 4:
  case 5:
    fake.request(v, {"scenario", v[deviceId].text, "start", v.clock,
                     v.clock + 10, true});
    v.put(engineTemperature, 54, Demo);
    MockTemperatureSensor::set(v, 6);
    if (n == 5) {
      fake.end = v.now + 5;
      if (v.clock)
        v.set(engineStopAt, iso(v.clock + 5), Demo);
    }
    break;
  case 6:
    v.flag(driverDoor, true, Demo);
    break;
  case 7:
    v.flag(trunk, true, Demo);
    break;
  case 8:
    v.flag(hood, true, Demo);
    break;
  case 9:
    MockBatteryMonitor::set(v, 10.8);
    break;
  case 10:
    v.put(fuelLevelLiters, 3, Demo);
    break;
  case 11:
    log("NETWORK", "loss", "WARN");
    break;
  case 12:
    log("GNSS", "no_fix", "WARN");
    break;
  case 13:
    log("NETWORK", "restored", "INFO", "ok", true);
    break;
  case 14:
    MockMotionSensor::move(v);
    break;
  case 15:
    v.flag(alarmState, true, Demo);
    v.set(securityState, "alarm", Demo);
    break;
  case 16:
    v.set(engineState, "error", Demo);
    log("ALARM", "start_failed", "ERROR", "failed");
    break;
  case 17:
    v.set(bootId, "sim-reboot-" + std::to_string(history.counter));
    log("SYSTEM", "restart");
    break;
  case 18:
    v.clear(cabinTemperature);
    v.clear(cabinHumidity);
    log("SENSORS", "sensor_lost", "WARN");
    break;
  case 19:
    update.pending = true;
    update.selftest(false);
    log("OTA", "rollback", "WARN", "rollback", true);
    break;
  case 20: {
    Record<int> a{1, 1}, b{2, 2};
    a.seal();
    b.seal();
    b.body = 0;
    if (newest(a, b) == &a)
      log("STORAGE", "torn_recovered", "WARN", "restored", true);
    break;
  }
  default:
    break;
  }
}
} // namespace nova
