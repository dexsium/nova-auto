# Nova Auto BLE Probe

Прошивка для проверки связи iPhone с платой на **ESP32-WROOM-32E-N16
(16 МБ флеш-памяти)**. Используйте стенд без подключения к автомобилю.
Запись образа заменит прошивку и сотрёт настройки и пары BLE.

Плата передаёт свой ID, версию прошивки, номер пакета и время с момента
включения. Она не читает датчики автомобиля и не управляет охраной,
замками или двигателем.

## Установка по USB

Если на плате есть встроенный USB–UART, подключите её кабелем с передачей
данных. Для платы без встроенного преобразователя нужен внешний
[USB–UART с логическими уровнями 3,3 В](https://docs.espressif.com/projects/esptool/en/release-v4/esp32/esptool/serial-connection.html).
Подключайте его к сервисному разъёму по схеме платы. Не подавайте на UART
5 В. У платы без автосброса используйте предусмотренный изготовителем
[режим загрузки](https://docs.espressif.com/projects/esptool/en/release-v4/esp32/advanced-topics/boot-mode-selection.html).

В GitHub Actions откройте успешный запуск **ESP32 BLE probe** и распакуйте
архив **NovaAuto-BLE-Probe-N16**. В PowerShell перейдите в папку с файлом
`NovaAuto-BLE-Probe-N16.bin`. В диспетчере устройств найдите номер порта.
Замените `COM7` ниже своим портом и закройте программы, которые его используют.
Для следующих команд нужен Python 3.

```powershell
Get-FileHash .\NovaAuto-BLE-Probe-N16.bin -Algorithm SHA256
python -m pip install esptool==4.8.1
python -m esptool --chip esp32 --port COM7 flash_id
```

Сверьте хеш с `SHA256SUMS.txt`. Только если он совпадает и esptool определил
`Detected flash size: 16MB`, запишите объединённый образ с адреса `0x0`.

```powershell
python -m esptool --chip esp32 --port COM7 write_flash --flash_size 16MB 0x0 NovaAuto-BLE-Probe-N16.bin
```

## Проверка с iPhone

1. Откройте монитор порта на скорости **115200** и перезапустите плату
   в обычном режиме (кнопка EN или Reset, если есть).
   Подойдёт монитор Arduino IDE или команда
   `python -m serial.tools.miniterm COM7 115200`. Запомните имя `Nova Auto XXXXXX`.
2. В Nova Auto откройте **Подключение → Найти модуль**. Разрешите Bluetooth
   и выберите плату с таким именем.
3. При создании пары в мониторе появится строка `Nova Auto BLE passkey`.
   Введите все шесть цифр в системном окне iPhone, включая начальные нули.
   Код создаётся заново при каждой попытке сопряжения. Телефон и плата
   запоминают пару. После повторной прошивки при ошибке соединения забудьте
   старую пару в настройках Bluetooth iPhone и повторите поиск.
4. Проверьте, что приложение показывает `probe-1`, номер пакета растёт
   и время работы платы меняется. При выключении питания связь должна пропасть.

## Для разработки

Из каталога `firmware/nova_ble_probe` выполните `pio run -e esp32_wroom_32e_n16`
в PlatformIO 6.1.18. В `platformio.ini` выбраны DIO 40 МГц и таблица
`default_16MB.csv` для [ESP32-WROOM-32E-N16](https://documentation.espressif.com/esp32-wroom-32e_esp32-wroom-32ue_datasheet_en.pdf).
Объединённый файл занимает меньше 16 МБ, так как пустые разделы в конце
памяти не записываются.

Плата рекламирует сервис `8c87a100-a1be-4e8d-aeb7-4e5e2fb3ad01`.
Характеристика `8c87a101-a1be-4e8d-aeb7-4e5e2fb3ad01` доступна только
для чтения по защищённому соединению с подтверждением кода. Каждое чтение
возвращает JSON в UTF-8 без завершающего нуля. Поля `seq` и `uptime`
отсчитываются с загрузки платы, `uptime` измеряется в секундах.

```json
{"v":1,"id":"nova-0123456789ab","seq":1,"firmware":"probe-1","uptime":24}
```

Документация Espressif по [сопряжению BLE](https://docs.espressif.com/projects/esp-idf/en/v4.4.8/esp32/api-reference/bluetooth/esp_gap_ble.html),
[разрешениям GATT](https://docs.espressif.com/projects/esp-idf/en/v4.4.8/esp32/api-reference/bluetooth/esp_gatt_defs.html)
и [записи объединённых образов](https://docs.espressif.com/projects/esptool/en/release-v4/esp32/esptool/basic-commands.html).
