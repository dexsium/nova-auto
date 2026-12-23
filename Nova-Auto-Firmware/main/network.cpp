#include "cJSON.h"
#include "driver/gpio.h"
#include "driver/uart.h"
#include "esp_crt_bundle.h"
#include "esp_event.h"
#include "esp_http_client.h"
#include "esp_netif.h"
#include "esp_netif_ppp.h"
#include "esp_sntp.h"
#include "esp_tls_errors.h"
#include "modem_bridge.h"
#include "mqtt_client.h"
#include "recovery.hpp"
#include "runtime.hpp"
#include <ctime>
namespace nova {

namespace {
esp_mqtt_client_handle_t mqtt = nullptr;
std::atomic<bool> online{false};
char hostName[104]{}, token[192]{};
string prefix;
std::atomic<int> pending{-1}, acked{-1};
int queueKind = 0;
uint32_t queueId = 0;
Sec pointTime = 0;
Outage modemErrors, simErrors, regErrors, pppErrors, mqttErrors, serverErrors,
    timeErrors, signalErrors;
void report(Outage &state, const char *service, const char *fault) {
  Guard l(sys.guard);
  state.report(sys, service, fault, seconds());
}
int publish(const string &topic, const string &data, bool retain = false) {
  if (!online || !mqtt || esp_mqtt_client_get_outbox_size(mqtt) > 8192)
    return -1;
  return esp_mqtt_client_enqueue(mqtt, (prefix + topic).c_str(), data.c_str(),
                                 int(data.size()), 1, retain, true);
}
string property(cJSON *j, const char *k) {
  auto a = cJSON_GetObjectItemCaseSensitive(j, k);
  return cJSON_IsString(a) ? a->valuestring : "";
}
Sec utcField(cJSON *j, const char *k) {
  auto s = property(j, k);
  if (s.size() != 20)
    return 0;
  int y, m, d, h, mi, sec;
  if (sscanf(s.c_str(), "%4d-%2d-%2dT%2d:%2d:%2dZ", &y, &m, &d, &h, &mi,
             &sec) != 6 ||
      y < 2024 || y > 2099)
    return 0;
  tm t{};
  t.tm_year = y - 1900;
  t.tm_mon = m - 1;
  t.tm_mday = d;
  t.tm_hour = h;
  t.tm_min = mi;
  t.tm_sec = sec;
  Sec value = mktime(&t);
  return iso(value) == s ? value : 0;
}
void message(esp_mqtt_event_handle_t e) {
  if (e->retain || e->data_len <= 0 || e->data_len > 768 ||
      e->total_data_len != e->data_len || e->current_data_offset || !e->topic)
    return;
  string topic(e->topic, e->topic_len), data(e->data, e->data_len);
  if (topic != prefix + "commands" && topic != prefix + "config")
    return;
  if (data.find('\0') != string::npos || data.find("\\u0000") != string::npos)
    return;
  auto j =
      cJSON_ParseWithLengthOpts(data.c_str(), data.size() + 1, nullptr, true);
  if (!j)
    return;
  auto schema = cJSON_GetObjectItemCaseSensitive(j, "schemaVersion");
  auto params = cJSON_GetObjectItemCaseSensitive(j, "params");
  Command c{property(j, "requestId"), property(j, "deviceId"),
            property(j, "operation"), utcField(j, "createdAt"),
            utcField(j, "expiresAt")};
  c.authorized = online && cJSON_IsNumber(schema) && schema->valuedouble == 1 &&
                 cJSON_IsObject(params) &&
                 property(j, "authorization") == "broker-acl";
  CommandTrace trace;
  {
    Guard l(sys.guard);
    if (topic == prefix + "commands")
      sys.invoke(c, &trace);
    else
      trace.add(REJECTED);
  }
  // Release the vehicle lock before touching the MQTT outbox.
  if (!c.id.empty() && c.id.size() <= 64) {
    for (size_t i = 0; i < trace.count; ++i) {
      auto stage = trace.stages[i];
      if (publish("responses",
                  "{\"schemaVersion\":1,\"requestId\":" + quote(c.id) +
                      ",\"status\":" + quote(resultName[stage]) + "}") < 0) {
        event("MQTT", "response_queue_full", "WARN");
        break;
      }
    }
  }
  cJSON_Delete(j);
}
void mqttEvent(void *, esp_event_base_t, int32_t id, void *data) {
  auto e = static_cast<esp_mqtt_event_handle_t>(data);
  switch (id) {
  case MQTT_EVENT_CONNECTED:
    online = true;
    esp_mqtt_client_subscribe(mqtt, (prefix + "commands").c_str(), 1);
    esp_mqtt_client_subscribe(mqtt, (prefix + "config").c_str(), 1);
    report(mqttErrors, "MQTT", nullptr);
    event("MQTT", "connected");
    break;
  case MQTT_EVENT_DISCONNECTED:
    online = false;
    {
      Guard l(sys.guard);
      if (!mqttErrors.reason)
        mqttErrors.report(sys, "MQTT", "offline", seconds());
    }
    break;
  case MQTT_EVENT_ERROR: {
    const auto err = e->error_handle;
    const bool transport =
        err && err->error_type == MQTT_ERROR_TYPE_TCP_TRANSPORT;
    report(mqttErrors, "MQTT",
           endpointIssue(
               transport && err->esp_tls_last_esp_err ==
                                ESP_ERR_ESP_TLS_CANNOT_RESOLVE_HOSTNAME,
               transport && (err->esp_tls_stack_err != 0 ||
                             err->esp_tls_cert_verify_flags != 0),
               err && err->error_type == MQTT_ERROR_TYPE_CONNECTION_REFUSED));
  } break;
  case MQTT_EVENT_PUBLISHED:
    if (e->msg_id == pending)
      acked = e->msg_id;
    break;
  case MQTT_EVENT_DATA:
    message(e);
    break;
  default:
    break;
  }
}
void spool() {
  // Do not call MQTT with the vehicle lock held. Callbacks take this lock.
  static Sec sent = 0;
  string topic, body;
  {
    Guard g(sys.guard);
    auto &h = sys.history;
    if (pending >= 0 && acked == pending) {
      if (queueKind == 1)
        h.lastSentEvent = queueId;
      if (queueKind == 2 && h.points.used && h.points.at(0).trip == queueId &&
          h.points.at(0).point.when == pointTime)
        h.points.pop();
      if (queueKind == 3 && h.trips.used && h.trips.at(0).id == queueId)
        h.trips.pop();
      pending = -1;
      acked = -1;
      sys.dirty = true;
    }
    if (pending >= 0 && seconds() - sent < 120)
      return;
    pending = -1;
    acked = -1;
    if (const auto *row = h.unsentEvent()) {
      const auto &e = *row;
      queueKind = 1;
      queueId = e.id;
      topic = "events";
      body = e.json();
    } else if (h.points.used) {
      auto &p = h.points.at(0);
      queueKind = 2;
      queueId = p.trip;
      pointTime = p.point.when;
      topic = "location";
      body = p.json();
    } else if (h.trips.used) {
      auto &t = h.trips.at(0);
      queueKind = 3;
      queueId = t.id;
      topic = "trips";
      body = t.json();
    }
  }
  if (!topic.empty()) {
    sent = seconds();
    pending = publish(topic, body);
  }
}
bool registration() {
  string url =
      "https://" + string(hostName) + "/v1/devices/" + identity + "/register";
  esp_http_client_config_t config{};
  config.url = url.c_str();
  config.timeout_ms = 7000;
  config.crt_bundle_attach = esp_crt_bundle_attach;
  config.disable_auto_redirect = true;
  auto c = esp_http_client_init(&config);
  if (!c) {
    report(serverErrors, "HTTPS", "client_init_failed");
    return false;
  }
  string auth = "Bearer " + string(token);
  esp_http_client_set_method(c, HTTP_METHOD_POST);
  esp_http_client_set_header(c, "Authorization", auth.c_str());
  esp_http_client_set_header(c, "Content-Type", "application/json");
  string body = "{\"schemaVersion\":1,\"firmwareVersion\":" + quote(version) +
                ",\"hardwareVersion\":" + quote(board) + "}";
  esp_http_client_set_post_field(c, body.c_str(), body.size());
  auto result = esp_http_client_perform(c);
  int status = esp_http_client_get_status_code(c);
  bool ok = result == ESP_OK && status / 100 == 2;
  int tls = 0, flags = 0;
  auto err = ok ? ESP_OK
                : esp_http_client_get_and_clear_last_tls_error(c, &tls, &flags);
  report(serverErrors, "HTTPS",
         ok ? nullptr
            : endpointIssue(result == ESP_ERR_ESP_TLS_CANNOT_RESOLVE_HOSTNAME ||
                                err == ESP_ERR_ESP_TLS_CANNOT_RESOLVE_HOSTNAME,
                            tls || flags, false, status));
  esp_http_client_cleanup(c);
  return ok;
}
void cloud(void *) {
  prefix = "nova/v1/devices/" + string(identity) + "/";
  string uri = "mqtts://" + string(hostName) + ":8883", will = prefix + "state";
  Backoff retry;
  Sec next = 0;
  bool registered = false;
  while (true) {
    waitMs(500);
    {
      Guard g(sys.guard);
      sys.connected = online && ipReady;
    }
    if (!ipReady || !online)
      next = 0;
    if (ipReady) {
      static Sec waitSince = 0;
      if (time(nullptr) < 1700000000) {
        if (!waitSince)
          waitSince = seconds();
        if (seconds() - waitSince >= 60)
          report(timeErrors, "NTP", "clock_unsynced");
      } else if (waitSince) {
        report(timeErrors, "NTP", nullptr);
        waitSince = 0;
      }
    }
    if (!ipReady || time(nullptr) < 1700000000 || seconds() < retry.until)
      continue;
    if (!registered) {
      if (!registration()) {

        retry.fail(seconds(), esp_random());
        continue;
      }
      registered = true;
      retry.reset();
    }
    if (!mqtt) {
      esp_mqtt_client_config_t c{};
      c.broker.address.uri = uri.c_str();
      c.broker.verification.crt_bundle_attach = esp_crt_bundle_attach;
      c.credentials.client_id = identity;
      c.credentials.username = identity;
      c.credentials.authentication.password = token;
      c.session.keepalive = 60;
      c.session.last_will.topic = will.c_str();
      c.session.last_will.msg = "{\"schemaVersion\":1,\"online\":false}";
      c.session.last_will.qos = 1;
      c.session.last_will.retain = 1;
      c.task.stack_size = 8192;
      c.network.reconnect_timeout_ms = 15000;
      c.outbox.limit = 16384;
      mqtt = esp_mqtt_client_init(&c);
      if (!mqtt ||
          esp_mqtt_client_register_event(mqtt, MQTT_EVENT_ANY, mqttEvent,
                                         nullptr) != ESP_OK ||
          esp_mqtt_client_start(mqtt) != ESP_OK) {
        if (mqtt)
          esp_mqtt_client_destroy(mqtt);
        mqtt = nullptr;
        report(mqttErrors, "MQTT", "client_init_failed");
        retry.fail(seconds(), esp_random());
        continue;
      }
    }
    if (!online) {
      next = 0;
      continue;
    }
    if (seconds() >= next) {
      if (next == 0)
        publish("state", "{\"schemaVersion\":1,\"online\":true}", true);
      string payload, pos;
      {
        Guard g(sys.guard);
        next = seconds() + sys.power.publish;
        payload = sys.v.telemetry();
        if (sys.v.equals(gpsFix, true) && sys.v.has(latitude) &&
            sys.v.has(longitude))
          pos = "{\"timestamp\":" + sys.v[timestamp].value() +
                ",\"lat\":" + sys.v[latitude].value() +
                ",\"lon\":" + sys.v[longitude].value() + "}";
      }
      publish("telemetry", payload);
      if (!pos.empty())
        publish("location", pos);
      publish("health", health());
    }
    spool();
  }
}
void ipEvent(void *, esp_event_base_t, int32_t id, void *data) {
  Guard l(sys.guard);
  if (id == IP_EVENT_PPP_GOT_IP) {
    auto e = static_cast<ip_event_got_ip_t *>(data);
    char ip[20];
    snprintf(ip, sizeof ip, IPSTR, IP2STR(&e->ip_info.ip));
    sys.v.set(networkIp, ip, Modem);
    ipReady = true;
    if (pppErrors.reason)
      pppErrors.report(sys, "PPP", nullptr, seconds());
    else
      sys.log("NETWORK", "ppp_up");
  }
  if (id == IP_EVENT_PPP_LOST_IP) {
    ipReady = false;
    sys.v.clear(networkIp);
    pppErrors.report(sys, "PPP", "ppp_lost", seconds());
  }
}
void modem(void *) {
  esp_netif_config_t pppConfig = ESP_NETIF_DEFAULT_PPP();
  auto net = esp_netif_new(&pppConfig);
  char apn[64]{};
  loadString("apn", apn, sizeof apn);
  esp_modem_dte_config_t uart = ESP_MODEM_DTE_DEFAULT_CONFIG();
  uart.uart_config.port_num = UART_NUM_1;
  uart.uart_config.tx_io_num = io.tx;
  uart.uart_config.rx_io_num = io.rx;
  uart.uart_config.rts_io_num = -1;
  uart.uart_config.cts_io_num = -1;
  esp_modem_dce_config_t dc = ESP_MODEM_DCE_DEFAULT_CONFIG(apn);
  auto dce =
      net ? esp_modem_new_dev(ESP_MODEM_DCE_SIM7600, &uart, &dc, net) : nullptr;
  if (!dce) {
    event("MODEM", "init_failed", "WARN");
    vTaskDelete(nullptr);
    return;
  }
  Backoff retry;
  Sec deadline = 0, nextGps = 0, nextStatus = 0, lastReset = -1800;
  bool dialing = false, gnssOn = false, registered = false, detailed = true;
  static char buf[1024];
  auto at = [&](const char *cmd) {
    buf[0] = 0;
    return nova_at(dce, cmd, buf, 3000) == ESP_OK;
  };
  while (true) {
    waitMs(200);
    Sec now = seconds();
    modemBeat = now;
    if (now < retry.until)
      continue;
    if (dialing && !ipReady && now >= deadline) {
      esp_modem_set_mode(dce, ESP_MODEM_MODE_COMMAND);
      dialing = false;
      registered = false;
      retry.fail(now, esp_random());
      report(pppErrors, "PPP", "ppp_timeout");
      continue;
    }
    if (ipReady) {
      deadline = now + 5;
      retry.reset();
    }
    if (dialing && !io.cmux)
      continue;
    if (now >= nextStatus) {
      nextStatus = now + 45;
      if (!dialing && nova_sync(dce) != ESP_OK) {
        registered = false;
        retry.fail(now, esp_random());
        nextStatus = retry.until;
        if (retry.tries >= 4 && now - lastReset >= 1800) {
          lastReset = now;
          esp_modem_set_mode(dce, ESP_MODEM_MODE_COMMAND);
#if CONFIG_NOVA_RESET >= 0
          event("MODEM", "reset_attempt", "WARN");
          auto pin = gpio_num_t(CONFIG_NOVA_RESET);
          gpio_set_level(pin, 1);
          gpio_set_direction(pin, GPIO_MODE_OUTPUT_OD);
          gpio_set_level(pin, 0);
          waitMs(200);
          gpio_set_level(pin, 1);
#endif
        }
        report(modemErrors, "MODEM", "no_response");
        continue;
      }
      report(modemErrors, "MODEM", nullptr);
      if (!dialing) {
        at("ATE0");
        at("AT+CMEE=2");
      }
      const bool responded = at("AT+CPIN?");
      const auto *issue = simIssue(buf);
      if (!responded && !issue)
        issue = "sim_unavailable";
      report(simErrors, "SIM", issue);
      if (issue) {
        registered = false;
        retry.fail(now, esp_random());
        nextStatus = retry.until;
        continue;
      }
      int reg = -1, n = -1;
      if (at("AT+CEREG?")) {
        auto s = strstr(buf, "+CEREG:");
        if (s)
          sscanf(s, "+CEREG: %d,%d", &n, &reg);
      }
      registered = networkIssue(reg) == nullptr;
      report(regErrors, "NETWORK", networkIssue(reg));
      if (registered && !*apn)
        report(pppErrors, "PPP", "apn_missing");
      int rssi = 99, ber = 0, act = -1;
      char op[512]{};
      const auto quality = nova_get_signal_quality(dce, &rssi, &ber);
      report(signalErrors, "RADIO",
             quality != ESP_OK || rssi < 0 || rssi > 31 ? "signal_unknown"
             : rssi < 5                                 ? "signal_weak"
                                                        : nullptr);
      nova_get_operator_name(dce, op, &act);
      {
        Guard g(sys.guard);
        auto &v = sys.v;
        v.set(connectionType, "PPPoS", Modem);
        v.set(mobileOperator, op, Modem, 90);
        if (act == 7)
          v.set(networkType, "LTE", Modem, 90);
        if (rssi >= 0 && rssi <= 31)
          v.put(signalStrength, -113 + 2 * rssi, Modem, 90);
      }
      if (!registered) {
        retry.fail(now, esp_random());
        nextStatus = retry.until;
      }
    }
    bool eco;
    unsigned period;
    {
      Guard g(sys.guard);
      period = sys.power.gnss;
      eco = sys.mode == DEEP_SLEEP;
    }
    if (!gnssOn && !eco && now >= nextGps)
      gnssOn = at("AT+CGPS=1");
    if (gnssOn && eco) {
      at("AT+CGPS=0");
      gnssOn = false;
    }
    if (now >= nextGps && !eco) {
      nextGps = now + period;
      Fix fix{};
      bool good = false;
      if (detailed) {
        detailed = at("AT+CGNSSINFO");
        good = detailed && parseFix(buf, fix);
      }
      if (!detailed)
        good = at("AT+CGPSINFO") && parseFix(buf, fix);
      Guard g(sys.guard);
      if (!good || !sys.gps.apply(sys.v, sys.history, fix)) {
        sys.v.flag(gpsFix, false, Gnss, 75);
        if (sys.v[speed].source == Gnss)
          sys.v.clear(speed);
      } else
        sys.dirty = true;
    }
    if (!dialing && registered && *apn) {
      const auto mode = io.cmux ? ESP_MODEM_MODE_CMUX : ESP_MODEM_MODE_DATA;
      if (esp_modem_set_mode(dce, mode) == ESP_OK) {
        dialing = true;
        deadline = now + 60;
      } else {
        report(pppErrors, "PPP", "dial_failed");
        registered = false;
        retry.fail(now, esp_random());
        nextStatus = retry.until;
      }
    }
  }
}
} // namespace
void startNetwork() {
  if (!pinsSafe(io) || io.rx < 0 || io.tx < 0)
    return;
  if (esp_netif_init() != ESP_OK || esp_event_loop_create_default() != ESP_OK) {
    event("NETWORK", "init_failed", "ERROR");
    return;
  }
  esp_event_handler_register(IP_EVENT, ESP_EVENT_ANY_ID, ipEvent, nullptr);
  esp_sntp_setoperatingmode(SNTP_OPMODE_POLL);
  esp_sntp_setservername(0, "pool.ntp.org");
  esp_sntp_init();
  if (xTaskCreate(modem, "sim7600", 8192, nullptr, 5, nullptr) != pdPASS)
    event("MODEM", "no_memory", "ERROR");
  if (loadCloud(hostName, token)) {
    if (xTaskCreate(cloud, "cloud", 9216, nullptr, 4, nullptr) != pdPASS)
      event("NETWORK", "no_memory", "ERROR");
  }
}
} // namespace nova
