# StarLine A91 и Nova Auto v0.1.0

Статическая проверка 23.12.2026. Сторонний код и APK не запускались, их содержимое в репозиторий не включено. Локальный каталог исследования — %LOCALAPPDATA%\NovaAutoResearch\Ewgeniy-128.

## Первичные материалы

[Пост Ewgeniy №128 от 21 июля 2026](https://forum.arduino.ru/t/druzya-pomogite-razobratsya-chto-za-interfejs-peredachi-dannyh-starline/10141?page=7) описывает опыт автора на A91. Просмотрены страницы обсуждения [1](https://forum.arduino.ru/t/druzya-pomogite-razobratsya-chto-za-interfejs-peredachi-dannyh-starline/10141), [2](https://forum.arduino.ru/t/druzya-pomogite-razobratsya-chto-za-interfejs-peredachi-dannyh-starline/10141?page=2), [3](https://forum.arduino.ru/t/druzya-pomogite-razobratsya-chto-za-interfejs-peredachi-dannyh-starline/10141?page=3), [4](https://forum.arduino.ru/t/druzya-pomogite-razobratsya-chto-za-interfejs-peredachi-dannyh-starline/10141?page=4), [5](https://forum.arduino.ru/t/druzya-pomogite-razobratsya-chto-za-interfejs-peredachi-dannyh-starline/10141?page=5), [6](https://forum.arduino.ru/t/druzya-pomogite-razobratsya-chto-za-interfejs-peredachi-dannyh-starline/10141?page=6). Это наблюдения пользователей. Ни версия блока автора, ни поведение конкретной Granta из них не устанавливаются.

| Получено | Байт | SHA-256 |
| --- | ---: | --- |
| [StarLineDataLine.zip](https://drive.google.com/file/d/1WdgJz0EVzQvDgZCbLXBL9duu2gzWDKCV/view?usp=drive_link) | 17959 | 853a1dfbfc17f60d16d9bdde7d34ebcb8d7df94ce5ec0b996df388425aa27e6e |
| [StarLineBle.zip](https://drive.google.com/file/d/1ogiIrur-cqnRlrdpBrrWbuKgxaOiqfaC/view?usp=sharing) | 3871541 | 0b6f83fb57aff14897e819583553e930e0ca0a2675e350ef08d5b93986544b7b |

Проверены platformio.ini, partitions.csv, lib/README, SL_Data_ESP32.h/.cpp, src/sl_data_esp32_test.ino и src/ble_ota.h. Подтверждены esp32dev, Arduino через плавающий stable pioarduino, DIO 40 MHz, 8 MiB с двумя слотами по 0x2F0000, LittleFS и coredump. Указаны OneWire и DallasTemperature, используется DS18B20. Интерфейс SL_Data использует прерывания и GPIO. В скетче есть BLE-сервер, уведомления, шифрованная запись, bonding и Preferences. Обработчик BLE OTA использует две характеристики и Arduino Update. В просмотренном коде не установлена независимая проверка подписи релиза. Стороннюю схему доступа, константы и исполнительные GPIO не переносим.

Во втором ZIP только StarLineBle.apk. Внутри найдены AndroidManifest.xml, classes.dex, META-INF/BLEKEY.RSA, ссылки на BluetoothGatt. Это не исходники приложения. Отсутствие встроенной OTA в клиенте и тесты на A91 — слова автора. Работоспособность и безопасность не воспроизведены. Отдельного разрешения на использование исходников, APK и графики не найдено. lib/README — справка PlatformIO. Выбран независимый код с документированными API ESP-IDF.

## Граница совместимости

[Инструкция A91 C7, ред. 9, стр. 11, 19, 32](https://store.starline.ru/upload/iblock/d0b/StarLine_A91_install_v9_C7.pdf) определяет синий трёхконтактный X8 для внешнего GSM-модуля StarLine с комплектным кабелем. [M22/M32, стр. 9](https://store.starline.ru/upload/iblock/3e5/StarLine_M22_M32_L7_user_v4.pdf) упоминает A91 Dialog. [Ответ поддержки](https://support.starline.ru/communities/14/topics/72658-obschenie-mezhdu-a91-i-m31) перечисляет M20/M30/M21/M31/M22/M32 и сообщает, что протокол не предоставляется. Проверить ревизию, комплектный интерфейс и наличие оборудования отдельно.

Уровни линий X8, допустимые токи, развязка и авторизованный API стороннего модуля не установлены. GPIO 3,3 В к X8 или автомобильной сети не подключать. Нужен документированный совместимый интерфейс с подтверждением владельца, защитой и согласованием уровней. До подтверждения доступен DisabledAlarmAdapter. Использование официального GSM-модуля само по себе не даёт API. Нет подключений к стартеру, зажиганию или иммобилайзеру.

Общее семейство ESP32 позволяет использовать N16 без PSRAM, но смена Flash не доказывает совместимость исходного проекта. Для N4 нужна новая разметка и контроль размера. Наша сборка использует собственные слоты и ESP-IDF. На стенде сверить маркировку, питание и схему интерфейса, далее отдельно проверить статус, источник запуска, подтверждения и отказ при неизвестных показаниях, движении, открытом капоте и потере связи. До этого исполнительный канал отсутствует.

## Повторная проверка для ESP32-S3 N16R8, 0.2.0

Повторно сверены SHA-256 исходного ZIP и вызовы в файлах. Оценка статическая, сторонний скетч не собирался и не выполнялся. Прямой перенос в проект ESP-IDF исключён без адаптации.

| Файл и признак | Решение |
| --- | --- |
| platformio.ini 15–17, partitions.csv | Платформа esp32dev, Arduino и разметка 8 МиБ не подходят к esp32s3 с Flash 16 МиБ. Используется собственный загрузчик IDF и CSV S3. |
| SL_Data_ESP32.cpp 38, .h 59 | Прерывание Arduino CHANGE и функция IRAM_ATTR требуют проверки ISR, времени и размещения кода и данных во внутренней памяти. Работа при BLE, записи Flash и нагрузке модема не установлена. Драйвер не включён. |
| sl_data_esp32_test.ino 95–99 | GPIO25 отсутствует у S3, GPIO32–34 зарезервированы, исполнительные линии исключены. DS18B20 с OneWire и DallasTemperature не входит в эту сборку. Для климата используется BME280, для измерений ADS1115. |
| BLEDevice, BLEServer, esp_gap_ble_api, Preferences | Интерфейсы Arduino и Bluedroid не связаны напрямую с NimBLE. Применены отдельный GATT-сервис, авторизованное чтение и запись, NVS ESP-IDF. Совместимость с APK автора не заявляется. |
| ble_ota.h | У Arduino Update иной транспорт и разметка. У Nova собственная подпись, проверка платы и размера, контроль SHA-256, два слота и возврат при ошибке старта. |

Проверка фактических уровней, таймингов A91, совместимости конкретного блока и разрешений на использование стороннего кода остаётся отдельной задачей. Подключать выходы скетча к автомобилю запрещено.
