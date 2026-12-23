// esp_modem 1.4.0 generates a different signature for C++ consumers.
// Keep the generated C declarations and the C ABI in a C translation unit.
#include "modem_bridge.h"
#include "esp_modem_api.h"
esp_err_t nova_at(esp_modem_dce_t *d, const char *cmd, char *b, int ms) {
  return esp_modem_at(d, cmd, b, ms);
}
esp_err_t nova_sync(esp_modem_dce_t *d) { return esp_modem_sync(d); }
esp_err_t nova_set_echo(esp_modem_dce_t *d, bool enabled) {
  return esp_modem_set_echo(d, enabled);
}
esp_err_t nova_read_pin(esp_modem_dce_t *d, bool *p) {
  return esp_modem_read_pin(d, p);
}
esp_err_t nova_get_signal_quality(esp_modem_dce_t *d, int *r, int *b) {
  return esp_modem_get_signal_quality(d, r, b);
}
esp_err_t nova_get_operator_name(esp_modem_dce_t *d, char *name, int *act) {
  return esp_modem_get_operator_name(d, name, act);
}
