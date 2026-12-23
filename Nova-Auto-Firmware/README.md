# Nova Auto Firmware 0.2.0

[Основная плата ESP32-S3-DevKitC-1 N16R8, схема и сборка](docs/S3_N16R8.md). Поддержка ESP32 сохранена через явный профиль CLASSIC.

## Архив инструкций 0.1.0 для классического ESP32

# Nova Auto Firmware v0.1.0

Стендовая телематика на ESP32-WROOM-32E. Физических команд StarLine и передачи кадров CAN нет. По умолчанию периферийные выводы не назначены.

## Попробовать без платы

1. Распакуйте Nova-Auto-Simulator.zip. Потребуется Python 3.10+ в PATH. Дважды щёлкните Run_Simulator.bat. Для запуска из исходников дополнительно нужен g++ с C++17.
2. Откройте http://127.0.0.1:8790/ и вставьте код из строки Local simulation token. Код действует до закрытия процесса.
3. Выберите один из 20 сценариев. В режиме «Под охраной» попробуйте прогрев. В режиме «Движение» убедитесь, что остановка отклонена. Для проверки протокола откройте /ble или /details. Остановить процесс можно через Ctrl+C.
4. Дополнительно установите paho-mqtt 2.1.0 и запустите `docker compose -f tools/simulator/compose.yml up -d`, затем `Run_Simulator.bat --mqtt`. Для остановки брокера используйте тот же compose-файл с down. Тестовый брокер слушает только loopback и принимает исключительно тестовые данные.

## Плата

Читайте [установку](docs/INSTALLATION.md), [стенд](docs/WIRING.md) и [список компонентов](docs/BOM.md). Профиль DEVELOPMENT — основной. Прошивка выполняется отдельно, только на пустой плате. Старый BLE Probe имеет другую таблицу разделов.

## Документация

[Архитектура](docs/ARCHITECTURE.md) · [оборудование](docs/HARDWARE.md) · [StarLine](docs/STARLINE_COMPATIBILITY_REPORT.md) · [API и Flutter](docs/API.md) · [BLE](docs/BLE.md) · [MQTT и сервер](docs/MQTT.md) · [обновление](docs/OTA.md) · [защита](docs/SECURITY.md) · [питание](docs/POWER_MANAGEMENT.md) · [тесты](docs/TESTING.md).
