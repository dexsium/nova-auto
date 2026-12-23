#include "engine.hpp"
#include <chrono>
#include <ctime>
#include <iostream>
#include <sstream>
using namespace nova;
int main(int argc, char **argv) {
  SystemManager m;
  MockCloudTransport cloud;
  using namespace std::chrono;
  auto start = steady_clock::now();
  m.boot("", "HOST", "sim-host", true);
  m.tick(0, time(nullptr));
  if (argc > 1)
    m.scenario(atoi(argv[1]));
  Sec last = -1;
  auto update = [&]() {
    Sec now = duration_cast<seconds>(steady_clock::now() - start).count();
    if (m.v.num(speed) > 1 && last >= 0 && now > last) {
      double d = std::min<Sec>(10, now - last) * m.v.num(speed) / 400000.;
      m.v.put(latitude, m.v.num(latitude) + d, Demo);
      m.v.put(longitude, m.v.num(longitude), Demo);
    }
    last = now;
    m.tick(now, time(nullptr));
    cloud.connected = m.connected;
    cloud.send(m.v);
  };
  string line;
  while (std::getline(std::cin, line)) {
    std::istringstream input(line);
    string op;
    input >> op;
    update();
    if (op == "exit")
      break;
    if (op == "scenario") {
      int id = 0;
      input >> id;
      if (id < 1 || id > 20) {
        std::cout << "{\"error\":\"scenario\"}" << std::endl;
        continue;
      }
      m.scenario(id);
      update();
    }
    if (op == "command") {
      Command c;
      input >> c.id >> c.target >> c.op >> c.created >> c.expires >> c.minutes;
      c.authorized = !input.fail() && m.connected;
      auto r = m.invoke(c);
      std::cout << "{\"schemaVersion\":1,\"requestId\":" << quote(c.id)
                << ",\"status\":" << quote(resultName[r]) << "}" << std::endl;
    } else if (op == "ble")
      std::cout << m.v.compact() << std::endl;
    else if (op == "telemetry")
      std::cout << m.v.telemetry() << std::endl;
    else if (op == "event") {
      auto &r = m.history.events;
      std::cout << (r.used ? r.at(r.used - 1).json() : "{}") << std::endl;
    } else
      std::cout << m.v.json(op == "details") << std::endl;
  }
}
