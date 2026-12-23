#include <Arduino.h>
#include <BLEDevice.h>
#include <BLEServer.h>
#include <esp_gap_ble_api.h>
#include <esp_timer.h>
#include <atomic>

namespace {
constexpr char serviceUuid[] = "8c87a100-a1be-4e8d-aeb7-4e5e2fb3ad01";
constexpr char statusUuid[] = "8c87a101-a1be-4e8d-aeb7-4e5e2fb3ad01";
char deviceId[18];  // nova- + 12 hex digits + NUL
std::atomic<bool> restartAdvertising{false};

class Connections final : public BLEServerCallbacks {
  void onDisconnect(BLEServer*) override {
    restartAdvertising = true;
  }
} connections;

class Status final : public BLECharacteristicCallbacks {
  uint32_t sequence = 0;

  void onRead(BLECharacteristic* characteristic) override {
    // Arduino BLE calls this once, even when ATT fragments a long read.
    char json[128];
    const int size = snprintf(
        json, sizeof(json),
        R"({"v":1,"id":"%s","seq":%lu,"firmware":"probe-1","uptime":%lu})",
        deviceId, static_cast<unsigned long>(++sequence),
        static_cast<unsigned long>(esp_timer_get_time() / 1000000));
    if (size > 0 && static_cast<size_t>(size) < sizeof(json)) {
      characteristic->setValue(reinterpret_cast<uint8_t*>(json), size);
    } else {
      characteristic->setValue("");
    }
  }
} status;

void pairingEvent(esp_gap_ble_cb_event_t event, esp_ble_gap_cb_param_t* param) {
  auto& security = param->ble_security;
  switch (event) {
    case ESP_GAP_BLE_PASSKEY_NOTIF_EVT:
      // Bluedroid generates a new passkey for each pairing attempt.
      Serial.printf("Nova Auto BLE passkey: %06lu\n",
                    static_cast<unsigned long>(security.key_notif.passkey));
      break;
    case ESP_GAP_BLE_PASSKEY_REQ_EVT:
      esp_ble_passkey_reply(security.ble_req.bd_addr, false, 0);
      break;
    case ESP_GAP_BLE_NC_REQ_EVT:
      esp_ble_confirm_reply(security.ble_req.bd_addr, false);
      break;
    case ESP_GAP_BLE_AUTH_CMPL_EVT:
      Serial.println(security.auth_cmpl.success ? "BLE authenticated" : "BLE authentication failed");
      if (!security.auth_cmpl.success) {
        esp_ble_gap_disconnect(security.auth_cmpl.bd_addr);
      }
      break;
    default:
      break;
  }
}

void setSecurity(esp_ble_sm_param_t parameter, uint8_t value) {
  ESP_ERROR_CHECK(esp_ble_gap_set_security_param(parameter, &value, sizeof(value)));
}
}  // namespace

void setup() {
  Serial.begin(115200);
  snprintf(deviceId, sizeof(deviceId), "nova-%012llx", ESP.getEfuseMac());
  const std::string name = "Nova Auto " + std::string(deviceId + 5, 6);
  Serial.printf("%s (%s)\n", name.c_str(), deviceId);
  BLEDevice::init(name);
  BLEDevice::setCustomGapHandler(pairingEvent);
  BLEDevice::setEncryptionLevel(ESP_BLE_SEC_ENCRYPT_MITM);
  setSecurity(ESP_BLE_SM_AUTHEN_REQ_MODE, ESP_LE_AUTH_REQ_SC_MITM_BOND);
  setSecurity(ESP_BLE_SM_ONLY_ACCEPT_SPECIFIED_SEC_AUTH, ESP_BLE_ONLY_ACCEPT_SPECIFIED_AUTH_ENABLE);
  setSecurity(ESP_BLE_SM_IOCAP_MODE, ESP_IO_CAP_OUT);
  setSecurity(ESP_BLE_SM_MAX_KEY_SIZE, 16);
  setSecurity(ESP_BLE_SM_SET_INIT_KEY, ESP_BLE_ENC_KEY_MASK | ESP_BLE_ID_KEY_MASK);
  setSecurity(ESP_BLE_SM_SET_RSP_KEY, ESP_BLE_ENC_KEY_MASK | ESP_BLE_ID_KEY_MASK);

  auto* server = BLEDevice::createServer();
  server->setCallbacks(&connections);
  auto* service = server->createService(serviceUuid);
  auto* characteristic = service->createCharacteristic(statusUuid, BLECharacteristic::PROPERTY_READ);
  characteristic->setAccessPermissions(ESP_GATT_PERM_READ_ENC_MITM);
  characteristic->setCallbacks(&status);
  service->start();

  auto* advertising = BLEDevice::getAdvertising();
  advertising->addServiceUUID(serviceUuid);
  advertising->setScanResponse(true);  // Keep the 128-bit UUID in the primary packet.
  BLEDevice::startAdvertising();
}

void loop() {
  if (restartAdvertising.exchange(false)) {
    BLEDevice::startAdvertising();
  }
  delay(100);
}
