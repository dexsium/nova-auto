# Nova Auto Firmware 0.3.0 · стендовый выпуск

23 декабря 2026 г. • Основная платформа **ESP32-S3-DevKitC-1 N16R8**. В GitHub выберите архив **Nova-Auto-Firmware-S3-N16R8.zip** в процессе DEVELOPMENT. В общем комплекте он лежит в каталоге DEVELOPMENT. Архив с похожим именем 16MB предназначен для классического ESP32.

## Что удалось проверить

| Проверка | Результат |
| --- | --- |
| [Сборка DEVELOPMENT](https://github.com/dexsium/nova-auto/actions/runs/51259450267) и [сборка SIMULATION](https://github.com/dexsium/nova-auto/actions/runs/51259493316) | ESP-IDF 5.5.6, все восемь заданий завершились успешно. [Исходники образов](https://github.com/dexsium/nova-auto/tree/ce1e2349d76a6a6aaa860f4cfbc5ea3c69cd6a96/Nova-Auto-Firmware) |
| Проверка артефактов | SHA-256 GitHub, внутренние суммы, модели CPU в загрузчике и приложении, начальные адреса, таблица разделов и SPIFFS. В Windows проверен отказ регистратора при несовпадении идентификатора на имитации порта |
| [Модульные и интеграционные тесты](https://github.com/dexsium/nova-auto/actions/runs/51259450198) | 11 групп C++ с проверками ASan и UBSan. Три теста анализатора журнала на синтетических примерах. Моделирование семи суток не заменяет длительного прогона на плате |
| [Симулятор](https://github.com/dexsium/nova-auto/actions/runs/51261384438) | Linux и Windows, 20 сценариев, схемы JSON, BLE, авторизация, отклонение повторов, локальный MQTT. Отдельно проверена работа декодера Flutter с загруженным Windows-бинарником |
| iOS | 32 теста Flutter, отдельное сравнение четырёх эталонных экранов, статический анализ и проверка декодера на Windows прошли. [Сборка №10](https://github.com/dexsium/nova-auto/actions/runs/51259450174) с iOS SDK 27.1 подтверждена проверкой Info.plist и Mach-O. Apple приняла подписанную Nova Auto 1.0.0 (10) без ошибок и предупреждений. Состояние внутреннего TestFlight — IN_BETA_TESTING. Внешнее тестирование не запрашивалось. |
| [Сервер](https://github.com/dexsium/nova-auto/actions/runs/51259450366) | HTTPS и MQTT поверх TLS, привязка, ACL, маршруты, повторы, подтверждение статуса, отзыв и перевыпуск ключей, тест APNs с локальным получателем |
| Физическая приёмка | Реальная N16R8 не подключена. Маркировку поставки, работу памяти, UART, BLE, I²C, датчиков, GNSS, модема, ток и поведение в автомобиле ещё предстоит проверить |

## Что изменилось

* Приложение принимает геозоны и маршруты от своего сервера. Для создания зоны удерживайте точку на карте. Сервер хранит до восьми зон, проверяет свежесть GPS, учитывает точность и фиксирует въезд и выезд. Доступны фильтры по периоду, миниатюры, время движения, остановки, скорость и пробег. Для адреса нажмите «Запросить адрес у Apple». При отсутствии измеренного объёма израсходованного топлива стоимость скрыта. Для расчёта по текущей цене задайте стоимость литра.
* В настройках переключаются мили, °F и галлоны США. В разделе «Безопасность» можно включить биометрию, посмотреть привязку одного iPhone и одного модуля и отозвать их доступ к серверу. После подтверждения понадобится новый код от администратора. Серверная история сохраняется.
* В диагностике показаны времена замеров. Компактный BLE-пакет передаёт возраст и срок актуальности числовых измерений в пределах 512 байт. Если время не поместилось или недоступно, приложение показывает время пакета. В телеметрии MQTT есть метаданные датчиков.
* Для пассивного CAN-стенда выбран TCAN1051HV-Q1 с аппаратным режимом Silent. Используйте актуальные [ведомость](Nova-Auto-Firmware/docs/BOM.md) и [схему](Nova-Auto-Firmware/docs/WIRING.md) из SOURCE. Не используйте ранее указанный TCAN1042HV-Q1 как замену.
* [Инструменты стенда](Nova-Auto-Firmware/tests/hardware/MEASUREMENTS.md) проверяют журнал 72 часов, вычисляют расход энергии по CSV и оценивают погрешность калибровки ADS1115. Пять локальных тестов пройдены на синтетических примерах. На этом этапе устройства к ПК не подключались. Эти инструменты и уточнённая схема добавлены после сборки образов, в [ревизии 47a5db6](https://github.com/dexsium/nova-auto/commit/47a5db62cf6c0ef5652b026d7db7ff6c9d1af97d). Код ESP-IDF с момента сборки остался прежним.

## Плата, интерфейсы и память

Сборка S3 использует esp32s3, DIO Flash 16 МиБ и Octal PSRAM 8 МиБ при 40 МГц. Загрузчик S3 начинается с 0x0, классического ESP32 с 0x1000. Есть отдельный CSV S3 и два одинаковых раздела OTA по 5 МиБ. Заголовки обоих исполняемых файлов сверяются при упаковке и перед выбором порта. При обнаружении несовместимой памяти дальнейшая инициализация запрещена. Исправность аппаратуры по сборке не определяется.

Размер S3 DEVELOPMENT составляет 1 031 824 байта, 19,68% одного слота. Линкер сообщает 125 847 из 341 760 байт DIRAM и 16 384 из 16 384 байт отдельного сегмента IRAM. Это статическая раскладка. Фактический минимум свободной внутренней памяти доступен в health при работе. Образ SIMULATION занимает 585 808 байт.

Снимок истории выделяется в PSRAM через heap_caps_malloc. По USB при старте проверяются flash=16777216, psram=8388608, положительный размер checkpoint и status=OK. Сохраните только эти строки, заголовок Nova Auto и ответ health. [Анализатор](Nova-Auto-Firmware/tests/integration/check_boot.py) сверяет журнал с эталоном и требует смонтированное хранилище. Сырые журналы сопряжения содержат код BLE, не передавайте их посторонним.

[Схема N16R8 и настройка GPIO](Nova-Auto-Firmware/docs/S3_N16R8.md) · [Схема стенда](Nova-Auto-Firmware/docs/WIRING.md) · [Комплектующие](Nova-Auto-Firmware/docs/BOM.md) · [Питание](Nova-Auto-Firmware/docs/POWER_MANAGEMENT.md)

На основной плате предложены GPIO8/9 для I²C, GPIO4 для INT1 LIS3DH, GPIO17/18 для TX/RX UART1 через согласование уровней. UART0 через USB–UART остаётся консолью. Выводы памяти, в том числе GPIO35–37, загрузочные контакты, USB, JTAG и контакты светодиода обеих ревизий исключены. До настройки периферия отключена. TWAI работает исключительно в режиме наблюдения на стенде.

## Переносимость

В обеих конфигурациях скомпилированы штатные компоненты ESP-IDF, NimBLE, NVS, SPIFFS, FreeRTOS, esp_modem 1.4.0, PPP, HTTP, MQTT, mbedTLS, OTA и драйверы шин проекта. Сочетание конкретного модема, CMUX и GNSS на реальном железе не проверялось. Отсутствие CMUX ограничивает получение GNSS в активной сессии PPP. Поддержка CGNSSINFO зависит от прошивки модема. При наличии доступен HDOP, его нельзя трактовать как число метров.

[Статический разбор Ewgeniy и A91](Nova-Auto-Firmware/docs/STARLINE_COMPATIBILITY_REPORT.md) содержит ссылки и хеши обоих архивов. Проверены platformio.ini, partitions.csv, lib/README, SL_Data_ESP32.h/.cpp, sl_data_esp32_test.ino и ble_ota.h. StarLineBle.zip содержит APK. Указанная конфигурация Arduino esp32dev, разделы 8 МиБ, привязка к Bluedroid и выводам 25, 32, 33, 34 не подходят для прямого использования на выбранной плате. Сторонний код и APK не запускались и в дистрибутив не входят.

## Состав и запуск

* [Архитектура и модули](Nova-Auto-Firmware/docs/ARCHITECTURE.md). Полная структура выпуска приведена ниже.
* [Первая установка на Windows](Nova-Auto-Firmware/docs/INSTALLATION.md). В архиве платы находятся bootloader.bin, partition-table.bin, ota_data_initial.bin, nova-auto.bin, history.bin, merged-firmware.bin, скрипты, manifest.json, зависимости, отчёт size.txt и SHA256SUMS.txt. Используйте отдельную пустую плату. При наличии старой прошивки остановитесь, не стирайте её.
* [Симулятор для ПК](Nova-Auto-Firmware/README.md). Распакуйте HOST/Nova-Auto-Simulator.zip, запустите Run_Simulator.bat, введите локальный код на http://127.0.0.1:8790/. Для стендовой имитации на самой плате есть отдельная папка SIMULATION.
* [Связь с Flutter](Nova-Auto-Firmware/docs/API.md) и [защищённое сопряжение](Nova-Auto-Firmware/docs/BLE.md). Через USB–UART 115200 введите pair. На iPhone за 90 с найдите модуль и введите шестизначный код из консоли. В «Настройках модуля» доступны параметры, память, журнал, APN, привязка сервера, статус и обновления. Показания с пометкой СТЕНД относятся к симуляции.
* [Контракт MQTT](Nova-Auto-Firmware/docs/MQTT.md) и [установка сервера](server/README_RU.md). Архив SERVER содержит службу, схему, публичный ключ и четыре подписанных образа DEVELOPMENT. Ключи пользователей и Apple в комплект не входят. Для связи нужны доступный VPS, доверенный сертификат, SIM, APN, сеть, одноразовое приглашение и согласие владельца на передачу координат. Выбран срок хранения серверной истории до 90 дней. Телефон хранит ключи в Keychain.
* [Обновление и откат](Nova-Auto-Firmware/docs/OTA.md). Подписи всех четырёх комплектов проверены отдельным валидатором Node.js. Подпись пакета OTA не включает Secure Boot. Без подтверждённого состояния парковки, двигателя, скорости и питания запись остаётся заблокированной. Ключ подписи закрыт Windows DPAPI на компьютере сборки, в публичных исходниках только открытый ключ.

## Выпуск и ограничения

| Профиль | Архив GitHub Actions | SHA-256 архива |
| --- | --- | --- |
| DEVELOPMENT | [Nova-Auto-Firmware-S3-N16R8.zip](https://github.com/dexsium/nova-auto/actions/runs/51259450267/artifacts/17632167357) | `5c0cb52d51369b0e55ef4ddf2d6b65b1e6699966aee7bbe4e8d133234f4b2426` |
| DEVELOPMENT | [Nova-Auto-Firmware-16MB.zip](https://github.com/dexsium/nova-auto/actions/runs/51259450267/artifacts/17632805320) | `ebc203b33a4824d6da9b4cb40aedf70e70f75c323ad561632ec2499caaea8530` |
| DEVELOPMENT | [Nova-Auto-Firmware-8MB.zip](https://github.com/dexsium/nova-auto/actions/runs/51259450267/artifacts/17631452800) | `4da6b8aea98643c5e9fe97edf8096cb362c40b8b03cb5d1e28d2e57a2a2042c0` |
| DEVELOPMENT | [Nova-Auto-Firmware-4MB.zip](https://github.com/dexsium/nova-auto/actions/runs/51259450267/artifacts/17631158175) | `8a9644ad9241c9f2d03bad8bc7851a16c54def54b3dbb3fdb31d6990050df442` |
| SIMULATION | [Nova-Auto-Firmware-S3-N16R8.zip](https://github.com/dexsium/nova-auto/actions/runs/51259493316/artifacts/17631283542) | `f88abeee1b2b553cf3fb241a2858c7041555ab681be97c0b7c62c39036eeb5ec` |
| SIMULATION | [Nova-Auto-Firmware-16MB.zip](https://github.com/dexsium/nova-auto/actions/runs/51259493316/artifacts/17632127597) | `94af796507dc8cf1a5270ebd4701253b0a21e10456af5ffde9bf09e68bc33bfe` |
| SIMULATION | [Nova-Auto-Firmware-8MB.zip](https://github.com/dexsium/nova-auto/actions/runs/51259493316/artifacts/17631981422) | `5c71c74b6caff77f75f97b41bfd4957c49788944b68b601965c06637cd730a93` |
| SIMULATION | [Nova-Auto-Firmware-4MB.zip](https://github.com/dexsium/nova-auto/actions/runs/51259493316/artifacts/17631459686) | `7230ddbad8aa596ed9718b4fbc4b5b346739eab2f798da95e5f5bc12d40d57cb` |
| HOST | [Nova-Auto-Simulator.zip](https://github.com/dexsium/nova-auto/actions/runs/51261384438/artifacts/17632262089) | `70d878dfe1b69f919a7a78aaeb177d2f3af2ac32c1476e8b8e967a7299cd850c` |

Внешний SSH московского VPS до авторизации не отвечал. Поддержка провайдера передала обращение специалисту. Развёртывание сервиса, публичный TLS, подключение реальной SIM и доставка APNs на iPhone не подтверждены. Идентификаторы сервера, пароль, координаты и ключи исключены из публичного отчёта.

[План испытаний](Nova-Auto-Firmware/tests/hardware/CHECKLIST.md) · [Методика](Nova-Auto-Firmware/docs/TESTING.md) · [Ограничения безопасности](Nova-Auto-Firmware/docs/SECURITY.md)

1. Сверить ревизию, память, питание и 50 холодных стартов, затем проверить BLE, неверный код, смену телефона и восстановление связи.
2. По отдельности подключить и откалибровать датчики. Измерить просадки питания при регистрации LTE и ток во всех режимах, проверить пробуждение и отсутствие ложных тревог.
3. Подтвердить PPP, CMUX, GPS, потерю сети, восстановление незаконченной поездки, дубли и переполнение. Проверить TLS на настоящей плате и push на iPhone.
4. На запасной плате проверить прерванную передачу, отказ при неверной подписи, восстановление питания, откат и длительную нагрузку. Защитить NVS и ключи до эксплуатации.
5. Сверить ревизию A91, документацию ЭБУ и Jatco и доступность разрешённого канала подтверждений. Охрана и запуск виртуального автомобиля доступны в деморежиме. Исполнительных подключений к стартеру, зажиганию или иммобилайзеру нет. eFuse и другие платы не менялись.

## Файлы дистрибутива

```text
.github/workflows/firmware-build.yml
.github/workflows/firmware-tests.yml
.github/workflows/host-simulator.yml
.github/workflows/server.yml
Nova-Auto-Firmware/.gitignore
Nova-Auto-Firmware/Build_Firmware.bat
Nova-Auto-Firmware/Build_Firmware.ps1
Nova-Auto-Firmware/CHANGELOG.md
Nova-Auto-Firmware/CMakeLists.txt
Nova-Auto-Firmware/Flash_Firmware.bat
Nova-Auto-Firmware/Flash_Firmware.ps1
Nova-Auto-Firmware/Monitor_Device.bat
Nova-Auto-Firmware/README.md
Nova-Auto-Firmware/README_RU.md
Nova-Auto-Firmware/Run_Simulator.bat
Nova-Auto-Firmware/Setup_Environment.ps1
Nova-Auto-Firmware/components/core/CMakeLists.txt
Nova-Auto-Firmware/components/core/engine.cpp
Nova-Auto-Firmware/components/core/engine.hpp
Nova-Auto-Firmware/components/core/s3_board.hpp
Nova-Auto-Firmware/components/core/state.cpp
Nova-Auto-Firmware/components/core/state.hpp
Nova-Auto-Firmware/config/n16.defaults
Nova-Auto-Firmware/config/n4.defaults
Nova-Auto-Firmware/config/n8.defaults
Nova-Auto-Firmware/config/s3-n16r8.defaults
Nova-Auto-Firmware/docs/API.md
Nova-Auto-Firmware/docs/ARCHITECTURE.md
Nova-Auto-Firmware/docs/BLE.md
Nova-Auto-Firmware/docs/BOM.md
Nova-Auto-Firmware/docs/HARDWARE.md
Nova-Auto-Firmware/docs/INSTALLATION.md
Nova-Auto-Firmware/docs/MQTT.md
Nova-Auto-Firmware/docs/OTA.md
Nova-Auto-Firmware/docs/POWER_MANAGEMENT.md
Nova-Auto-Firmware/docs/S3_N16R8.md
Nova-Auto-Firmware/docs/SECURITY.md
Nova-Auto-Firmware/docs/STARLINE_COMPATIBILITY_REPORT.md
Nova-Auto-Firmware/docs/TESTING.md
Nova-Auto-Firmware/docs/WIRING.md
Nova-Auto-Firmware/main/CMakeLists.txt
Nova-Auto-Firmware/main/Kconfig.projbuild
Nova-Auto-Firmware/main/app_main.cpp
Nova-Auto-Firmware/main/ble.cpp
Nova-Auto-Firmware/main/hardware.cpp
Nova-Auto-Firmware/main/history/layout.txt
Nova-Auto-Firmware/main/idf_component.yml
Nova-Auto-Firmware/main/modem_bridge.c
Nova-Auto-Firmware/main/modem_bridge.h
Nova-Auto-Firmware/main/network.cpp
Nova-Auto-Firmware/main/runtime.hpp
Nova-Auto-Firmware/main/update-public.pem
Nova-Auto-Firmware/main/update.cpp
Nova-Auto-Firmware/partitions/partitions_16mb.csv
Nova-Auto-Firmware/partitions/partitions_4mb.csv
Nova-Auto-Firmware/partitions/partitions_8mb.csv
Nova-Auto-Firmware/partitions/s3_n16r8.csv
Nova-Auto-Firmware/schema/ble.json
Nova-Auto-Firmware/schema/command.json
Nova-Auto-Firmware/schema/example-ble.json
Nova-Auto-Firmware/schema/example-state.json
Nova-Auto-Firmware/schema/state.json
Nova-Auto-Firmware/sdkconfig.defaults
Nova-Auto-Firmware/tests/hardware/CHECKLIST.md
Nova-Auto-Firmware/tests/hardware/MEASUREMENTS.md
Nova-Auto-Firmware/tests/hardware/bench_report.py
Nova-Auto-Firmware/tests/hardware/record_s3.py
Nova-Auto-Firmware/tests/integration/check_boot.py
Nova-Auto-Firmware/tests/integration/contract.py
Nova-Auto-Firmware/tests/integration/flutter_contract.dart
Nova-Auto-Firmware/tests/integration/mqtt_check.py
Nova-Auto-Firmware/tests/unit/test_core.cpp
Nova-Auto-Firmware/tools/flutter/host.dart
Nova-Auto-Firmware/tools/package.py
Nova-Auto-Firmware/tools/release.py
Nova-Auto-Firmware/tools/simulator/compose.yml
Nova-Auto-Firmware/tools/simulator/host.cpp
Nova-Auto-Firmware/tools/simulator/index.html
Nova-Auto-Firmware/tools/simulator/mosquitto.conf
Nova-Auto-Firmware/tools/simulator/server.py
server/.gitignore
server/README_RU.md
server/admin.mjs
server/api.mjs
server/check-releases.mjs
server/deploy.sh
server/journeys.mjs
server/nova-auto.service
server/package-lock.json
server/package.json
server/push.mjs
server/refresh-cert.sh
server/store.mjs
server/test.mjs
```
