#include "engine.hpp"
#include "recovery.hpp"
#include "s3_board.hpp"
#include <iostream>
#include <thread>
#ifdef USE_UNITY
#include "unity.h"
extern "C" void setUp() {}
extern "C" void tearDown() {}
#define REQUIRE TEST_ASSERT_TRUE
#else
#define REQUIRE(x)                                                             \
  do {                                                                         \
    if (!(x)) {                                                                \
      std::cerr << "failed " << __LINE__ << " " #x << std::endl;               \
      abort();                                                                 \
    }                                                                          \
  } while (0)
#define RUN_TEST(f)                                                            \
  do {                                                                         \
    f();                                                                       \
    std::cout << #f << " passed\n";                                            \
  } while (0)
#endif
using namespace nova;
static const Sec utc = 1798000000;
static Command cmd(const char *id, const char *op = "start") {
  return {id, "NOVA-DEMO-001", op, utc, utc + 20, true};
}
static void absentPeripherals() {
  SystemManager s;
  s.boot("nova-1", "N16", "1", false);
  s.tick(1, 0);
  REQUIRE(s.mode == OFFLINE);
  REQUIRE(!s.v.has(hood) && !s.v.equals(hood, false));
  REQUIRE(!s.v.has(timestamp));
  REQUIRE(s.v.json().find("\"speed\":null") != string::npos);
  s.v.put(speed, 0, OBD, 5);
  REQUIRE(s.v.has(speed) && s.v.num(speed) == 0);
  s.tick(7, utc);
  REQUIRE(!s.v.has(speed));
  REQUIRE(s.v.has(timestamp));
  s.v.put(batteryVoltage, 12.6, Battery, 10);
  s.v.now += 3;
  const auto compact = s.v.compact();
  REQUIRE(compact.find("\"volts\":[3,10]") != string::npos);
  REQUIRE(compact.size() <= 512);
  const auto wire = s.v.telemetry();
  REQUIRE(wire.find("\"metadata\":{") != string::npos);
  REQUIRE(wire.find("\"batteryVoltage\":{\"source\":\"battery\"") !=
          string::npos);
  REQUIRE(wire.find("\"age\":3") != string::npos);
  REQUIRE(wire.size() <= 6656);
  s.v.now -= 3;
  s.v.put(latitude, NAN, Gnss);
  REQUIRE(!s.v.has(latitude));
  s.critical = true;
  s.tick(8, utc);
  REQUIRE(s.mode == FAULT);
}
static void commands() {
  SystemManager s;
  s.boot("", "", "", true);
  s.tick(1, utc);
  auto invalid = cmd("no");
  invalid.authorized = false;
  REQUIRE(s.invoke(invalid) == REJECTED);
  invalid = cmd("r");
  invalid.retained = true;
  REQUIRE(s.invoke(invalid) == REJECTED);
  invalid = cmd("e");
  invalid.created -= 25;
  invalid.expires -= 25;
  REQUIRE(s.invoke(invalid) == EXPIRED);
  invalid = cmd("ab");
  invalid.target = "wrong";
  REQUIRE(s.invoke(invalid) == REJECTED);
  REQUIRE(s.invoke(cmd("u", "other")) == REJECTED);
  REQUIRE(s.invoke(cmd("a")) == COMPLETED);
  REQUIRE(s.invoke(cmd("a")) == REJECTED);
  REQUIRE(s.invoke(cmd("ext", "extend")) == COMPLETED);
  REQUIRE(s.invoke(cmd("z", "stop")) == COMPLETED);
  s.scenario(14);
  REQUIRE(s.invoke(cmd("b", "stop")) == REJECTED);
  s.scenario(8);
  REQUIRE(s.invoke(cmd("c")) == REJECTED);
  s.scenario(1);
  s.v.clear(hood);
  REQUIRE(s.invoke(cmd("d")) == REJECTED);
  s.scenario(9);
  REQUIRE(s.invoke(cmd("low")) == REJECTED);
  s.scenario(1);
  s.v.clear(gearPosition);
  REQUIRE(s.invoke(cmd("g")) == REJECTED);
  s.scenario(4);
  s.tick(1001, utc + 1000);
  REQUIRE(s.v.is(engineState, "off"));
}
static void boundaries() {
  SystemManager s;
  s.boot("nova-1", "N16", "1", false);
  s.tick(1, utc);
  s.scenario(2);
  REQUIRE(!s.v.has(securityState));
  Command c = cmd("a");
  c.target = "nova-1";
  REQUIRE(s.invoke(c) == REJECTED);
  REQUIRE(s.fake.request(s.v, c) == REJECTED);
  c.op = "status";
  REQUIRE(s.invoke(c) == COMPLETED);
  s.commands.lock.test_and_set();
  REQUIRE(s.invoke(c) == REJECTED);
  s.commands.lock.clear();
}
static void gpsAndTravel() {
  Fix f{};
  REQUIRE(!parseFix("+CGPSINFO: ,,,,,,,,", f));
  REQUIRE(!parseFix("+CGPSINFO: 9061,W,00000,N", f));
  REQUIRE(
      parseFix("+CGPSINFO: 5459.0,N,07322.0,E,231226,023001.0,95,10,42", f));
  REQUIRE(parseFix(
      "+CGNSSINFO: "
      "3,09,05,00,5459.0,N,07322.0,E,231226,023001.0,95,10,42,1.1,0.8,0.7",
      f));
  REQUIRE(f.sats == 14 && f.hdop == 0.8 && !std::isfinite(f.accuracy));
  REQUIRE(!parseFix("+CGNSSINFO: ,,,,,,,,,,,,,,,", f));
  REQUIRE(fabs(f.kmh - 18.52) < .01);
  REQUIRE(iso(f.utc) == "2026-12-23T02:30:01Z");
  REQUIRE(fabs(distance({0, 0, 0}, {1, 0, 0}) - 111.195) < .1);
  SystemManager s;
  s.boot("id", "N16", "1", false);
  s.tick(1, f.utc);
  REQUIRE(s.gps.apply(s.v, s.history, f));
  s.tick(2, f.utc + 1);
  REQUIRE(s.recorder.active.id != 0);
  auto last = s.history.last;
  f.lat += 5;
  REQUIRE(!s.gps.apply(s.v, s.history, f));
  REQUIRE(s.history.last.lat == last.lat);
  s.tick(7, f.utc + 6);
  REQUIRE(s.v.has(lastFixLatitude) && s.v.num(lastFixAge) == 6);
  REQUIRE(!s.v.has(speed));
  f.lat = last.lat + .00035;
  REQUIRE(s.gps.apply(s.v, s.history, f));
  s.tick(8, f.utc + 7);
  REQUIRE(s.recorder.active.km > .03);
  SystemManager restored;
  restored.history = s.history;
  restored.boot("id", "N16", "2", false);
  restored.tick(1, 0);
  REQUIRE(!restored.recorder.active.id);
  restored.tick(2, f.utc + 15);
  REQUIRE(restored.recorder.active.id == s.recorder.active.id);
  REQUIRE(restored.recorder.active.km == s.recorder.active.km);
  SystemManager late;
  late.history = s.history;
  late.boot("id", "N16", "3", false);
  late.tick(1, f.utc + 600);
  REQUIRE(!late.recorder.active.id && late.history.trips.used == 1);
  late.tick(2, f.utc + 601);
  REQUIRE(late.history.trips.used == 1);
  s.v.put(speed, 0, OBD);
  for (int i = 9; i <= 140; i++)
    s.tick(i, f.utc + i);
  REQUIRE(s.history.trips.used == 1 && s.history.trips.at(0).stopped >= 120);
  REQUIRE(!s.v.has(latitude));
}
static void storage() {
  Ring<int, 3> r;
  for (int n = 0; n < 100; n++)
    r.push(n);
  REQUIRE(r.used == 3 && r.at(0) == 97 && r.overflow == 97);
  Record<Settings> a{1, {}}, b{2, {}};
  a.seal();
  b.seal();
  REQUIRE(newest(a, b) == &b);
  b.body.offset = 42;
  REQUIRE(!b.body.valid());
  REQUIRE(newest(a, b) == &a);
  a.sum++;
  REQUIRE(newest(a, b) == nullptr);
  Settings c;
  c.schema = 1;
  REQUIRE(c.migrate());
  c.schema = 9;
  REQUIRE(!c.migrate());
  Record<History> h{};
  h.generation = 1;
  h.body.counter = 83;
  h.seal();
  auto restore = h;
  REQUIRE(restore.valid() && restore.body.counter == 83);
  restore.body.counter++;
  REQUIRE(!restore.valid());
}
static void historyAndScenarios() {
  SystemManager s;
  s.boot("", "", "sim", true);
  s.tick(1, utc);
  auto &h = s.history;
  REQUIRE(h.valid() && h.unsentEvent());
  h.lastSentEvent = h.unsentEvent()->id;
  REQUIRE(!h.unsentEvent() && h.events.used == 1);
  for (unsigned i = 0; i < 32; ++i)
    s.log("SYSTEM", "test");
  REQUIRE(h.unsentEvent() && h.unsentEvent()->id == 10 && h.events.used == 24);
  s.scenario(5);
  REQUIRE(s.v.is(engineStopAt, iso(utc + 5).c_str()));
  s.tick(6, utc + 5);
  REQUIRE(s.v.is(engineState, "off"));
  s.scenario(14);
  REQUIRE(s.v.equals(parkingBrake, false));
  s.scenario(12);
  s.tick(70, utc + 69);
  REQUIRE(!s.v.has(latitude) && s.v.num(lastFixAge) == 64);
  REQUIRE(s.v.compact().find("\"lat\":") == string::npos);
  h.events.used = 25;
  REQUIRE(!h.valid());
}
static void sensorsAndPower() {
  SystemManager s;
  s.boot("id", "N16", "1", false);
  s.tick(5, utc);
  REQUIRE(s.battery.sample(s.v, s.cfg, 10.5));
  REQUIRE(!s.battery.sample(s.v, s.cfg, 10.4));
  REQUIRE(!s.v.has(backupBatteryPercentage));
  REQUIRE(s.motion.sample(s.v, s.cfg, 0, 0, 1) == nullptr);
  s.motion.sample(s.v, s.cfg, 2, 0, 1);
  REQUIRE(!s.v.has(motion));
  s.v.put(speed, 0);
  s.v.set(engineState, "off");
  s.v.set(gearPosition, "P");
  s.v.flag(parkingBrake, true);
  s.cfg.economy = Saver;
  s.tick(6, utc + 1);
  REQUIRE(s.mode == DEEP_SLEEP);
  s.tick(7, utc + 2, true);
  REQUIRE(s.mode != DEEP_SLEEP);
  s.battery.sample(s.v, s.cfg, 0);
  s.tick(8, utc + 3);
  REQUIRE(s.v.is(powerMode, "EMERGENCY_POWER"));
}
static void ota() {
  SystemManager s;
  s.boot("id", "N16", "1", false);
  s.tick(1, utc);
  REQUIRE(!s.update.safe(s.v));
  s.v.put(speed, 0);
  s.v.set(engineState, "off");
  s.v.flag(externalPower, true);
  s.v.flag(parkingBrake, true);
  s.v.set(gearPosition, "P");
  s.v.put(batteryVoltage, 12.7);
  REQUIRE(s.update.allowed(s.v, "N16", "0.4.1", 300, 400, true));
  REQUIRE(!s.update.allowed(s.v, "N8", "0.4.1", 300, 400, true));
  REQUIRE(!s.update.allowed(s.v, "N16", "0.4.0", 300, 400, true));
  REQUIRE(!s.update.allowed(s.v, "N16", "0.4.1", 500, 400, true));
  REQUIRE(!s.update.allowed(s.v, "N16", "0.4.1", 300, 400, false));
  s.v.put(speed, 1);
  REQUIRE(!s.update.safe(s.v));
  s.update.pending = true;
  s.update.selftest(false);
  REQUIRE(s.update.rollback);
}
static void network() {
  MockCloudTransport c;
  SystemManager s;
  s.boot("", "", "1", true);
  s.scenario(11);
  s.tick(1, utc);
  c.connected = s.connected;
  REQUIRE(!c.send(s.v));
  s.scenario(13);
  s.tick(2, utc);
  c.connected = s.connected;
  REQUIRE(c.send(s.v));
  Backoff b;
  for (int i = 0; i < 100; i++) {
    b.fail(1, i);
    REQUIRE(b.until > 1 && b.until <= 321);
  }
  b.reset();
  REQUIRE(b.tries == 0);
}
static void endurance() {
  SystemManager s;
  s.boot("", "", "1", true);
  std::thread reader([&] {
    for (int n = 0; n < 4000; n++) {
      std::lock_guard<std::mutex> l(s.guard);
      if (s.v.compact().size() > 512)
        abort();
    }
  });
  for (int n = 0; n < 604800; n++) {
    std::lock_guard<std::mutex> l(s.guard);
    s.tick(n, utc + n);
    if (n % 300 == 0)
      s.scenario((n / 300) % 20 + 1);
  }
  reader.join();
  REQUIRE(s.history.events.used <= 24);
  REQUIRE(s.history.events.overflow > 0);
}
static void configurationDamage() {
  Record<Settings> a{1, {}}, b{2, {}};
  Settings result;
  a.body.tank = 45;
  a.seal();
  b.body.tank = 0;
  b.seal();
  REQUIRE(recoverSettings(a, b, result) == &a);
  REQUIRE(result.tank == 45);
  b.body.tank = 55;
  b.body.schema = 1;
  b.seal();
  REQUIRE(recoverSettings(a, b, result) == &b);
  REQUIRE(result.valid() && result.tank == 55);
  b.body.offset = 12;
  a.sum ^= 1;
  REQUIRE(!recoverSettings(a, b, result));
}
static void memoryAndTransfer() {
  REQUIRE(memoryHealthy(14000, 768));
  REQUIRE(!memoryHealthy(13999, 800));
  REQUIRE(!memoryHealthy(16000, 767));
  REQUIRE(chunkAllowed(160, 160, 40, 200));
  REQUIRE(!chunkAllowed(160, 160, 41, 200));
  REQUIRE(!chunkAllowed(160, 0, 40, 200));
  REQUIRE(!chunkAllowed(0, 0, SIZE_MAX, 200));
  REQUIRE(!transferExpired(false, 29, true));
  REQUIRE(transferExpired(false, 30, true));
  REQUIRE(transferExpired(true, 1, true));
  REQUIRE(transferExpired(false, 1, false));
  REQUIRE(!transferComplete(true, false, 200, 200));
  REQUIRE(!transferComplete(true, true, 199, 200));
  REQUIRE(!transferComplete(false, true, 200, 200));
  REQUIRE(transferComplete(true, true, 200, 200));
}
static void outages() {
  REQUIRE(!strcmp(simIssue("+CPIN: SIM PUK"), "sim_puk"));
  REQUIRE(!strcmp(simIssue("+CPIN: SIM PIN"), "sim_pin"));
  REQUIRE(!strcmp(simIssue("+CME ERROR: SIM not inserted"), "sim_missing"));
  REQUIRE(!simIssue("+CPIN: READY"));
  REQUIRE(!networkIssue(5) && !networkIssue(1));
  REQUIRE(!strcmp(networkIssue(3), "registration_denied"));
  REQUIRE(!strcmp(endpointIssue(true, false, false), "dns_failed"));
  REQUIRE(!strcmp(endpointIssue(false, true, false), "tls_failed"));
  REQUIRE(
      !strcmp(endpointIssue(false, false, false, 503), "server_unavailable"));
  REQUIRE(!strcmp(endpointIssue(false, false, false, 403), "auth_rejected"));
  SystemManager s;
  s.boot("nova-1", "N16", "1", false);
  Outage outage;
  outage.report(s, "PPP", "dial_failed", 5);
  outage.report(s, "PPP", "dial_failed", 7);
  outage.report(s, "PPP", nullptr, 9);
  REQUIRE(s.history.events.used == 3);
  REQUIRE(s.history.events.at(2).ms == 4000 &&
          s.history.events.at(2).recovered);
}
static void commandStages() {
  SystemManager s;
  s.boot("nova-1", "N16", "1", false);
  s.tick(1, utc);
  Command c{"status-1", "nova-1", "status", utc, utc + 10, true};
  CommandTrace t;
  REQUIRE(s.invoke(c, &t) == COMPLETED);
  REQUIRE(t.count == 5 && t.stages[0] == RECEIVED &&
          t.stages[1] == VALIDATING && t.stages[2] == ACCEPTED &&
          t.stages[3] == EXECUTING && t.stages[4] == COMPLETED);
  CommandTrace again;
  REQUIRE(s.invoke(c, &again) == REJECTED);
  REQUIRE(again.count == 3 && again.stages[2] == REJECTED);
  s.v.put(engineLoad, 21, OBD);
  s.v.set(diagnosticErrors, "P0300", OBD);
  auto packet = s.v.compact();
  REQUIRE(packet.find("\"load\":21") != string::npos &&
          packet.find("P0300") != string::npos);
}
static void s3Profile() {
  for (int pin :
       {-2, 0,  3,  15, 16, 19, 20, 22, 25, 26, 27, 28, 29, 30, 31, 32,
        33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 48, 49})
    REQUIRE(!s3::external(pin));
  for (int pin : {-1, 4, 8, 9, 10, 11, 17, 18})
    REQUIRE(s3::external(pin));
  REQUIRE(!s3::wakeup(47));
  REQUIRE(s3::capacity(16777216, 8388608));
  REQUIRE(!s3::capacity(16777216, 0));
  REQUIRE(!s3::capacity(16777216, 4194304));
  REQUIRE(!s3::capacity(8388608, 8388608));
}
int main() {
#ifdef USE_UNITY
  UNITY_BEGIN();
#endif
  RUN_TEST(configurationDamage);
  RUN_TEST(memoryAndTransfer);
  RUN_TEST(outages);
  RUN_TEST(commandStages);
  RUN_TEST(s3Profile);
  RUN_TEST(absentPeripherals);
  RUN_TEST(commands);
  RUN_TEST(boundaries);
  RUN_TEST(gpsAndTravel);
  RUN_TEST(storage);
  RUN_TEST(historyAndScenarios);
  RUN_TEST(sensorsAndPower);
  RUN_TEST(ota);
  RUN_TEST(network);
  RUN_TEST(endurance);
#ifdef USE_UNITY
  return UNITY_END();
#else
  return 0;
#endif
}
