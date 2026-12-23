#include "state.hpp"
#include <ctime>
namespace nova {
string quote(const string &s) {
  string o = "\"";
  for (unsigned char c : s) {
    if (c == '"' || c == '\\')
      o += '\\';
    if (c >= 32 && c <= 126)
      o += char(c);
    else
      o += '?';
  }
  return o + '"';
}
string iso(Sec t) {
  if (t <= 0)
    return "";
  time_t x = t;
  tm b{};
  char out[28]{};
#ifdef _WIN32
  gmtime_s(&b, &x);
#else
  gmtime_r(&x, &b);
#endif
  strftime(out, sizeof(out), "%Y-%m-%dT%H:%M:%SZ", &b);
  return out;
}
string Reading::value() const {
  if (kind == Text)
    return quote(text);
  if (kind == Boolean)
    return n ? "true" : "false";
  if (kind == Missing || !std::isfinite(n))
    return "null";
  char b[40];
  snprintf(b, sizeof(b), "%.10g", n);
  return b;
}
void VehicleState::put(Field k, double n, Source s, unsigned ttl) {
  auto &r = fields[k];
  r = {};
  r.n = n;
  r.at = now;
  r.utc = clock;
  r.source = s;
  r.ttl = ttl;
  r.kind = Number;
  r.trusted = std::isfinite(n);
}
void VehicleState::flag(Field k, bool v, Source s, unsigned ttl) {
  put(k, v ? 1 : 0, s, ttl);
  fields[k].kind = Boolean;
}
void VehicleState::set(Field k, const string &v, Source s, unsigned ttl) {
  if (v.empty() || v.size() >= sizeof(fields[k].text)) {
    clear(k);
    return;
  }
  put(k, 0, s, ttl);
  auto &r = fields[k];
  r.kind = Text;
  memcpy(r.text, v.c_str(), v.size() + 1);
}
string VehicleState::compact() {
  string o = "{\"v\":1,\"id\":" + fields[deviceId].value() +
             ",\"seq\":" + std::to_string(++seq) +
             ",\"firmware\":" + quote(simulation ? "SIM-0.4.0" : version) +
             ",\"uptime\":" + std::to_string(now) +
             ",\"simulation\":" + (simulation ? "true" : "false");
  // Keep the measurements ahead of optional timing information in BLE.
  string ages;
  auto add = [&](Field f, const char *key) {
    if (!has(f))
      return;
    auto kv = "," + quote(key) + ":" + fields[f].value();
    if (o.size() + kv.size() >= 512)
      return;
    o += kv;
    if (fields[f].kind == Number && fields[f].ttl && f != latitude &&
        f != longitude && f != lastFixAge)
      ages += (ages.empty() ? "" : ",") + quote(key) + ":[" +
              std::to_string(now - fields[f].at) + "," +
              std::to_string(fields[f].ttl) + "]";
  };
  if (has(latitude) && has(longitude) && equals(gpsFix, true)) {
    add(latitude, "lat");
    add(longitude, "lon");
  } else if (has(lastFixLatitude) && has(lastFixLongitude) && has(lastFixAge)) {
    add(lastFixLatitude, "lastLat");
    add(lastFixLongitude, "lastLon");
  }
  add(lastFixAge, "gpsAge");
  add(gpsFix, "fix");
  add(engineTemperature, "temp");
  add(cabinTemperature, "inside");
  add(outsideTemperature, "outside");
  add(transmissionTemperature, "oil");
  add(fuelLevelLiters, "fuel");
  add(estimatedRange, "range");
  add(batteryVoltage, "volts");
  add(odometer, "odo");
  add(speed, "speed");
  add(rpm, "rpm");
  add(heading, "heading");
  add(satellites, "sat");
  add(gpsAccuracy, "accuracy");
  add(cabinHumidity, "humidity");
  add(pressure, "pressure");
  add(backupBatteryVoltage, "backup");
  add(signalStrength, "dbm");
  add(networkType, "mobile");
  add(currentGear, "currentGear");
  add(securityState, "security");
  add(engineState, "engine");
  add(engineStartType, "source");
  add(gearPosition, "gear");
  add(driverDoor, "driverDoor");
  add(frontPassengerDoor, "frontPassengerDoor");
  add(rearLeftDoor, "rearLeftDoor");
  add(rearRightDoor, "rearRightDoor");
  add(trunk, "trunk");
  add(hood, "hood");
  add(parkingBrake, "brake");
  add(headlights, "lights");
  add(diagnosticErrors, "dtc");
  add(engineLoad, "load");
  add(intakeTemperature, "intake");
  add(throttle, "throttle");
  add(fuelRate, "rate");
  // Include only complete pairs. Omitting a pair means packet time only.
  while (!ages.empty() && o.size() + ages.size() + 11 > 512) {
    auto pos = ages.rfind("],");
    if (pos == string::npos)
      ages.clear();
    else
      ages.resize(pos + 1);
  }
  if (!ages.empty())
    o += ",\"ages\":{" + ages + "}";
  return o + "}";
}
string VehicleState::details(Field k) const {
  const auto &r = fields[k];
  static constexpr const char *src[] = {
      "system", "alarm",   "obd",    "modem",   "gnss",
      "bme280", "battery", "lis3dh", "derived", "simulation"};
  return "{\"source\":" + quote(src[r.source]) +
         ",\"available\":" + (r.kind == Missing ? "false" : "true") +
         ",\"trusted\":" + (r.trusted ? "true" : "false") +
         ",\"fresh\":" + (r.fresh(now) ? "true" : "false") +
         ",\"ttl\":" + std::to_string(r.ttl) +
         ",\"received\":" + (r.utc ? quote(iso(r.utc)) : "null") + ",\"age\":" +
         (r.kind == Missing ? "null" : std::to_string(now - r.at)) + "}";
}
string VehicleState::telemetry() const {
  // The full diagnostic schema includes missing data. Keep MQTT compact and
  // leave space in the outbox for health and events even on classic ESP32.
  string o = json();
  o.pop_back();
  o += ",\"metadata\":{";
  bool first = true;
  for (int i = 0; i < Count; ++i) {
    const auto f = Field(i);
    if (!has(f) || !fields[i].ttl)
      continue;
    const auto item = quote(names[i]) + ":" + details(f);
    if (o.size() + item.size() + 3 > 6656)
      break;
    if (!first)
      o += ",";
    o += item;
    first = false;
  }
  return o + "}}";
}
string VehicleState::json(bool metadata) const {
  string o = "{\"schemaVersion\":1,\"simulation\":";
  o += simulation ? "true" : "false";
  for (int i = 0; i < Count; i++)
    o += "," + quote(names[i]) + ":" +
         (has(Field(i)) ? fields[i].value() : "null");
  if (metadata) {
    o += ",\"metadata\":{";
    for (int i = 0; i < Count; i++)
      o += (i ? "," : "") + quote(names[i]) + ":" + details(Field(i));
    o += "}";
  }
  return o + "}";
}
uint32_t crc(const void *p, size_t n) {
  uint32_t c = ~0u;
  const uint8_t *b = static_cast<const uint8_t *>(p);
  while (n--) {
    c ^= *b++;
    for (int i = 0; i < 8; i++)
      c = (c >> 1) ^ ((0u - (c & 1u)) & 0xedb88320u);
  }
  return ~c;
}
} // namespace nova
