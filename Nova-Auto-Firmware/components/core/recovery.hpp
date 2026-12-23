#pragma once
#include "engine.hpp"
namespace nova {
inline const char *simIssue(const char *s) {
  if (strstr(s, "SIM PUK"))
    return "sim_puk";
  if (strstr(s, "SIM PIN"))
    return "sim_pin";
  if (strstr(s, "NOT INSERTED") || strstr(s, "not inserted") ||
      strstr(s, "+CME ERROR: 10\r"))
    return "sim_missing";
  if (strstr(s, "SIM BUSY") || strstr(s, "SIM busy"))
    return "sim_busy";
  if (strstr(s, "+CPIN: READY"))
    return nullptr;
  return "sim_unavailable";
}
inline const char *networkIssue(int status) {
  switch (status) {
  case 1:
  case 5:
    return nullptr;
  case 0:
    return "registration_idle";
  case 2:
    return "registration_search";
  case 3:
    return "registration_denied";
  case 4:
    return "registration_unknown";
  default:
    return "registration_no_reply";
  }
}
inline const char *endpointIssue(bool dns, bool tls, bool refused,
                                 int http = 0) {
  if (dns)
    return "dns_failed";
  if (tls)
    return "tls_failed";
  if (refused)
    return "broker_refused";
  if (http == 401 || http == 403)
    return "auth_rejected";
  if (http >= 400 && http < 500)
    return "registration_rejected";
  return "server_unavailable";
}
// Calls are serialized by the system guard. Reasons are static constants, never
// modem replies.
struct Outage {
  const char *reason = nullptr;
  Sec since = 0;
  unsigned attempts = 0;
  void report(SystemManager &manager, const char *service, const char *fault,
              Sec now) {
    if (fault) {
      if (!reason)
        since = now;
      ++attempts;
      if (!reason || strcmp(reason, fault))
        manager.log(service, fault, "WARN", "retry");
      reason = fault;
    } else if (reason) {
      const auto duration =
          std::min<Sec>(4294967, std::max<Sec>(0, now - since));
      manager.log(service, "service_recovered", "INFO", "ok", true,
                  unsigned(duration * 1000));
      *this = {};
    }
  }
};
inline bool memoryHealthy(size_t heap, size_t stack) {
  return heap >= 14000 && stack >= 768;
}
inline bool chunkAllowed(size_t offset, size_t pos, size_t size,
                         size_t length) {
  return size && pos == offset && offset < length && size <= length - offset;
}
inline bool transferExpired(bool disconnected, Sec idle, bool safe) {
  return disconnected || idle >= 30 || idle < 0 || !safe;
}
inline bool transferComplete(bool success, bool received, int bytes,
                             int expected) {
  return success && received && expected > 0 && bytes == expected;
}
inline const Record<Settings> *recoverSettings(const Record<Settings> &a,
                                               const Record<Settings> &b,
                                               Settings &settings) {
  auto first = newest(a, b);
  if (!first)
    return nullptr;
  auto second = first == &a ? &b : &a;
  for (const auto *p : {first, second}) {
    if (!p->valid())
      continue;
    auto value = p->body;
    if (value.migrate()) {
      settings = value;
      return p;
    }
  }
  return nullptr;
}
} // namespace nova
