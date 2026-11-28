# Einstar Rockit (TX2): доступные данные и дашборд вкладки Scanner

Дата: 2026-11-28 (ночная офлайн-сессия). Статус: **офлайн-исследование**,
сканер не подключён; живая верификация — план на 2026-11-29 (чеклист §7).
Код приложения не менялся: отчёт + дизайн-макет `scanner_ui_mockup.html`.

---

## 0. Кратко (TL;DR)

1. **Читать** со сканера можно ~30 величин двумя независимыми путями:
   вендорный RW-протокол (USB bulk / TCP, ключи `Z*`, `read*`,
   `readDeviceState`) и read-only SSH (`/dev/hwmon/*`, thermal, power_supply,
   память/диск/процессы). Значительная часть телеметрии уже приходит в
   EXStar Hub силами вендорского плагина (`deviceExtraInfo` и т.п.).
2. **Писать** — около 40 команд вендорного протокола + SSH-запись конфигов
   самого сканера. Все осмысленные для нас команды разложены по ярусам
   (§4): ярус A — ежедневные (вентилятор, канал AP, индикация), B — конфиг
   с явного согласия, C — сервисные/диагностические, D — **запрещено**
   (factory-каналы, serial, страна/регуляторика, лазер/оптика, прошивка).
3. **Прошивка 1.71 расшифрована офлайн**: образ
   `tx2_1.71_K0001_20261102_200818_update_s.img` — вендоромодифицированный
   SquashFS v4 (gzip, 128K); первые блоки распакованы, извлечён `boot.img`
   (U-Boot FIT, подпись sha256,rsa2048): ядро **Linux 5.10.198-Shining3d-TX2**
   (#2 SMP, 02.11.2026 20:07 CST), DT `rockchip,rk3568-tx2`,
   модель **SHINING3D TX2 (Linux)**. Из DT/драйверов ядра подтверждены
   физические источники всей дашбордной телеметрии (§5.3): pwm-fan как
   cooling-device, thermal-зоны, топлив-гейдж **CW221X @i2c 0x40**,
   зарядник **BQ25700 @0x6b**, USB-C **RT1711 PD** (объясняет ключи
   `ZUSBTYPE`/`ZTYPECPOLAR`), 2× mono-камеры **IMX464** + color **IMX415**
   (объясняет `ZSENSOR0/1MONOTEMP`/`ZSENSORCOLORTEMP`), gpio-кнопки,
   LED-class, vendor-patched `spidev` для IMU.
4. **rootfs офлайн не читается**: область после boot.img — высокая энтропия
   без сигнатур ext4/cpio (запись без сжатия/без zlib-заголовков), что
   согласуется с вендорным шифрованием + `.sign`-комплектом. Это не блокер:
   поверхность устройства уже известна по живым SSH-сессиям (артефакты
   2026-11-19/21), а гейтинг версий делаем по sha256 `/shining3d/app_tx2`.
5. Дизайн-макет вкладки **Scanner** готов: `scanner_ui_mockup.html` —
   тёмная тема manager.c 1:1 (токены, KPI-плитки 96px, module-карточки,
   журнал #151515), симуляция живых данных. После одобрения переносится
   в `src/manager.c` (страница PAGE_SC сейчас — dashed empty-state).

---

## 1. Источники и методология

| Источник | Что дали |
|---|---|
| `artifacts/research-scanner-module-2026-11-19.md` | базовый реестр RW-команд (проверен живьем частично), политика, Tier-фичи |
| `artifacts/research-wifi-2026-11-19.md` | AP/STA-архитектура, порты, `/tmp/sk_app_tx_wificm`, инцидент с ch153 |
| `artifacts/research-fan-2026-11-19.md`, `research-fan-patch-re-2026-11-21.md` | `/dev/hwmon/*`, gate `app_tx2`, baseline (pwm1=102, 5700 RPM, 33.75 °C), `/tmp/exstar_fan.*` |
| `docs/research/scanner-hub-module.md` | каноническая матрица фич Scanner-вкладки |
| `TX2Plugin.2.4.1.dll` (1 193 968 B, из `C:\Program Files\Shining3d\EXStar Hub\syncservice\device\`) | строки команд: полный реестр ключей текущей версии плагина (§3, §4, приложение A) |
| `artifacts/firmware-backup/new-2.1.0-10/tx2_1.71_K0001_20261102_200818_update_s.img` | формат образа, boot.img, ядро+DTB (§5) |
| `artifacts/firmware-backup/new-2.1.0-10/tx5_FWPKG_H2_V1.1.2/*.tar.gz` | TX5/EinstarEZ — только как паттерн вендора (§5.4), **не** Rockit |
| `mutumbo/` | справочно (подход соавтора не заимствуем) |

Метод: извлечение ASCII/UTF-16 строк из DLL; офлайн-распаковка SquashFS по
собственному парсеру (в системе нет unsquashfs/7-Zip); скан магии boot.ext4;
чтение строк DTB/ядра из распакованного FIT.

---

## 2. Три плоскости доступа

| Плоскость | Транспорт | Что даёт | Политика |
|---|---|---|---|
| **A. Вендорный RW-протокол** | USB bulk (dwc3-гаджет, «CustomInfo»: `CMDDATA` → `REPLYDATA`/`RESULT`), TCP `9999`/`10000`, UDP `35656` (discovery) | вся телеметрия `Z*` и управление `RW*` — тот же канал, что у вендорского приложения | только документированные ключи KV; factory-raw-каналы запрещены |
| **B. SSH root** | `22`; Wi-Fi AP `192.168.42.3`, USB `192.168.40.3`; фабричный `root/sn3d` | hwmon/thermal/power_supply, память, диск, процессы, логи, конфиг-файлы устройства | чтение — свободно; запись только конфигов сканера и только с согласия; бинарники/flash — никогда |
| **C. Память EXStar Hub** | injected host (наш существующий механизм) | телеметрия, которую плагин уже получает: `deviceExtraInfo{temp,batteryPower,bCharge}`, `wifiQuality`, `curWifiChannel`, `rootDiskInfo`, статусы сканирования | memory-only, как все текущие моды |

Ни одна плоскость не требует патчей на диске устройства; все записи —
RAM или штатные конфиг-файлы сканера.

---

## 3. Что можно ЧИТАТЬ

### 3.1 Вендорный протокол (плоскость A)

Легенда статуса: ✅ — проверено живьем (2026-11-19/21); 🆕 — извлечено из
строк `TX2Plugin.2.4.1.dll` 28.11.2026, формат значения ждёт живой
верификации; 🔁 — было в известном наборе, в этом отчёте уточнена пара.

| Ключ | Смысл | Значение / формат | Статус |
|---|---|---|---|
| `ZCPUTEMP` | температура SoC (RK3568) | °C (baseline idle 33.75 по thermal_zone0) | ✅ |
| `ZGIRDERTEMP` | температура «портала»/проекторного узла (girder) | °C | ✅ |
| `ZSENSOR0MONOTEMP` `ZSENSOR1MONOTEMP` | температуры двух mono-камер | °C; в ядре драйверы `imx464`, dphy0/1 | 🆕 |
| `ZSENSORCOLORTEMP` | температура color-камеры | °C; в ядре `imx415` | 🆕 |
| `ZBATTERYVTG` | напряжение батареи | мВ | ✅ |
| `ZBATTERYCUR` | ток батареи | мА, знак = charge/discharge (уточнить) | ✅ |
| `ZBATTERYSTATUS` | статус батареи | enum (уточнить) | 🆕 |
| `ZCHGSTATUS` | статус зарядки | enum (не зарядник/CC/CV/done?) | 🆕 |
| `ZPOWERSIZE` | ёмкость/«сайз» батареи | Вт·ч или mAh (уточнить) | 🆕 |
| `BATTERYGAUGESTATUS` | живость гейджа | 0/1 или enum | ✅ |
| `RWFanActualSpeed` | фактические обороты | RPM (idle 5700) | ✅ |
| `threshold` | порог авто-вентилятора | °C или duty | ✅ |
| `FANBLOCKED` | залипание/блокировка вентилятора | 0/1 | ✅ |
| `WIFICHANNEL` | текущий канал AP | 36…161 (chanspec-таблица известна) | ✅ |
| `WIFIQUALITY` | качество линка | % | ✅ |
| `SEGIP1..SEGIP4` | IP-адреса устройства (AP/STA/USB/…) | 4 строки IPv4 | ✅ (назначение каждого — в чеклисте) |
| `ZCONNECTSTATUS` / `CONNECTFLAG` | статус соединения | enum | 🆕 |
| `ZUSBTYPE` | роль/тип USB (host/device, гаджет) | enum; согласуется с dwc3+RT1711 | 🆕 |
| `ZTYPECPOLAR` | полярность CC USB-C | 0/1/CC1/CC2; TCPM rt1711_set_cc | 🆕 |
| `WORKMODE` | режим работы устройства | enum (scan/idle/…?) | 🆕 |
| `readDeviceState` | битовые флаги состояния | MIPIERROR, FrameIDErrorCount, FirmwareUpgradeProgress… | ✅ |
| `CAMERAINITFLAG` `DDRINITFLAG` `SYNCTRIGGERFLAG` | флаги инициализации камеры/FPGA/синхры | 0/1 | ✅ |
| `MIPIERROR`, `FrameIDErrorCount` | ошибки MIPI-потока / счётчик рассинхрона кадров | int | ✅ |
| `readKeyStatus` | состояние кнопок | `BUTTON1STATE/2/3`, TIME, TICKCOUNT | ✅ |
| `read programVersion` | версия прошивки | «TX2 1.71…» | 🆕 |
| `read country code` | код страны | 2 буквы | 🆕 |
| `CameraGetExposure` `CameraGetGain` | текущие экспозиция/гейн | int | 🆕 |
| `readMaxMinExposureTime` `readMaxMinGain` `readMaxWidthHeight` | лимиты камеры | min/max | 🆕 |
| `read Max Min Period` (USB / Wi-Fi раздельно) | лимиты частоты кадров по интерфейсу | мкс/Гц | ✅ |
| `GetWiFiAdapterInfo` | Wi-Fi-адаптер ПК (логировался вендором) | строка | 🆕 |
| `readAll` / `SerialAll` | пакетный ответ всех полей | состав уточнить | ✅ (команды видны, парсинг — чеклист) |
| `ACCX/Y/Z`, `GYROX/Y/Z` | поток IMU (при включённом `RWIMUSwitch`) | float; ICM-42680 | 🔁 |

### 3.2 SSH (плоскость B) — проверенные и ожидаемые узлы

Проверено живьем ранее:

| Узел | Данные | Baseline |
|---|---|---|
| `/dev/hwmon/pwm1` | duty вентилятора (запись тоже) | 102 (idle) |
| `/dev/hwmon/fan1_input` | RPM | 5700 |
| `/sys/class/thermal/thermal_zone0/temp` | °C×1000 | 33.75 |
| `/tmp/exstar_fan.state`, `/tmp/exstar_fan.pid` | состояние нашего fan-демона | — |

Ожидаемое (подтверждено DT/драйверами ядра, имена уточнить в чеклисте):

- `power_supply` от гейджа **CW221X** (`cw2017`-семейство) и зарядника
  **BQ25700/BQ25703**: `voltage_now`, `current_now`, `charge_full`,
  `capacity`, `status`, `health`, `technology`;
  ядро также поддерживает SMB `bq20z65/bq20z75` — что именно «зашито» в
  батарею Rockit, покажет `ls /sys/class/power_supply/`.
- `iio`/hwmon-температуры камер и girder (через какие именно узлы
  app_tx2 берёт `Z*TEMP` — зафиксировать в чеклисте).
- стандартно: `meminfo`, `df /`, `uptime`, `ps` (verdict `app_tx2`),
  `/userdata/log/`, `/tmp/tx2_logs.tar.gz`, `ip addr`, состояние
  hostapd/wpa_supplicant, `/backup/country_code`, `/shining3d/*` версии.

### 3.3 Память EXStar Hub (плоскость C)

Уже потребляется приложением: `temp`, `batteryPower`, `bCharge`,
`powerSupplyFrequency`, `curWifiChannel`, `wifiQuality`, `rootDiskInfo*`,
порог диалога `batteryNotEnoughToScan*`. Для дашборда менеджера это
резервный источник (если приложение запущено, SSH-поллер может его
учитывать как «viewpoint из приложения»).

---

## 4. Что можно ПИСАТЬ (и надо ли)

Правила для всех записей: **read-modify-restore**, не писать во время
активного сканирования, откат = reboot (RAM-состояния) или восстановленный
бэкап (конфиги), serial/SSID/пароли не показывать и не логировать.

### Ярус A — ежедневные, безопасные

| Команда | Действие | Комментарий |
|---|---|---|
| `RWFanSpeed` | фиксированная скорость/сквозняк вентилятора | read-back `RWFanActualSpeed` |
| `threshold` (запись) | порог авто-режима | пара к read |
| `RWLEDControlType` | режим индикации (G/R/B значения) | per-session косметика |
| `writeScanIndication` `writeBatteryIndication` | индикация состояний (scan / battery) | семантику уточнить в чеклисте; per-session |
| `RWtrumpetVolmne` | громкость бузера | opt-in, не бесить |
| `SelectWIFIChannel` | канал AP | только whitelist 36..48/149..161 по локали; фабричные строки не трогаем |
| `APReboot` | перезапуск AP | Wi-Fi-инструментарий |
| SSH: shell-PID вентилятора (наш `--scanner-fan`) | RAM-контур | уже реализовано; gate по sha256 `app_tx2` |
| `writeCurrentTime` | синхронизация часов устройства | безвредно, полезно для логов |

### Ярус B — конфиг с явного согласия

| Команда | Действие | Ограничения |
|---|---|---|
| `RWAPControl(isSwitch)` | выключить/включить AP | предупреждение «потеряете Wi-Fi-соединение» |
| SSH-запись `/backup/wpa_supplicant.conf`, `static_ip` | STA-конфиг (домашняя сеть) | пароль хранится на устройстве — обязательен явный consent + видимая заметка; SSID/пароль не логировать |
| `RWWiredRndisIP` / `writeWiredIP` | статический IP USB-гаджета | конфликты с подсетью — валидировать |
| `RWIMUSwitch` | включить/выключить IMU-поток | потребитель (анти-флип) ещё не написан — только диагностика |
| `RWTrumpet` (тона) | бузер: завершение/перегрев | opt-in |
| SSH: `--scanner-wifi fix|rollback` | сужение chanlist (уже реализовано) | бэкап фабричной строки обязателен |

### Ярус C — сервисные/диагностические (с предупреждением, idle-only)

| Команда | Действие | Риск |
|---|---|---|
| `writeDeviceReboot` | перезагрузка устройства | только явная кнопка + подтверждение |
| `writeClearFPGADDRState` | сброс флага FPGA DDR | maintenance; показывать до/после `DDRINITFLAG` |
| `CameraSetExposure` `CameraSetGain` `RWCameraMode` `RWCameraTriggerRatio` `RWAutoExposureSwitch` `RWAutoWhiteBalanceSwitch` `RWOutputImageType` `RWGrabImageMode` `RWCropImageSwitch` `RWGaussianFilterWindow` `RWLineCompressSwitch` `RWLineGrayThr` `RWVariMark*` `RW qpValue` `write triggerMode/triggerNum` | параметры съёмки/алгоритмов | конфликтуют с вендорским приложением при живой сессии; только idle; полный возврат |
| `RWOffLineScanCtrl` | офлайн-режим сканирования | поведение не изучено; диагностика |

### Ярус D — ЗАПРЕЩЕНО (никогда, документировано, чтобы «не открывать»)

- `onePageIO write` (запись страниц памяти устройства),
  `WUSBBulkTransferTest`, `readCustomInfo`/`BulkCustomMsg` AIO-raw,
  `WUSBClientType` — factory-каналы.
- `RWSerial` (запись серийника) — PII/гарантия; serial нигде не показываем.
- `RWCountryCode` и любые обходы регуляторики.
- `RWLaserLuminance`, `RWLaserWorkMode`, `RWInfraredSwitch/Luminance/
  25LineLuminance/WorkMode`, `RWStrobeSwitch/Luminance`, скрытые
  workmode'ы (`ROI`, `LaserCalibrate`), `RWChargeOtpProtect` (battery/OTP
  железо, семантика неясна → в карантине) — калибровочная/оптическая
  территория вендора.
- Патчинг бинарников на диске устройства, запись flash, собственный
  firmware-update (`Firmware TCP/Bulk update` flow) — никогда.

---

## 5. Прошивка: что удалось извлечь офлайн

### 5.1 Формат `..._update_s.img` (TX2 1.71)

- SquashFS v4 (little endian, gzip, blocks=128K), **суперблок на месте**
  (magic `hsqs` читается), но **вендор выпилил per-block заголовки
  размера у data-блоков**: блоки идут впритык с офсета `0x60`;
  metadata-блоки заголовки сохранили (2-байтные LE, флаг `0x8000`=stored).
- Таблицы: `inode_table=0x0afb9133`, `dir_table=0x0afbb1da`,
  `bytes_used=0x0afbb2e7` (~176 MiB контента).
- Каталог (dir-table декодирован): 12 файлов — `boot.img(.sign)`,
  `rootfs.ext4(.sign)`, `update_pre(.sign)`, `update_initram(.sign)`,
  `update_after(.sign)`, `version(.sign)`.
- Inode-метаданные содержат списки размеров блоков; маркер `0x1020000`
  (16 908 288) — «stored»-экстент без заголовка zlib.
- Распаковка по таблице: первые 163 блока → логический поток 21 364 736 B
  = **U-Boot FIT** (`d0 0d fe ed`) → это `boot.img`; дальше два stored-
  экстента и далее ~174 MiB области высокой энтропии **без единой сигнатуры**
  (ни `ext4`-суперблока `EF53`, ни `hsqs`, ни `ustar`, ни gzip/LZ4) —
  rootfs.ext4 лежит в образе зашифрованным (FIT-конфигурация подписана
  `sha256,rsa2048`, рядом `.sign`-файлы, есть `rollback-index`).
  **Вывод: rootfs и update-скрипты офлайн без ключа не читаются**;
  ядро+DTB — читаются полностью.

### 5.2 Ядро и DT (извлечено, sha FIT'ом)

- `Linux version 5.10.198-Shining3d-TX2-V0001-gee744a2511c4`,
  `#2 SMP Mon Nov 2 20:07:58 CST 2026`, aarch64 (Cortex-A55), GCC 10.3.
- DT: `compatible = "rockchip,rk3568-tx2", "rockchip,rk3568"`,
  `model = "SHINING3D TX2 (Linux)"`; узлы `tx2-pins`,
  **`shining3d,sn-key`** (аппаратный ключ серийника — не трогать),
  `Shining3d-power`.
- Подтверждает всё, что видели по SSH: RK3568, Buildroot-стек, USB-гаджет.

### 5.3 Дашборд ⇄ железо (главная таблица отчёта)

| Метрика дашборда | Ключ протокола | Железо/драйвер в ядре 1.71 |
|---|---|---|
| Температура SoC | `ZCPUTEMP` | thermal-zones (cpu-thermal); Rockchip thermal governor с PID-строками (`err_integral`, `p=`) — вендорский троттлинг |
| Вентилятор RPM/duty | `RWFanActualSpeed`/`RWFanSpeed`, `/dev/hwmon/pwm1`, `fan1_input` | `pwm-fan` зарегистрирован **как cooling device**; PWM-контроллеры `fdd700xx`, `fe6e00xx`, `fe6f0000` |
| Температура girder/проектора | `ZGIRDERTEMP` | i2c/hwmon-датчик (узел уточнить в чеклисте) |
| Темп. mono-камер ×2 | `ZSENSOR0/1MONOTEMP` | `imx464`-драйвер + `csi2-dphy0/1` |
| Темп. color-камеры | `ZSENSORCOLORTEMP` | `imx415` + `csi2-dphy2` |
| Батарея V/I/%/health | `ZBATTERYVTG/CUR/STATUS`, `BATTERYGAUGESTATUS` | fuel gauge **CW221X** (`cw221X_battery@40`, cw2017-драйвер: voltage/current/capacity/charge_counter/health) |
| Зарядка | `ZCHGSTATUS`, `ZPOWERSIZE` | charger **BQ25700_1@6b** (bq25703), + SMB bq20z65/z75 поддержка |
| USB-C подключение/полярность | `ZUSBTYPE`, `ZTYPECPOLAR` | **RT1711/RT1715 Type-C PD** (`rt1711_typec@4e`, `set_cc`) + `dwc3` gadget (USB-сеть 192.168.40.3) |
| Кнопки | `readKeyStatus`/`BUTTON*STATE` | `gpio-keys` (input0) |
| Индикация | `RWLEDControlType` | led-class + `leds-gpio`/`leds_pwm`/`led-class-flash` |
| IMU | `RWIMUSwitch`, `ACC*/GYRO*` | кастомный `spidev_imu_*` (патченный вендором spidev; `/dev/spidev_imu_misc`, ICM-42680) |
| Диск | `rootDiskInfo` (hub) / `df` (SSH) | `sdhci@fe310000` (eMMC) |
| Wi-Fi AP | `WIFICHANNEL`/`WIFIQUALITY` | `wireless-wlan`; вендорный `wifi-monitor-apchan.sh` гонит quality/chanspec в `app_tx2` через юникс-сокет `/tmp/sk_app_tx_wificm` — т.е. качество канала считает сам девайс |
| Камера-стрим ошибки | `MIPIERROR`, `FrameIDErrorCount`, `SYNCTRIGGERFLAG` | MIPI-CSI pipeline |

- Подтверждает: PID-подобный thermal-governor компилируется в ядре —
  есть шанс, что «родная» кривая вентилятора тоже сидит в ядре, а не
  только в `app_tx2` (проверить trip'ы `thermal_zone*/` в чеклисте).

### 5.4 TX5 FWPKG — справочно, НЕ Rockit

`tx5_FWPKG_H2_V1.1.2` = 6 пакетов: MCU `TX5_MCU_app_V17_H1.bin`
(IAP AS5), AV 1.1.2, **FSV 0.0.6 (`product=EinstarEZ`)**, FV 2.0.4,
KV 0.0.2, UV 0.0.1. SoC TX5 — **SStar** (LED-управление
`/sys/class/sstar/pwm/...`), не RK3568. Ценность только как паттерн:
тот же стиль управления через юникс-сокет (`/tmp/sk_app_tx_wificm`,
socat), watchdog'и `monitor.sh`/`app_boot_guard.sh`, USB gadget
`0x3267:0x2005` (Rockchip VID), `dnsmasq` для AP/USB. **Известить в
дизайне/реализации, что скрипты TX5 ≠ TX2.**

### 5.5 Что нового дали строки TX2Plugin 2.4.1 (к артефакту 19.11)

К уже известному набору добавились/уточнились: `ZSENSOR*TEMP` (3 датчика
камер), `ZBATTERYSTATUS`/`ZCHGSTATUS`/`ZPOWERSIZE`, `ZCONNECTSTATUS`,
`ZUSBTYPE`/`ZTYPECPOLAR`, `WORKMODE`, `SENSORID`, `writeCurrentTime`,
`writeDeviceReboot`, `writeClearFPGADDRState`, семейство camera-параметров
(exposure/gain/auto-WB/crop/gaussian/line-gray/qp), `RWGrabImageMode`,
`RWOffLineScanCtrl`, `RWChargeOtpProtect`, `RWWiredRndisIP`,
`RWColorCameraRGBChannel`. Полный сырой список — приложение A.

---

## 6. Модель данных дашборда Scanner (как это ложится в UI)

Макет: **`scanner_ui_mockup.html`** (корень репозитория). Окно, токены и
идиомы — из `src/manager.c` (цвета C_* 1690–1712, шрифты 5997–6007,
геометрия SB_W/KPI_*/GRID_TOP/FOOT2_H, dashed empty-state, KPI shimmer,
LED-halo, журнал `#151515/#2a2a2a/#c9c9c9/#5f5f5f`, Consolas).

Структура (сверху вниз):

1. **Шапка** (78px, как вся шапка приложения) — чипы: `app 2.1.0-10`
   (LED по версии), `4 / 8 active`, `Ready/Polling`.
2. **KPI-ряд, 3 плитки (96px)** — переопределение текущих SCANNER-плиток:
   - `SCANNER · LINK` —big `82 %` (WIFIQUALITY) + градиентный bar; sub:
     `Wi-Fi AP · 192.168.42.3` (или `USB · 192.168.40.3`, или «не найден»);
   - `THERMAL · CORE` — big `41.2 °C` (ZCPUTEMP), sub с LED-тоном
     (OK <60, WARN 60..70, ERR >70): girder + максимум сенсоров;
   - `POWER` (shimmer) — big `86 %`, sub `11.32 V · −1.94 A · discharging`.
3. **Seclabel `DEVICE TELEMETRY`** + hairline, grid карточек 2 колонки
   (идиомы module-карточек: заголовок + тег-чип источника, описание,
   переключатели/пиллы/слайдеры, ON/OFF caps, градиентная полоска слева
   у «включённых»):
   - **Thermal map** [vendor rw] — строки SoC/girder/mono1/mono2/color с
     рельс-барами (шкала 0–80 °C) и значениями;
   - **Fan** [ssh · rw] — RPM крупно, режим-пиллы AUTO/FIXED/OFF, duty-
     слайдер, пороги start/full, alert FANBLOCKED (красный пульс),
     подвал «gate app_tx2 · rollback=reboot»;
   - **Battery** [vendor rw] — V/A/%, бар заряда, статус заряда, гейдж OK;
   - **Network · AP** [ssh] — канал+quality, IP-таблица (AP/USB/STA),
     switch AP, кнопки `AP restart` / `Channels 36–48`, подсказка про
     whitelist и бэкап;
   - **Device** [vendor rw] — FW/kernel, uptime, eMMC free-бар, work mode,
     USB-C (role/CC), кнопки +/−/PWR, флаги DDR/MIPI/FrameErr;
   - **Expert / optics** [vendor rw] — свёрнут, OFF; внутри — сервисные
     camera/laser-пиллы неактивны («vendor session / idle only»).
4. **Журнал** (band 82px, #151515): таймстемп+событие, Consolas; пишет
   подключения, переключения режимов, алерты, результаты записей.

Состояния: не подключен → существующий dashed empty-state (он уже
реализован как текущая страница Scanner); подключен без SSH → карточки
серых с тегом `unreachable`; все числа в макете симулированы random-walk'ом
(1 с тик, журнал, FANBLOCKED-событие ~раз в 40 с, интерактивные
переключатели пишут в журнал).

Обновление: 1 Гц (пуш вендорной телеметрии из hub-памяти / SSH-поллинг),
события — асинхронно; на странице — индикатор опроса в чипе `Polling`.

---

## 7. Живой чеклист 2026-11-29 (расширение §E артефакта 19.11)

1. Форматы ответов `readAll`/`SerialAll`: снять полный пакет (парсинг
   полей Z*: единицы, знаки; **serial вырезать из дампов немедленно**).
2. `ZSENSOR*TEMP`/`ZBATTERYSTATUS`/`ZCHGSTATUS`/`ZPOWERSIZE`/`ZUSBTYPE`/
   `ZTYPECPOLAR`/`WORKMODE`: запросить поштучно, зафиксировать словари.
3. `ls /sys/class/power_supply/` + `uevent` каждого (CW221X vs BQ25700,
   имена узлов); `ls /sys/class/thermal/thermal_zone*/` + trips
   (есть ли вендорский trip на fan — см. §5.3); листинг `/dev/hwmon/`
   полностью.
4. `SEGIP1..4`: какой индекс какому интерфейсу соответствует.
5. TCP 9999: принимает ли второй клиент, формат handshake/KV; если нет —
   единственный источник = память приложения (плоскость C).
6. UDP 35656 discovery: широковещательный ответ устройства (полезно для
   автопоиска в дашборде).
7. Поведение `FANBLOCKED` (заклинить пальцем? — нет: безопасно проверить
   только фиксацией через `RWFanSpeed=0` и read-back).
8. `writeCurrentTime` — эффект (`date` на устройстве).
9. Кнопки: latency `readKeyStatus` на +/- (для будущего remap).
10. sha256 `/shining3d/app_tx2` + версия вендорского плагина на PC —
    зафиксировать как гейт fan-модов и протокола.
11. Какие из полей реально показывает штатный UI hub'а (battery/temp/disk)
    — чтобы не дублировать и выбрать объём (карточка hub vs страница
    менеджера).
12. Нетворк-снапшот во время Wi-Fi-скана: порты данных (для моста STA).

---

## 8. Политика (без изменений, повторение обязательного)

- PC: только память/инъекции; устройство: вендорный протокол + read-only
  SSH; запись на диск устройства — только его же конфиги и только с
  согласия; RAM-моды с откатом reboot'ом; никогда — бинарники, flash,
  firmware, factory-raw каналы, регуляторика, serial/PII.
- Каждая запись: read-modify-restore + строка в журнал + отражение в UI.

## 9. Открытые вопросы

- Точные единицы/шкалы новых Z*-ключей (мВ? 0.1 °C?).
- `RWChargeOtpProtect` — почему «charge» рядом с OTP: не трогать до
  расшифровки семантики.
- Есть ли у `app_tx2` внутренний HTTP status (mutumbo упоминал status.cgi
  на TX2?) — проверить `netstat -tlnp` в чеклисте.
- Дашборд в менеджере (SSH) или карточкой в hub (память) — решение после
  живой проверки, что уже показывает штатный UI.

---

## Приложение A. Сырой реестр ключей TX2Plugin.2.4.1.dll

Извлечено из строк (ASCII+UTF-16) 28.11.2026; сгруппировано.

- **Чтение телеметрии**: ZCPUTEMP, ZGIRDERTEMP, ZSENSOR0MONOTEMP,
  ZSENSOR1MONOTEMP, ZSENSORCOLORTEMP, ZBATTERYCUR, ZBATTERYVTG,
  ZBATTERYSTATUS, ZCHGSTATUS, ZPOWERSIZE, BATTERYGAUGESTATUS,
  ZCONNECTSTATUS, ZUSBTYPE, ZTYPECPOLAR, WIFIQUALITY, WIFICHANNEL,
  AP-ENABLED, SEGIP1..4, WORKMODE, SENSORID, MIPIERROR, CAMERAINITFLAG,
  DDRINITFLAG, SYNCTRIGGERFLAG, CONNECTFLAG, FrameIDErrorCount,
  STROBESWITCH, STROBETYPE, QPVALUE, FANBLOCKED, FirmwareUpgradeProgress,
  readDeviceState, readKeyStatus, readAll, SerialAll, readCustomInfo,
  read programVersion, read country code, GetWiFiAdapterInfo,
  CameraGetExposure, CameraGetGain, readMaxMinExposureTime,
  readMaxMinGain, readMaxMinPeriod, readMaxWidthHeight,
  read CameraTriggerRatio, read triggerMode and triggerNum, threshold.
- **Управление**: RWFanSpeed, RWFanActualSpeed, RWLEDControlType,
  RWTrumpet, RWtrumpetVolmne, RWAPControl, APReboot, SelectWIFIChannel,
  RWWiredRndisIP, writeWiredIP, writeCurrentTime, writeDeviceReboot,
  writeScanIndication, writeBatteryIndication, writeClearFPGADDRState,
  RWIMUSwitch, write triggerMode/triggerNum.
- **Камера/алгоритмы**: RWCameraMode, RWCameraTriggerRatio,
  RWAutoExposureSwitch, RWAutoWhiteBalanceSwitch, RWColorCameraRGBChannel,
  RWCropImageSwitch, RWGaussianFilterWindow, RWGrabImageMode,
  RWLineCompressSwitch, RWLineGrayThr, RWOutputImageType,
  RWRightAngleSideOptimizeEnable, RWVariMarkMaxWidth/MinWidth,
  RW qpValue, CameraSetExposure, CameraSetGain, RWOffLineScanCtrl,
  LANDMARKPOINT*, EXTRACTLINEGRAY* (параметры алгоритмов).
- **Оптика/сервис (D-ярус)**: RWLaserLuminance/WorkMode, RWInfraredSwitch/
  Luminance/25LineLuminance/WorkMode, RWStrobeSwitch/Luminance,
  RWChargeOtpProtect.
- **Запрещёнка**: RWSerial, RWCountryCode, onePageIO, WUSBBulkTransferTest,
  BulkCustomMsg AIO, WUSBClientType.
- **Протокол**: CMDDATA/REPLYDATA/RESULT; «read/write Bulk CustomInfo»,
  «Firmware TCP update progress=», «Firmware Data Send By Bulk endpoint».

## Приложение B. Артефакты офлайн-разбора (temp)

- Скрипты парсинга: `%TEMP%\opencode\sq_*.py`, `fw_scan1.py`,
  `fw_boot.py`, `fw_dtb.py`, `dll_keys*.py`.
- Извлечённый `boot.img` (21 364 736 B):
  `%TEMP%\opencode\tx2fw\boot.img`.
- Списки строк DLL: `%TEMP%\opencode\dll_keys.out`, `dll_keys2.out`.
- Разбор DT: `%TEMP%\opencode\fw_dtb.out`.
- Эти файлы — вне репозитория; при необходимости зафиксировать их в
  `artifacts/` после живой-сессии.

---

## 10. Живая верификация 2026-11-28 (USB, только чтение)

Сканер подключён по USB. Все проверки — **только чтение** + один
ограниченный thermal-тест CPU с тройной страховкой (циклы самиликвидируются
по лимиту итераций, kill по pid-файлу, автоаборт мониторинга при 60 °C;
пик — 48.9 °C при trips 75/85/115). Никаких RW-записей, изменений
AP/времени/прошивки; serial и SSID не вынесены. Устройство оставлено в
исходном состоянии (app_tx2 PID 4007 жив, fan 102/5715, /tmp чист).

### 10.1 Канал

- USB: композит **VID_2207:PID_2001** — `MI_00` NCM (usb0, 192.168.40.3),
  `MI_02` WinUSB **«EinstarRockit»** (device-эндпоинты functionfs
  `/dev/usb-ffs/tx2` ep0–ep4 — канал вендорского плагина), `MI_03` HID
  (`/dev/hidg0`).
- SSH `root@192.168.40.3` (фабричный пароль) работает; ядро на устройстве
  **байт-в-байт** совпало с извлечённым офлайн из `update_s.img`
  (5.10.198-Shining3d-TX2 #2 SMP 02.11.2026) — офлайн-разбор подтверждён.
- Локальный бэкап `new-2.1.0-10/tx2_1.71..._update_s.img` == образ
  `/userdata/update_s.img` на устройстве (sha256 610c6fad… совпал) —
  анализировали ровно установленную сборку; update-лог подтверждает
  установку 18.11 (`verify boot_b ok!`; рядом строка `check product name
  failed!` — особенность pre-скрипта, не помешавшая обновлению).
- Порты: 22 sshd, 23 telnetd, 53 dnsmasq, 9999/10000/33353 — последние три
  принадлежат `app_tx2`. TCP-порты **без greeting** (request-driven);
  пассивные пробы (connect → listen 2.5 s → close) безвредны: в логе только
  `hal/tcp cmd recv error` от закрытых сокетов.
- AP активен: **ch40 (5200 MHz, ширина 80 МГц)**, `chanlist=36,40,44,48` —
  устройство уже в «безопасной» полосе; `/tmp/wifi_monitor_apchan.log`
  считает quality из active/busy/tx/rx-времени канала (сейчас 83–94).

### 10.2 Формат телеметрии подтверждён (главное)

`/userdata/logd/tx2.log` (25 МБ, DEBUG) раз в минуту пишет:

```
dev stat cpu_temp:35, snr0_temp:36, snr1_temp:37, snr2_temp:0, girder_temp:30
dev stat prsent:1, soc:87, bat_cur:2, bat_vtg:4092, chg_sta:0
typec_polar:0, usb_type:0, wifi_chn:1, wifi_quality:94
```

Соответствие ключам DLL: `ZCPUTEMP`↔cpu_temp (°C, int), `ZGIRDERTEMP`↔
girder_temp, `ZSENSOR0/1MONOTEMP`↔snr0/1_temp, `ZSENSORCOLORTEMP`↔snr2_temp
(0 — третий сенсор неактивен), `ZBATTERYCUR`↔bat_cur (мА), `ZBATTERYVTG`↔
bat_vtg (мВ), `ZCHGSTATUS`↔chg_sta, заряд в %↔soc. `wifi_chn` — **внутренний
индекс**, не номер канала (AP при этом на 40). Системные источники
SSH-обхода сходятся с логом: `thermal_zone0` 35.0 °C (soc-thermal),
гейдж `SQ52205-0`, `fan1_input` 5745, `pwm1` 102.

Вендорский wire-протокол — **числовые команды** (`recv cmd:0x[09]` —
64 498 шт., heartbeat; `0x20/21/22` prev/frame; FPGA-слова `MONO_LED_ON`,
`TRIG_ON`, `LASER_WKMD`, `ROI_ON`, `RESOLUTION`, `IMU_WKMD`, …); строковых
Z*/RW*-ключей в device-прошивке нет — это PC-слой DLL.

### 10.3 Аппаратные поправки к §5.3 (живьём vs офлайн-строки DT)

| Офлайн-гадание | Живьём |
|---|---|
| fuel gauge CW221X | **SQ52205** @i2c-1 0x40 (`SQ52205-0`, плюс `SQ52205_uboot`) |
| charger BQ25700 | **bq25703** @i2c-2 0x6b (`bq25700-charger_0` — имя драйвера) |
| USB-C RT1711 | **rt1715** @i2c-2 0x4e |
| камеры IMX464×2 + IMX415 | **ox05b (OV05B, global shutter)** @i2c-5 0x10 + **FPGA oc02c** @i2c-4 0x30 + SC233 (iq-файлы `/backup/*TongJu_CHT842-MD.json`) |
| — | LED-драйвер **ams TCS452x** @i2c-0 0x1c; PMIC RK809; кнопки `rk805 pwrkey` + `adc-keys` + `gpio-keys` (event2 читает app_tx2) |
| узел `Shining3d-power` | подтверждён как **фиктивный** power_supply (`MODEL_NAME="Test battery"`, serial = строка ядра) — показания игнорируем, берём `SQ52205-0` |

### 10.4 Вентилятор: управление в ЯДРЕ, не в app_tx2 (важно для fan-мода)

- `thermal_zone0`: `policy=power_allocator`, `sustainable_power=905 mW`,
  PID `k_po=92 k_pu=185 k_i=10 k_d=0`; trips **75 °C passive / 85 °C
  passive / 115 °C critical**; cooling-связки: `pwm-fan` (cdev0, вес 1024)
  + cpufreq + devfreq.
- Thermal-тест (4 nice-цикла ≤40 c, автоаборт 60 °C): SoC 35→**48.9 °C**
  (до trips далеко); `pwm1` 102→**204 на ~44 °C → 255 на ~45 °C** (шагами
  по ~2 c); RPM 5745→**~14 150**; после остановки burn pwm вернулся к 102
  за ~4 c (гистерезис вниз к ~38 °C), температура к 36 °C за ~25 c.
  Final health: 0 runaway-циклов, /tmp чист, app_tx2 PID тот же. Вывод:
  вендорский контур **не ленивый** — узкие ступени ~44/45 °C → 204/255.
- Кто крутит: `app_tx2` держит строки `/dev/hwmon/pwm1` + `/dev/hwmon/
  fan1_input` (тоже пишет кулер), И ядро binding'ит `pwm-fan` как
  cooling_device0 thermal_zone0. Вентилятор сам отреагировал на чистый
  CPU-burn → активный thermal-луп (ядро и/или тред app_tx2) пишет pwm1
  постоянно. Значит наш `echo > /dev/hwmon/pwm1` **перехватывает гонку**,
  а не свободный канал: чтобы удержать duty, надо либо сменить
  `thermal_zone0/policy` (user_space/step_wise) и писать через cdev, либо
  перезаписывать pwm1 чаще вендорского тика, либо ограничиваться чтением
  (всё RAM, откат=reboot).
- Базовая линия idle: 35–37 °C → duty 102/255 ≈ 40 %, 5715–5760 RPM;
  потолок ~14 200 RPM при 255. Шкала pwm1: 0–255.

### 10.5 Остальное

- Память: RAM 3.4 GiB (available 3.0); eMMC 31.3 GB (C9A551): root
  972 MB (38 % занято), `/userdata` 27 GB (1 %), `/backup` 125 MB.
- Батарея: 89 %, 4.092 В idle (2 мА). Исторические выборки лога: во
  время скана ток 1.0–1.5 A, просадка до 3.34 В на 11 % — алерт
  «просадка под нагрузкой» дашборду действительно нужен.
- `app_tx2`: 311 552 B, sha256 `6ff8c9e5…` (гейт fan-модов зафиксирован);
  открытые fd: `/dev/i2c-2,3,4`, `/dev/spidev_imu_misc` — IMU-путь
  подтверждён на уровне драйверных хэндлов.
- Логи для «log collector»: `/userdata/logd/tx2.log` (25 МБ),
  `/tmp/wifi_monitor_apchan.log` (473 КБ); `tx2_logs.tar.gz` нет.
- В логе есть вся дневная история dev-stat (месяцы, RTC до NTP врёт) —
  готовый источник калибровки порогов дашборда.

### 10.6 Что намеренно НЕ делал

Ни одной RW-команды/записи в sysfs, ни переключения канала/AP/времени,
ни reboot, ничего laser/optics, ничего на 9999/10000/33353 кроме двух
пассивных слушаний. `SerialNum.txt` не читал. Сканер — в исходном
состоянии.
