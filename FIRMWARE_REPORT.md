# Nova Auto Firmware v0.1.0 · стендовый отчёт от 23 декабря 2026 года

**Результат** — исполняемая прошивка для классического ESP32-WROOM-32E и отдельный симулятор Windows/Linux. Основной комплект — DEVELOPMENT для N16. Состояние готовности ограничено первым запуском на отдельной чистой плате и испытаниями по [контрольному листу](Nova-Auto-Firmware/tests/hardware/CHECKLIST.md). Оборудование не подключалось. Работоспособность в автомобиле не проверена. Запись Flash, смена eFuse и операции с проектом отопителя не выполнялись.

## 1. Состав проекта

[Исходники этой сборки](https://github.com/dexsium/nova-auto/tree/0241889ccc598a90ed8e1966f5f67e721f7462d6/Nova-Auto-Firmware) · [быстрый старт](Nova-Auto-Firmware/README.md) · [модули и архитектура](Nova-Auto-Firmware/docs/ARCHITECTURE.md) · [изменения](Nova-Auto-Firmware/CHANGELOG.md). Проект помещён в отдельный каталог общего репозитория, процессы Actions расположены в его корне. Полный состав отслеживаемых файлов прошивки и её сборок приведён в приложении в конце отчёта.

## 2–4. Разработка Ewgeniy, архивы и исходники

Изучены [публикация №128 и обсуждение](https://forum.arduino.ru/t/druzya-pomogite-razobratsya-chto-za-interfejs-peredachi-dannyh-starline/10141?page=7), руководства [A91](https://store.starline.ru/upload/iblock/d0b/StarLine_A91_install_v9_C7.pdf) и [M22/M32](https://store.starline.ru/upload/iblock/3e5/StarLine_M22_M32_L7_user_v4.pdf), [ответ поддержки StarLine](https://support.starline.ru/communities/14/topics/72658-obschenie-mezhdu-a91-i-m31). Оба ZIP получены и исследованы без запуска сторонних программ.

| Архив | Результат |
|---|---|
| StarLineDataLine.zip, 17 959 байт | Проверены platformio.ini, partitions.csv, lib/README, SL_Data_ESP32.h/.cpp, sl_data_esp32_test.ino и ble_ota.h. Найдены Arduino, esp32dev, разделы на 8 МБ, BLE и обработчик обновлений. Переносимость на N4/N16 и работу конкретной A91 по чужим исходникам установить нельзя. |
| StarLineBle.zip, 3 871 541 байт | Внутри APK. Проверена структура, в том числе манифест и DEX. Исходного Android-проекта в архиве нет. |

Лицензии на включение этих материалов в проект не обнаружено. Сторонний код и APK не распространяются. Назначение X8 описано в документации. Электрические параметры для самостоятельного сопряжения и авторизованный протокол обмена не установлены. [Отчёт, ссылки на архивы и SHA-256](Nova-Auto-Firmware/docs/STARLINE_COMPATIBILITY_REPORT.md).

## 5–6. Реализация и границы проверки

| Узел | Реализовано | До практического использования |
|---|---|---|
| SystemManager, VehicleState | Общий C++ для ESP32 и ПК, режимы, TTL, источник, время, достоверность, неизвестные поля, журнал, переключение профилей | Проверить конкурентную работу FreeRTOS, аппаратные отключения и пределы памяти |
| Хранение | NVS для конфигурации, SPIFFS для двух экземпляров истории с поколением и CRC32, отдельный diag. Ротация 24 событий, 72 точек и 12 поездок | Испытать питание, износ и восстановление. Потеря последних 120 с изменений и незаконченной поездки возможна |
| BLE | Защищённое сопряжение в окне USB, сверка владельца, пять характеристик для снимка, информации, настроек, журнала и диагностики | Проверить сопряжение, перезапуск, смену адресов и чтение частями на реальных телефонах |
| LTE и навигация | SIM7600G-H, PPPoS, опциональный CMUX, SNTP, фильтр координат, последняя точка с возрастом и поездки | Проверить конкретную ревизию, питание и сеть. Без CMUX во время PPP опрос GNSS на том же UART приостановлен. Спутники и точность требуют подтверждённого источника |
| Сервер | Клиент HTTPS-регистрации, MQTTS, LWT, события, QoS 1, повторная связь, буфер до подтверждения. Локальный тестовый HTTP и Mosquitto | Нужен собственный сервис с ACL и учётными данными. Удалённая запись настроек не включена |
| Датчики | BME280, LIS3DH, основной и резервный каналы ADS1115 с настраиваемым масштабом | Нужны разводка, защита, эталонная калибровка и подбор порогов. Точный заряд АКБ из напряжения не вычисляется |
| Диагностика, A91 | TWAI с приёмом и счётчиком кадров без передачи, интерфейс чтения подтверждённых статусов и отключённый исполнительный канал. Шесть операций доступны в настольной имитации | Неизвестны ЭБУ, формат CAN, данные Jatco и X8. Нет активных OBD-запросов, реального запуска двигателя или управления замками |
| Питание и обновление | Контроль памяти, watchdog, режимы потребления, подготовка ко сну, HTTPS OTA с проверками подписи, платы, состояния и хеша, два слота и откат | Сон выключен в штатной конфигурации. Ключ релиза отсутствует. Установка OTA заблокирована, обновление по BLE не реализовано. Испытания подписи, отката и потребления на устройстве не проводились |

## 7–10. Компиляция, тесты, Flash и RAM

Коммит **0241889ccc598a90ed8e1966f5f67e721f7462d6**. CMake, ESP-IDF **5.5.6**, esp_modem **1.4.0**, цель esp32. Профили DEVELOPMENT и SIMULATION собраны в GitHub Actions. HARDWARE и PRODUCTION доступны как параметры сборки. Их аппаратная пригодность не подтверждена.

| Профиль | Плата | Приложение | Слот | Свободно в слоте | DRAM | IRAM | Объединённый файл |
|---|---|---:|---:|---:|---:|---:|---:|
| DEVELOPMENT | N16 | 991 920 | 6 291 456 | 5 299 536 (84,2 %) | 51 436 | 98 319 | 16 646 144 |
| DEVELOPMENT | N8 | 991 920 | 3 473 408 | 2 481 488 (71,4 %) | 51 436 | 98 319 | 8 257 536 |
| DEVELOPMENT | N4 | 991 920 | 1 835 008 | 843 088 (45,9 %) | 51 436 | 98 319 | 4 063 232 |
| SIMULATION | N16 | 558 576 | 6 291 456 | 5 732 880 (91,1 %) | 45 644 | 96 055 | 16 646 144 |
| SIMULATION | N8 | 558 576 | 3 473 408 | 2 914 832 (83,9 %) | 45 644 | 96 055 | 8 257 536 |
| SIMULATION | N4 | 558 576 | 1 835 008 | 1 276 432 (69,6 %) | 45 644 | 96 055 | 4 063 232 |

Размеры nova-auto.bin и остаток каждого OTA-слота в таблице приведены в байтах. Статические DRAM и IRAM взяты из idf.py size. Это не измерение свободной кучи при работе BLE, PPP и TLS. Проверить минимум heap и запас стека через health под нагрузкой. [Разметка OTA](Nova-Auto-Firmware/docs/OTA.md) предусматривает два одинаковых слота. Размер объединённого образа включает промежутки между разделами и пустое хранилище истории.

- Успешны 10 групп тестов C++ на Windows и Unity на Linux. В CI использованы AddressSanitizer, контроль утечек и UndefinedBehaviorSanitizer. Прогон 604 800 виртуальных секунд с параллельным чтением проверяет логику. Он не подтверждает неделю непрерывной работы на ESP32 и отсутствие всех гонок.
- Все 20 сценариев прошли проверку HTTP, форматов JSON Schema и пакетов BLE. Проверены отказы при неверной авторизации и повторе команды. Примеры JSON проверены отдельно.
- В CI прошли обмен с локальным Mosquitto и тест 20 пакетов через NovaPacket.decode приложения Flutter. Скачанный Windows-симулятор прошёл ту же проверку с декодером Flutter и HTTP-тест с JSON Schema. Dart-анализатор не выявил замечаний.
- Проверены SHA-256 скачанных ZIP и файлов по манифестам, заголовок Flash, расположение приложения, таблицы и истории внутри объединённых образов. Скрипты всех шести комплектов прошли проверку файлов и отклонили заведомо неверный порт до открытия последовательного соединения. Синтаксис команды Monitor_Device проверен отдельно.

[Описание тестов и воспроизведение](Nova-Auto-Firmware/docs/TESTING.md). Автотесты имитируют отказ OTA, повреждение записи и критические условия. Они не воспроизводят реальное исчезновение напряжения, радиопомехи и все ошибки операторской сети.

## 11–12. Бинарные файлы и GitHub Actions

[DEVELOPMENT](https://github.com/dexsium/nova-auto/actions/runs/51240379303) · [SIMULATION](https://github.com/dexsium/nova-auto/actions/runs/51240422374) · [Windows и Linux](https://github.com/dexsium/nova-auto/actions/runs/51240379497) · [тесты](https://github.com/dexsium/nova-auto/actions/runs/51240379325). Артефакты GitHub имеют ограниченный срок хранения. Ссылки могут требовать входа.

| Профиль | Комплект | SHA-256 архива |
|---|---|---|
| DEVELOPMENT | [Nova-Auto-Firmware-16MB.zip](https://github.com/dexsium/nova-auto/actions/runs/51240379303/artifacts/17624810918) | `83a8b13532b2a07c0e25620e456466b68d5a2bed67475a3f49244afc099bf75c` |
| DEVELOPMENT | [Nova-Auto-Firmware-8MB.zip](https://github.com/dexsium/nova-auto/actions/runs/51240379303/artifacts/17624780434) | `89d653fb133af3fc8f9fb4da7a0f22dd8e3a2058661f5ee20fb91e5f0d60aefa` |
| DEVELOPMENT | [Nova-Auto-Firmware-4MB.zip](https://github.com/dexsium/nova-auto/actions/runs/51240379303/artifacts/17622679560) | `53b58e635a458f4afc8d71548d06d1551fc66e9c2defa7c554587ba95c64609e` |
| SIMULATION | [Nova-Auto-Firmware-16MB.zip](https://github.com/dexsium/nova-auto/actions/runs/51240422374/artifacts/17624576811) | `70c96b55e95d15c416366d4d5d526f3f0c2e7312fd9f00868a72c63d65c4a7cf` |
| SIMULATION | [Nova-Auto-Firmware-8MB.zip](https://github.com/dexsium/nova-auto/actions/runs/51240422374/artifacts/17624870006) | `6bc8dc23c8b97c6994c10d68ce5165e33a57c0f68a64cd9b42dd9a5edc61b8c6` |
| SIMULATION | [Nova-Auto-Firmware-4MB.zip](https://github.com/dexsium/nova-auto/actions/runs/51240422374/artifacts/17623059243) | `edbed2763f6cc1aad0d88d90014088a2d07297bf14ae20ae9436dddb55527358` |
| HOST | [Nova-Auto-Simulator.zip](https://github.com/dexsium/nova-auto/actions/runs/51240379497/artifacts/17622249945) | `d65ab3f2770cfa968dbd3ec561d951f4eb176192c4f7affc60df563274f1978d` |

Каждый комплект ESP32 содержит bootloader.bin, partition-table.bin, ota_data_initial.bin, nova-auto.bin, history.bin, merged-firmware.bin, flash_args, flasher_args.json, manifest.json, SHA256SUMS.txt, size.txt, зависимости, README_RU.md и скрипты Windows. Симулятор содержит nova-simulator.exe, nova-simulator для Linux x64, панель, сценарии, схемы, инструкции и Run_Simulator.bat. Отдельный файл приложения не предназначен для записи с адреса 0.

## 13–15. Что купить и с чего начать

1. **Без платы** распаковать Nova-Auto-Simulator.zip. С Python 3.10+ в PATH запустить Run_Simulator.bat, открыть http://127.0.0.1:8790/ и ввести Local simulation token из консоли. Выбрать «Под охраной», включить прогрев. Затем в «Движении» проверить отказ остановки. Закрыть через Ctrl+C. [Подробности](Nova-Auto-Firmware/README.md).
2. **Для первого теста BLE** выбрать ESP32-WROOM-32E-N16 на плате с EN/BOOT, питанием, мостом USB–UART 3,3 В и кабелем данных. Модем и автомобиль для этого не нужны. [Перечень комплектующих](Nova-Auto-Firmware/docs/BOM.md) и [схема стенда](Nova-Auto-Firmware/docs/WIRING.md) содержат следующий этап с SIM7600G-H, антеннами, согласованием UART, BME280, LIS3DH, ADS1115 и пассивным CAN. Модели питания, защиты, антенн, BMS и интерфейса сигнализации зависят от выбранных плат и пока не утверждены.
3. **Первая запись** только по отдельному решению владельца на пустую плату. Отключить другие устройства. Выбрать ZIP по профилю и фактической Flash, проверить хеш, распаковать. В среде с esptool и pyserial запустить Flash_Firmware.bat, сверить COM и пройти раздельные подтверждения проверки и записи. При наличии чужих данных остановиться. Разметка BLE Probe несовместима. [Инструкция для Windows](Nova-Auto-Firmware/docs/INSTALLATION.md).
4. **Телефон** — открыть Monitor_Device.bat, выбрать тот же порт на 115200, выполнить health и state. Ввести pair. За 90 секунд в Nova Auto выбрать «Подключить модуль → Найти модуль», выбрать свою плату и ввести шестизначный код с USB. Для SIMULATION команда sim 4 показывает прогрев, sim 12 — пропажу GPS. Для DEVELOPMENT подключаемые выводы сначала настроить по [профилю платы](Nova-Auto-Firmware/docs/HARDWARE.md).

## 16–18. Приложение и сервер

- В [описании API](Nova-Auto-Firmware/docs/API.md) есть схемы, примеры и запуск отдельной точки входа Flutter для отладки на том же компьютере. [Интерфейс BLE](Nova-Auto-Firmware/docs/BLE.md) сохраняет UUID и плоскую телеметрию версии 1. Установленный на iPhone TestFlight №7 читает BLE. Локальный HTTP Windows с физического iPhone недоступен. Новая мобильная версия в рамках задачи прошивки не выпускалась.
- В Nova Auto нужны заметная метка simulation, отображение возраста измерения и источника, настройки и журнал через характеристики 103–105, раздельные статусы BLE/LTE, карта последней точки, история поездок и серверная авторизация. Кнопки физических команд оставить выключенными.
- [Серверный контракт](Nova-Auto-Firmware/docs/MQTT.md) требует регистрацию и привязку к владельцу, ротацию и отзыв токенов, ACL отдельных топиков, контроль повторов, хранилище маршрутов, политику удаления, API для Flutter, уведомления APNs и публикацию подписанных обновлений. Внешний сервер в составе прошивки не развёрнут.

## 19–20. Оставшиеся проверки

Начать с пустой платы и связи с телефоном. Далее по одному подключить и откалибровать датчики, проверить восстановление после потери питания, затем испытать LTE, GNSS, потерю сети, очереди и отказ недоверенному серверу. На изолированном CAN-стенде независимо проверить отсутствие передачи. Определить ЭБУ и ревизию A91 до проектирования любого интерфейса автомобиля. После этого провести длительный прогон с контролем тока, температуры, памяти, работы после охлаждения и отката на запасной плате.

[Цели энергопотребления](Nova-Auto-Firmware/docs/POWER_MANAGEMENT.md) со стороны 12 В составляют до 3 мА в глубоком сне, 10 мА на экономичной стоянке и 25 мА с мобильной сетью. Фактических измерений нет. Управление силовым питанием модема и постоянная эксплуатация зимой требуют аппаратной проверки. См. [ограничения защиты](Nova-Auto-Firmware/docs/SECURITY.md) и [последовательность испытаний](Nova-Auto-Firmware/tests/hardware/CHECKLIST.md).

## Приложение. Структура исходников

```text
.github/
  workflows/
    firmware-build.yml
    firmware-tests.yml
    host-simulator.yml
Nova-Auto-Firmware/
  components/
    core/
      CMakeLists.txt
      engine.cpp
      engine.hpp
      state.cpp
      state.hpp
  config/
    n16.defaults
    n4.defaults
    n8.defaults
  docs/
    API.md
    ARCHITECTURE.md
    BLE.md
    BOM.md
    HARDWARE.md
    INSTALLATION.md
    MQTT.md
    OTA.md
    POWER_MANAGEMENT.md
    SECURITY.md
    STARLINE_COMPATIBILITY_REPORT.md
    TESTING.md
    WIRING.md
  main/
    history/
      layout.txt
    CMakeLists.txt
    Kconfig.projbuild
    app_main.cpp
    ble.cpp
    hardware.cpp
    idf_component.yml
    modem_bridge.c
    modem_bridge.h
    network.cpp
    runtime.hpp
    update.cpp
  partitions/
    partitions_16mb.csv
    partitions_4mb.csv
    partitions_8mb.csv
  schema/
    ble.json
    command.json
    example-ble.json
    example-state.json
    state.json
  tests/
    hardware/
      CHECKLIST.md
    integration/
      contract.py
      flutter_contract.dart
      mqtt_check.py
    unit/
      test_core.cpp
  tools/
    flutter/
      host.dart
    simulator/
      compose.yml
      host.cpp
      index.html
      mosquitto.conf
      server.py
    package.py
  .gitignore
  Build_Firmware.bat
  Build_Firmware.ps1
  CHANGELOG.md
  CMakeLists.txt
  Flash_Firmware.bat
  Flash_Firmware.ps1
  Monitor_Device.bat
  README.md
  README_RU.md
  Run_Simulator.bat
  Setup_Environment.ps1
  sdkconfig.defaults
```
