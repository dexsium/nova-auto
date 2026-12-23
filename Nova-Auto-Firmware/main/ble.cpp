#include "host/ble_hs.h"
#include "host/util/util.h"
#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"
#include "runtime.hpp"
#include "services/gap/ble_svc_gap.h"
#include "services/gatt/ble_svc_gatt.h"
extern "C" void ble_store_config_init(void);
namespace nova {
namespace {
uint8_t ownType;
ble_addr_t owner{};
bool bound = false, ready = false;
uint16_t active = BLE_HS_CONN_HANDLE_NONE;
char title[24];
#define NOVA_UUID(n)                                                           \
  BLE_UUID128_INIT(0x01, 0xad, 0xb3, 0x2f, 0x5e, 0x4e, 0xb7, 0xae, 0x8d, 0x4e, \
                   0xbe, 0xa1, n, 0xa1, 0x87, 0x8c)
const ble_uuid128_t service = NOVA_UUID(0);
const ble_uuid128_t chars[] = {NOVA_UUID(1), NOVA_UUID(2), NOVA_UUID(3),
                               NOVA_UUID(4), NOVA_UUID(5), NOVA_UUID(6)};
ble_gatt_chr_def def[7]{};
ble_gatt_svc_def services[2]{};
bool known(const ble_gap_conn_desc &d) {
  return bound && ble_addr_cmp(&d.peer_id_addr, &owner) == 0;
}
int access(uint16_t conn, uint16_t, ble_gatt_access_ctxt *ctxt, void *arg) {
  ble_gap_conn_desc d{};
  if (conn != active || !ready || ble_gap_conn_find(conn, &d) || !known(d) ||
      !d.sec_state.encrypted || !d.sec_state.authenticated ||
      !d.sec_state.bonded)
    return BLE_ATT_ERR_INSUFFICIENT_AUTHEN;
  auto index = uintptr_t(arg);
  if (ctxt->op == BLE_GATT_ACCESS_OP_WRITE_CHR) {
    if (index != 2 && index != 5)
      return BLE_ATT_ERR_WRITE_NOT_PERMITTED;
    uint16_t len = OS_MBUF_PKTLEN(ctxt->om);
    if (!len || len > 192)
      return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
    if (index == 5) {
      uint8_t bytes[192];
      if (ble_hs_mbuf_to_flat(ctxt->om, bytes, len, nullptr))
        return BLE_ATT_ERR_UNLIKELY;
      return otaPacket(bytes, len) ? 0 : BLE_ATT_ERR_UNLIKELY;
    }
    char in[193]{};
    if (ble_hs_mbuf_to_flat(ctxt->om, in, len, nullptr) || memchr(in, 0, len))
      return BLE_ATT_ERR_UNLIKELY;
    return setConfig(in, false) ? 0 : BLE_ATT_ERR_UNLIKELY;
  }
  if (index >= 5)
    return BLE_ATT_ERR_READ_NOT_PERMITTED;
  // Cache one complete value per attribute for ATT Read Blob continuation.
  static string cache[5];
  auto &out = cache[index];
  if (ctxt->offset == 0) {
    if (index == 4)
      out = health();
    else {
      Guard guard(sys.guard);
      if (index == 0)
        out = sys.v.compact();
      if (index == 1)
        out = "{\"id\":" + quote(identity) + ",\"firmware\":" + quote(version) +
              ",\"board\":" + quote(board) +
              ",\"capabilities\":" + sys.v[capabilities].value() + "}";
      if (index == 2)
        out = "{\"economy\":" + std::to_string(sys.cfg.economy) +
              ",\"tank\":" + std::to_string(sys.cfg.tank) +
              ",\"shock\":" + std::to_string(sys.cfg.shock) +
              ",\"threshold\":" + std::to_string(sys.cfg.threshold) +
              ",\"runningMin\":" + std::to_string(sys.cfg.runningMin) +
              ",\"offset\":" + std::to_string(sys.cfg.offset) + "}";
      if (index == 3) {
        auto &r = sys.history.events;
        out = "[";
        for (unsigned i = r.used; i > 0; i--) {
          string row = r.at(i - 1).json();
          if (out.size() + row.size() > 508)
            break;
          if (i != r.used)
            out += ",";
          out += row;
        }
        out += "]";
      }
    }
  }
  if (ctxt->offset > out.size())
    return BLE_ATT_ERR_INVALID_OFFSET;
  // ble_gatts_val_access applies the offset to this complete cached value.
  return os_mbuf_append(ctxt->om, out.data(), out.size())
             ? BLE_ATT_ERR_INSUFFICIENT_RES
             : 0;
}
int gap(ble_gap_event *e, void *);
void advertise() {
  ble_hs_adv_fields f{};
  f.flags = BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP;
  f.uuids128 = const_cast<ble_uuid128_t *>(&service);
  f.num_uuids128 = 1;
  f.uuids128_is_complete = 1;
  ble_hs_adv_fields r{};
  r.name = reinterpret_cast<uint8_t *>(title);
  r.name_len = strlen(title);
  r.name_is_complete = 1;
  ble_gap_adv_params p{};
  p.conn_mode = BLE_GAP_CONN_MODE_UND;
  p.disc_mode = BLE_GAP_DISC_MODE_GEN;
  if (ble_gap_adv_set_fields(&f) || ble_gap_adv_rsp_set_fields(&r) ||
      ble_gap_adv_start(ownType, nullptr, BLE_HS_FOREVER, &p, gap, nullptr))
    event("BLE", "advertise_fail", "WARN");
}
void drop(uint16_t handle) {
  ble_gap_terminate(handle, BLE_ERR_REM_USER_CONN_TERM);
}
int gap(ble_gap_event *e, void *) {
  ble_gap_conn_desc d{};
  switch (e->type) {
  case BLE_GAP_EVENT_CONNECT:
    if (e->connect.status) {
      advertise();
      break;
    }
    active = e->connect.conn_handle;
    ready = false;
    if (ble_gap_conn_find(active, &d) ||
        (bound ? !known(d) : seconds() >= pairUntil) ||
        ble_gap_security_initiate(active))
      drop(active);
    break;
  case BLE_GAP_EVENT_PASSKEY_ACTION: {
    if (bound || seconds() >= pairUntil ||
        e->passkey.params.action != BLE_SM_IOACT_DISP) {
      drop(active);
      break;
    }
    ble_sm_io io{};
    io.action = BLE_SM_IOACT_DISP;
    io.passkey = esp_random() % 1000000;
    printf("Nova Auto BLE passkey: %06u\n", unsigned(io.passkey));
    if (ble_sm_inject_io(active, &io))
      drop(active);
    break;
  }
  case BLE_GAP_EVENT_ENC_CHANGE:
    if (e->enc_change.status || ble_gap_conn_find(active, &d) ||
        !d.sec_state.authenticated || !d.sec_state.encrypted ||
        !d.sec_state.bonded) {
      drop(active);
      break;
    }
    if (!bound) {
      if (seconds() >= pairUntil ||
          nvs_set_blob(configStore, "owner", &d.peer_id_addr, sizeof owner) !=
              ESP_OK ||
          nvs_commit(configStore) != ESP_OK) {
        drop(active);
        break;
      }
      owner = d.peer_id_addr;
      bound = true;
      pairUntil = 0;
    }
    if (!known(d)) {
      drop(active);
      break;
    }
    ready = true;
    linked = true;
    event("BLE", "owner_connected");
    break;
  case BLE_GAP_EVENT_DISCONNECT:
    expireTransfer(true);
    ready = false;
    active = BLE_HS_CONN_HANDLE_NONE;
    linked = false;
    advertise();
    break;
  case BLE_GAP_EVENT_REPEAT_PAIRING:
    return BLE_GAP_REPEAT_PAIRING_IGNORE;
  case BLE_GAP_EVENT_ADV_COMPLETE:
    advertise();
    break;
  default:
    break;
  }
  return 0;
}
void sync() {
  if (ble_hs_util_ensure_addr(0) == 0 && ble_hs_id_infer_auto(0, &ownType) == 0)
    advertise();
}
void host(void *) {
  nimble_port_run();
  nimble_port_freertos_deinit();
}
} // namespace
bool okToResetOwner() {
  if (!bound || linked || active != BLE_HS_CONN_HANDLE_NONE || !configStore)
    return false;
  pairUntil = 0;
  if (ble_gap_unpair(&owner) != 0)
    return false;
  for (const char *k : {"cloud2", "token", "host", "apn", "owner"}) {
    const auto rc = nvs_erase_key(configStore, k);
    if (rc != ESP_OK && rc != ESP_ERR_NVS_NOT_FOUND)
      return false;
  }
  return nvs_commit(configStore) == ESP_OK;
}
void startBle() {
  if (nimble_port_init() != ESP_OK) {
    event("BLE", "init_failed", "ERROR");
    return;
  }
  size_t size = sizeof owner;
  bound = nvs_get_blob(configStore, "owner", &owner, &size) == ESP_OK &&
          size == sizeof owner;
  snprintf(title, sizeof title, "Nova Auto %.6s", identity + 5);
  ble_hs_cfg.sync_cb = sync;
  ble_hs_cfg.sm_io_cap = BLE_HS_IO_DISPLAY_ONLY;
  ble_hs_cfg.sm_bonding = 1;
  ble_hs_cfg.sm_mitm = 1;
  ble_hs_cfg.sm_sc = 1;
  ble_hs_cfg.sm_our_key_dist =
      BLE_SM_PAIR_KEY_DIST_ENC | BLE_SM_PAIR_KEY_DIST_ID;
  ble_hs_cfg.sm_their_key_dist =
      BLE_SM_PAIR_KEY_DIST_ENC | BLE_SM_PAIR_KEY_DIST_ID;
  ble_store_config_init();
  ble_svc_gap_init();
  ble_svc_gatt_init();
  ble_svc_gap_device_name_set(title);
  for (uintptr_t i = 0; i < 6; i++) {
    def[i].uuid = &chars[i].u;
    def[i].access_cb = access;
    def[i].arg = reinterpret_cast<void *>(i);
    def[i].flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_READ_ENC |
                   BLE_GATT_CHR_F_READ_AUTHEN;
    if (i == 5)
      def[i].flags = BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_WRITE_ENC |
                     BLE_GATT_CHR_F_WRITE_AUTHEN;
    if (i == 2)
      def[i].flags |= BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_WRITE_ENC |
                      BLE_GATT_CHR_F_WRITE_AUTHEN;
  }
  services[0].type = BLE_GATT_SVC_TYPE_PRIMARY;
  services[0].uuid = &service.u;
  services[0].characteristics = def;
  if (ble_gatts_count_cfg(services) || ble_gatts_add_svcs(services)) {
    event("BLE", "gatt_failed", "ERROR");
    return;
  }
  nimble_port_freertos_init(host);
}
} // namespace nova
