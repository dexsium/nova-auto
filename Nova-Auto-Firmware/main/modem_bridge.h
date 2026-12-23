#pragma once
#include "esp_modem_c_api_types.h"
#include "esp_modem_dce_config.h"
#ifdef __cplusplus
extern "C" {
#endif
esp_err_t nova_at(esp_modem_dce_t *, const char *, char *, int);
esp_err_t nova_sync(esp_modem_dce_t *);
esp_err_t nova_set_echo(esp_modem_dce_t *, bool);
esp_err_t nova_read_pin(esp_modem_dce_t *, bool *);
esp_err_t nova_get_signal_quality(esp_modem_dce_t *, int *, int *);
esp_err_t nova_get_operator_name(esp_modem_dce_t *, char *, int *);
#ifdef __cplusplus
}
#endif
