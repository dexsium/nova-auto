#include "cJSON.h"
#include "esp_crt_bundle.h"
#include "esp_http_client.h"
#include "esp_https_ota.h"
#include "esp_ota_ops.h"
#include "esp_system.h"
#include "mbedtls/base64.h"
#include "mbedtls/pk.h"
#include "mbedtls/sha256.h"
#include "runtime.hpp"
namespace nova {
void confirmBoot(bool ok) {
  const auto *running = esp_ota_get_running_partition();
  esp_ota_img_states_t state;
  if (esp_ota_get_state_partition(running, &state) == ESP_OK &&
      state == ESP_OTA_IMG_PENDING_VERIFY) {
    if (ok)
      esp_ota_mark_app_valid_cancel_rollback();
    else
      esp_ota_mark_app_invalid_rollback_and_reboot();
  }
}

#ifdef NOVA_SIGNED_UPDATES
extern const uint8_t keyStart[] asm("_binary_update_public_pem_start");
extern const uint8_t keyEnd[] asm("_binary_update_public_pem_end");
#else
static const uint8_t noKey[] = {0};
static const uint8_t *keyStart = noKey, *keyEnd = noKey + 1;
#endif
static bool verify(const string &payload, const string &signature) {
  mbedtls_pk_context pk;
  mbedtls_pk_init(&pk);
  uint8_t digest[32], sig[512];
  size_t n = 0;
  bool ok =
      mbedtls_pk_parse_public_key(&pk, keyStart, keyEnd - keyStart) == 0 &&
      mbedtls_pk_can_do(&pk, MBEDTLS_PK_RSA) &&
      mbedtls_pk_get_bitlen(&pk) >= 3072 &&
      mbedtls_base64_decode(sig, sizeof sig, &n,
                            (const uint8_t *)signature.data(),
                            signature.size()) == 0 &&
      mbedtls_sha256((const uint8_t *)payload.data(), payload.size(), digest,
                     0) == 0 &&
      mbedtls_pk_verify(&pk, MBEDTLS_MD_SHA256, digest, 32, sig, n) == 0;
  mbedtls_pk_free(&pk);
  return ok;
}
[[maybe_unused]] static bool install() {
  char host[104];
  if (!ipReady || !loadString("host", host, sizeof host))
    return false;
  string base = "https://" + string(host) + "/v1/firmware/" + board + "/",
         path = base + "manifest.json";
  const auto *slot = esp_ota_get_next_update_partition(nullptr);
  if (!slot)
    return false;
  esp_http_client_config_t http{};
  http.url = path.c_str();
  http.timeout_ms = 10000;
  http.crt_bundle_attach = esp_crt_bundle_attach;
  http.disable_auto_redirect = true;
  auto client = esp_http_client_init(&http);
  if (!client)
    return false;
  char raw[1500]{};
  int n = 0;
  if (esp_http_client_open(client, 0) == ESP_OK &&
      esp_http_client_fetch_headers(client) > 0 &&
      esp_http_client_get_status_code(client) == 200)
    n = esp_http_client_read_response(client, raw, sizeof(raw) - 1);
  esp_http_client_cleanup(client);
  if (n <= 0)
    return false;
  auto j = cJSON_Parse(raw);
  if (!j)
    return false;
  auto str = [j](const char *k) -> string {
    auto s = cJSON_GetObjectItemCaseSensitive(j, k);
    return cJSON_IsString(s) ? s->valuestring : "";
  };
  string ver = str("version"), hw = str("board"), hash = str("sha256"),
         sig = str("signature");
  auto sz = cJSON_GetObjectItemCaseSensitive(j, "size");
  int len = cJSON_IsNumber(sz) ? sz->valueint : 0;
  cJSON_Delete(j);
  if (len <= 0 || hash.size() != 64 || ver.size() > 16 ||
      ver.find_first_not_of("0123456789.") != string::npos)
    return false;
  bool signedOk = verify(
      hw + "\n" + ver + "\n" + std::to_string(len) + "\n" + hash + "\n", sig);
  {
    Guard g(sys.guard);
    if (!sys.update.allowed(sys.v, hw, ver, len, slot->size, signedOk))
      return false;
  }
  path = base + ver + ".bin";
  http.url = path.c_str();
  esp_https_ota_config_t cfg{};
  cfg.http_config = &http;
  esp_https_ota_handle_t h = nullptr;
  if (esp_https_ota_begin(&cfg, &h) != ESP_OK)
    return false;
  esp_app_desc_t desc{};
  bool valid = esp_https_ota_get_img_desc(h, &desc) == ESP_OK &&
               ver == desc.version && !strcmp(desc.project_name, "nova-auto");
  esp_err_t err = ESP_FAIL;
  while (valid) {
    err = esp_https_ota_perform(h);
    Guard g(sys.guard);
    int progress = esp_https_ota_get_image_len_read(h);
    sys.update.percent = std::max(0, progress) * 100 / len;
    valid = progress <= len && sys.update.safe(sys.v) && !sys.critical;
    if (err != ESP_ERR_HTTPS_OTA_IN_PROGRESS)
      break;
  }
  valid = valid && err == ESP_OK &&
          esp_https_ota_is_complete_data_received(h) &&
          esp_https_ota_get_image_len_read(h) == len;
  mbedtls_sha256_context ctx;
  mbedtls_sha256_init(&ctx);
  uint8_t block[1024], digest[32];
  valid = valid && mbedtls_sha256_starts(&ctx, 0) == 0;
  for (int i = 0; valid && i < len; i += 1024) {
    int size = std::min(len - i, 1024);
    valid = esp_partition_read(slot, i, block, size) == ESP_OK &&
            mbedtls_sha256_update(&ctx, block, size) == 0;
  }
  valid = valid && mbedtls_sha256_finish(&ctx, digest) == 0;
  mbedtls_sha256_free(&ctx);
  if (valid) {
    char hex[65];
    for (int i = 0; i < 32; i++)
      snprintf(hex + i * 2, 3, "%02x", digest[i]);
    valid = hash == hex;
  }
  {
    Guard g(sys.guard);
    valid = valid && sys.update.safe(sys.v) && !sys.critical;
  }
  if (!valid) {
    esp_https_ota_abort(h);
    return false;
  }
  return esp_https_ota_finish(h) == ESP_OK;
}
void checkUpdate() {
  Guard g(sys.guard);
#ifdef NOVA_SIGNED_UPDATES
  if (sys.updating || !sys.update.safe(sys.v) || sys.critical) {
    sys.log("OTA", "unsafe", "WARN");
    return;
  }
  sys.updating = true;
  auto worker = [](void *) {
    if (install()) {
      event("OTA", "staged");
      esp_restart();
    }
    {
      Guard l(sys.guard);
      sys.updating = false;
      sys.log("OTA", "aborted", "ERROR");
    }
    vTaskDelete(nullptr);
  };
  if (xTaskCreate(worker, "updates", 12288, nullptr, 4, nullptr) != pdPASS)
    sys.updating = false;
#else
  sys.log("OTA", "no_pinned_public_key", "WARN");
  puts("OTA disabled: missing release verification key");
#endif
}
} // namespace nova
