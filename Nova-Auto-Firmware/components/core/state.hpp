#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>
namespace nova {
using std::string;
using Sec = int64_t;
inline constexpr char version[] = "0.4.0";
enum Field {
  deviceId,
  vehicleId,
  firmwareVersion,
  hardwareVersion,
  bootId,
  uptime,
  timestamp,
  lastUpdated,
  isOnline,
  connectionType,
  signalStrength,
  mobileOperator,
  networkType,
  securityState,
  alarmState,
  engineState,
  engineStartType,
  engineStartedAt,
  engineStopAt,
  engineTemperature,
  cabinTemperature,
  cabinHumidity,
  pressure,
  outsideTemperature,
  transmissionTemperature,
  batteryVoltage,
  backupBatteryVoltage,
  backupBatteryPercentage,
  fuelLevelLiters,
  fuelTankCapacity,
  fuelPercentage,
  estimatedRange,
  averageFuelConsumption,
  odometer,
  tripDistance,
  speed,
  rpm,
  gearPosition,
  currentGear,
  driverDoor,
  frontPassengerDoor,
  rearLeftDoor,
  rearRightDoor,
  trunk,
  hood,
  headlights,
  parkingBrake,
  latitude,
  longitude,
  altitude,
  heading,
  gpsAccuracy,
  satellites,
  gpsFix,
  gpsTimestamp,
  diagnosticErrors,
  capabilities,
  powerMode,
  lastError,
  systemMode,
  intakeTemperature,
  engineLoad,
  throttle,
  fuelRate,
  networkIp,
  motion,
  externalPower,
  lastFixLatitude,
  lastFixLongitude,
  lastFixAge,
  Count
};
inline constexpr const char *names[] = {"deviceId",
                                        "vehicleId",
                                        "firmwareVersion",
                                        "hardwareVersion",
                                        "bootId",
                                        "uptime",
                                        "timestamp",
                                        "lastUpdated",
                                        "isOnline",
                                        "connectionType",
                                        "signalStrength",
                                        "mobileOperator",
                                        "networkType",
                                        "securityState",
                                        "alarmState",
                                        "engineState",
                                        "engineStartType",
                                        "engineStartedAt",
                                        "engineStopAt",
                                        "engineTemperature",
                                        "cabinTemperature",
                                        "cabinHumidity",
                                        "pressure",
                                        "outsideTemperature",
                                        "transmissionTemperature",
                                        "batteryVoltage",
                                        "backupBatteryVoltage",
                                        "backupBatteryPercentage",
                                        "fuelLevelLiters",
                                        "fuelTankCapacity",
                                        "fuelPercentage",
                                        "estimatedRange",
                                        "averageFuelConsumption",
                                        "odometer",
                                        "tripDistance",
                                        "speed",
                                        "rpm",
                                        "gearPosition",
                                        "currentGear",
                                        "driverDoor",
                                        "frontPassengerDoor",
                                        "rearLeftDoor",
                                        "rearRightDoor",
                                        "trunk",
                                        "hood",
                                        "headlights",
                                        "parkingBrake",
                                        "latitude",
                                        "longitude",
                                        "altitude",
                                        "heading",
                                        "gpsAccuracy",
                                        "satellites",
                                        "gpsFix",
                                        "gpsTimestamp",
                                        "diagnosticErrors",
                                        "capabilities",
                                        "powerMode",
                                        "lastError",
                                        "systemMode",
                                        "intakeTemperature",
                                        "engineLoad",
                                        "throttle",
                                        "fuelRate",
                                        "networkIp",
                                        "motion",
                                        "externalPower",
                                        "lastFixLatitude",
                                        "lastFixLongitude",
                                        "lastFixAge"};
enum Source {
  System,
  Alarm,
  OBD,
  Modem,
  Gnss,
  Climate,
  Battery,
  Accelerometer,
  Calculated,
  Demo
};
enum Kind { Missing, Number, Boolean, Text };
struct Reading {
  double n = 0;
  Sec at = 0, utc = 0;
  unsigned ttl = 0;
  char text[48]{};
  Source source = System;
  Kind kind = Missing;
  bool trusted = false;
  bool fresh(Sec t) const {
    return kind != Missing && trusted && t >= at && (!ttl || t - at <= ttl);
  }
  string value() const;
};
string quote(const string &s);
string iso(Sec t);
struct VehicleState {
  std::array<Reading, Count> fields{};
  Sec now = 0, clock = 0;
  bool simulation = false;
  uint32_t seq = 0;
  Reading &operator[](Field k) { return fields[k]; }
  const Reading &operator[](Field k) const { return fields[k]; }
  void put(Field k, double x, Source s = System, unsigned ttl = 0);
  void flag(Field k, bool value, Source s = System, unsigned ttl = 0);
  void set(Field k, const string &v, Source s = System, unsigned ttl = 0);
  void clear(Field k) { fields[k] = {}; }
  bool has(Field k) const { return fields[k].fresh(now); }
  double num(Field k) const { return has(k) ? fields[k].n : NAN; }
  bool is(Field k, const char *s) const {
    return has(k) && fields[k].kind == Text && !strcmp(fields[k].text, s);
  }
  bool equals(Field k, bool x) const {
    return has(k) && fields[k].kind == Boolean && fields[k].n == x;
  }
  string compact();
  string json(bool metadata = false) const;
  string telemetry() const;
  string details(Field k) const;
};
template <class T, size_t N> struct Ring {
  T a[N]{};
  unsigned first = 0, used = 0, overflow = 0;
  void push(T x) {
    if (used == N) {
      pop();
      overflow++;
    }
    a[(first + used++) % N] = x;
  }
  const T &at(unsigned i) const { return a[(first + i) % N]; }
  void pop() {
    if (used) {
      first = (first + 1) % N;
      used--;
    }
  }
};
uint32_t crc(const void *p, size_t n);
template <class T> struct Record {
  uint32_t generation = 0;
  T body{};
  uint32_t sum = 0;
  void seal() {
    sum = crc(this, reinterpret_cast<const char *>(&sum) -
                        reinterpret_cast<const char *>(this));
  }
  bool valid() const {
    return generation &&
           sum == crc(this, reinterpret_cast<const char *>(&sum) -
                                reinterpret_cast<const char *>(this));
  }
};
template <class T>
const Record<T> *newest(const Record<T> &a, const Record<T> &b) {
  return a.valid() && (!b.valid() || int32_t(a.generation - b.generation) > 0)
             ? &a
         : b.valid() ? &b
                     : nullptr;
}
} // namespace nova
