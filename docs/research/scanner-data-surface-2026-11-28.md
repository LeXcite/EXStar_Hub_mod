# Einstar Rockit (TX2): available data and the dashboard of the Scanner tab

Date: 2026-11-28 (overnight offline session). Status: **offline research**,
the scanner is not connected; live verification is planned for 2026-11-29 (checklist §7).
No application code was changed: a report + design mockup `scanner_ui_mockup.html`.

---

## 0. Summary (TL;DR)

1. **Reading** from the scanner: about 30 values over two independent paths -
   the vendor RW protocol (USB bulk / TCP, keys `Z*`, `read*`,
   `readDeviceState`) and read-only SSH (`/dev/hwmon/*`, thermal, power_supply,
   memory/disk/processes). A large part of the telemetry already reaches
   EXStar Hub through the vendor plugin itself (`deviceExtraInfo` and the like).
2. **Writing** - about 40 commands of the vendor protocol + SSH writes to the
   scanner's own config files. Every command that is meaningful to us is sorted
   into tiers (§4): tier A - everyday (fan, AP channel, indicators), B - config
   from explicit consent, C - service/diagnostic, D - **forbidden**
   (factory channels, serial, country/regulatory, laser/optics, firmware).
3. **Firmware 1.71 decoded offline**: the image
   `tx2_1.71_K0001_20261102_200818_update_s.img` is a vendor-modified
   SquashFS v4 (gzip, 128K); the first blocks unpack, `boot.img` extracted
   (U-Boot FIT, sha256,rsa2048 signature): kernel **Linux 5.10.198-Shining3d-TX2**
   (#2 SMP, 02.11.2026 20:07 CST), DT `rockchip,rk3568-tx2`,
   model **SHINING3D TX2 (Linux)**. The DT/kernel drivers confirm the physical
   sources of all dashboard telemetry (§5.3): pwm-fan as a cooling-device,
   thermal zones, fuel gauge **CW221X @i2c 0x40**, charger **BQ25700 @0x6b**,
   USB-C **RT1711 PD** (explains the keys `ZUSBTYPE`/`ZTYPECPOLAR`), 2× mono
   cameras **IMX464** + color **IMX415** (explains
   `ZSENSOR0/1MONOTEMP`/`ZSENSORCOLORTEMP`), gpio buttons, LED-class,
   vendor-patched `spidev` for the IMU.
4. **the rootfs does not read offline**: the area after boot.img is high
   entropy with no ext4/cpio signatures (stored uncompressed, no zlib headers),
   which fits vendor encryption plus a `.sign` set. This is not a blocker: the
   device surface is already known from live SSH sessions (the artifacts
   2026-11-19/21), and version gating is done on sha256 of `/shining3d/app_tx2`.
5. The design mockup of the **Scanner** tab is ready: `scanner_ui_mockup.html` -
   the manager.c dark theme 1:1 (tokens, 96px KPI tiles, module cards,
   the #151515 log), simulated live data. After approval it moves into
   `src/manager.c` (the PAGE_SC page is currently a dashed empty-state).

---

## 1. Sources and methodology

| Source | What it gave |
|---|---|
| `artifacts/research-scanner-module-2026-11-19.md` | the base register of RW commands (partly verified live), policy, Tier features |
| `artifacts/research-wifi-2026-11-19.md` | AP/STA architecture, ports, `/tmp/sk_app_tx_wificm`, the ch153 incident |
| `artifacts/research-fan-2026-11-19.md`, `research-fan-patch-re-2026-11-21.md` | `/dev/hwmon/*`, the `app_tx2` gate, baseline (pwm1=102, 5700 RPM, 33.75 °C), `/tmp/exstar_fan.*` |
| `docs/research/scanner-hub-module.md` | the canonical feature matrix of the Scanner tab |
| `TX2Plugin.2.4.1.dll` (1 193 968 B, from `C:\Program Files\Shining3d\EXStar Hub\syncservice\device\`) | command strings: the full key register of the plugin's current version (§3, §4, appendix A) |
| `artifacts/firmware-backup/new-2.1.0-10/tx2_1.71_K0001_20261102_200818_update_s.img` | image format, boot.img, kernel + DTB (§5) |
| `artifacts/firmware-backup/new-2.1.0-10/tx5_FWPKG_H2_V1.1.2/*.tar.gz` | TX5/EinstarEZ - only as a vendor pattern (§5.4), **not** Rockit |
| the collaborator's patchset (private, not in this repository) | reference only (we do not borrow the collaborator's approach) |

Method: extracting ASCII/UTF-16 strings from the DLL; offline SquashFS unpacking
with our own parser (the system has no unsquashfs/7-Zip); a magic scan for
boot.ext4; reading DTB/kernel strings out of the unpacked FIT.

---

## 2. Three access planes

| Plane | Transport | What it gives | Policy |
|---|---|---|---|
| **A. Vendor RW protocol** | USB bulk (dwc3 gadget, "CustomInfo": `CMDDATA` → `REPLYDATA`/`RESULT`), TCP `9999`/`10000`, UDP `35656` (discovery) | all `Z*` telemetry and `RW*` control - the same channel the vendor app uses | documented KV keys only; factory-raw channels forbidden |
| **B. SSH root** | `22`; Wi-Fi AP `192.168.42.3`, USB `192.168.40.3`; factory `root/sn3d` | hwmon/thermal/power_supply, memory, disk, processes, logs, the device's config files | reading - freely; writes only to the scanner's configs and only with consent; binaries/flash - never |
| **C. EXStar Hub memory** | injected host (our existing mechanism) | telemetry the plugin already receives: `deviceExtraInfo{temp,batteryPower,bCharge}`, `wifiQuality`, `curWifiChannel`, `rootDiskInfo`, scan statuses | memory-only, like all current mods |

No plane needs patches on the device's disk; every write is either
RAM or one of the scanner's own stock config files.

---

## 3. What can be READ

### 3.1 The vendor protocol (plane A)

Status legend: ✅ - verified live (2026-11-19/21); 🆕 - extracted from
`TX2Plugin.2.4.1.dll` strings on 28.11.2026, the value format awaits live
verification; 🔁 - already in the known set, this report pins down a pair.

| Key | Meaning | Value / format | Status |
|---|---|---|---|
| `ZCPUTEMP` | SoC temperature (RK3568) | °C (baseline idle 33.75 per thermal_zone0) | ✅ |
| `ZGIRDERTEMP` | temperature of the "portal"/projector unit (girder) | °C | ✅ |
| `ZSENSOR0MONOTEMP` `ZSENSOR1MONOTEMP` | temperatures of the two mono cameras | °C; in the kernel the `imx464` drivers, dphy0/1 | 🆕 |
| `ZSENSORCOLORTEMP` | color camera temperature | °C; in the kernel `imx415` | 🆕 |
| `ZBATTERYVTG` | battery voltage | mV | ✅ |
| `ZBATTERYCUR` | battery current | mA, sign = charge/discharge (to be confirmed) | ✅ |
| `ZBATTERYSTATUS` | battery status | enum (to be confirmed) | 🆕 |
| `ZCHGSTATUS` | charging status | enum (no charger/CC/CV/done?) | 🆕 |
| `ZPOWERSIZE` | battery capacity/"size" | Wh or mAh (to be confirmed) | 🆕 |
| `BATTERYGAUGESTATUS` | gauge liveness | 0/1 or enum | ✅ |
| `RWFanActualSpeed` | actual rpm | RPM (idle 5700) | ✅ |
| `threshold` | auto-fan threshold | °C or duty | ✅ |
| `FANBLOCKED` | fan jam/blocking | 0/1 | ✅ |
| `WIFICHANNEL` | current AP channel | 36…161 (the chanspec table is known) | ✅ |
| `WIFIQUALITY` | link quality | % | ✅ |
| `SEGIP1..SEGIP4` | device IP addresses (AP/STA/USB/…) | 4 IPv4 strings | ✅ (each one's role - in the checklist) |
| `ZCONNECTSTATUS` / `CONNECTFLAG` | connection status | enum | 🆕 |
| `ZUSBTYPE` | USB role/type (host/device, gadget) | enum; consistent with dwc3+RT1711 | 🆕 |
| `ZTYPECPOLAR` | USB-C CC polarity | 0/1/CC1/CC2; TCPM rt1711_set_cc | 🆕 |
| `WORKMODE` | device work mode | enum (scan/idle/…?) | 🆕 |
| `readDeviceState` | state bit flags | MIPIERROR, FrameIDErrorCount, FirmwareUpgradeProgress… | ✅ |
| `CAMERAINITFLAG` `DDRINITFLAG` `SYNCTRIGGERFLAG` | camera/FPGA/sync init flags | 0/1 | ✅ |
| `MIPIERROR`, `FrameIDErrorCount` | MIPI stream errors / frame desync counter | int | ✅ |
| `readKeyStatus` | button state | `BUTTON1STATE/2/3`, TIME, TICKCOUNT | ✅ |
| `read programVersion` | firmware version | "TX2 1.71…" | 🆕 |
| `read country code` | country code | 2 letters | 🆕 |
| `CameraGetExposure` `CameraGetGain` | current exposure/gain | int | 🆕 |
| `readMaxMinExposureTime` `readMaxMinGain` `readMaxWidthHeight` | camera limits | min/max | 🆕 |
| `read Max Min Period` (USB / Wi-Fi separately) | frame rate limits per interface | µs/Hz | ✅ |
| `GetWiFiAdapterInfo` | the PC's Wi-Fi adapter (the vendor logged it) | string | 🆕 |
| `readAll` / `SerialAll` | batched answer with all fields | composition to be confirmed | ✅ (the commands are visible, parsing - in the checklist) |
| `ACCX/Y/Z`, `GYROX/Y/Z` | IMU stream (with `RWIMUSwitch` on) | float; ICM-42680 | 🔁 |

### 3.2 SSH (plane B) - verified and expected nodes

Verified live earlier:

| Node | Data | Baseline |
|---|---|---|
| `/dev/hwmon/pwm1` | fan duty (writing works too) | 102 (idle) |
| `/dev/hwmon/fan1_input` | RPM | 5700 |
| `/sys/class/thermal/thermal_zone0/temp` | °C×1000 | 33.75 |
| `/tmp/exstar_fan.state`, `/tmp/exstar_fan.pid` | state of our fan daemon | - |

Expected (confirmed by the DT/kernel drivers, names to be pinned in the checklist):

- `power_supply` from the **CW221X** gauge (the `cw2017` family) and the
  **BQ25700/BQ25703** charger: `voltage_now`, `current_now`, `charge_full`,
  `capacity`, `status`, `health`, `technology`;
  the kernel also supports SMB `bq20z65/bq20z75` - what exactly is "flashed"
  into the Rockit battery will show up in `ls /sys/class/power_supply/`.
- `iio`/hwmon temperatures of the cameras and of girder (through which exact
  nodes app_tx2 takes `Z*TEMP` - to be recorded in the checklist).
- standard: `meminfo`, `df /`, `uptime`, `ps` (verdict `app_tx2`),
  `/userdata/log/`, `/tmp/tx2_logs.tar.gz`, `ip addr`, the state of
  hostapd/wpa_supplicant, `/backup/country_code`, `/shining3d/*` versions.

### 3.3 EXStar Hub memory (plane C)

Already consumed by the application: `temp`, `batteryPower`, `bCharge`,
`powerSupplyFrequency`, `curWifiChannel`, `wifiQuality`, `rootDiskInfo*`,
the `batteryNotEnoughToScan*` dialog threshold. For the manager dashboard this
is a secondary source (if the application is running, the SSH poller can take
it into account as a "viewpoint from the application").

---

## 4. What can be WRITTEN (and whether it should)

Rules for every write: **read-modify-restore**, never write during an
active scan, rollback = reboot (RAM state) or a restored backup
(configs), serial/SSID/passwords are neither shown nor logged.

### Tier A - everyday, safe

| Command | Action | Comment |
|---|---|---|
| `RWFanSpeed` | fixed fan speed / forced airflow | read-back `RWFanActualSpeed` |
| `threshold` (write) | auto-mode threshold | the pair of the read |
| `RWLEDControlType` | indicator mode (G/R/B values) | per-session cosmetics |
| `writeScanIndication` `writeBatteryIndication` | state indication (scan / battery) | semantics to be pinned in the checklist; per-session |
| `RWtrumpetVolmne` | buzzer volume | opt-in, do not annoy |
| `SelectWIFIChannel` | AP channel | whitelist 36..48/149..161 per locale only; factory strings untouched |
| `APReboot` | AP restart | Wi-Fi tooling |
| SSH: the fan's shell PID (our `--scanner-fan`) | RAM loop | already implemented; gate on sha256 of `app_tx2` |
| `writeCurrentTime` | sync the device clock | harmless, useful for logs |

### Tier B - config with explicit consent

| Command | Action | Restrictions |
|---|---|---|
| `RWAPControl(isSwitch)` | switch the AP off/on | a "you will lose the Wi-Fi connection" warning |
| SSH write to `/backup/wpa_supplicant.conf`, `static_ip` | STA config (home network) | the password is stored on the device - explicit consent plus a visible note are mandatory; SSID/password not logged |
| `RWWiredRndisIP` / `writeWiredIP` | static IP of the USB gadget | subnet conflicts - validate |
| `RWIMUSwitch` | turn the IMU stream on/off | the consumer (anti-flip) is not written yet - diagnostics only |
| `RWTrumpet` (tones) | buzzer: completion/overheat | opt-in |
| SSH: `--scanner-wifi fix|rollback` | narrowing the chanlist (already implemented) | a backup of the factory string is mandatory |

### Tier C - service/diagnostic (with a warning, idle-only)

| Command | Action | Risk |
|---|---|---|
| `writeDeviceReboot` | reboot the device | an explicit button + confirmation only |
| `writeClearFPGADDRState` | reset the FPGA DDR flag | maintenance; show `DDRINITFLAG` before/after |
| `CameraSetExposure` `CameraSetGain` `RWCameraMode` `RWCameraTriggerRatio` `RWAutoExposureSwitch` `RWAutoWhiteBalanceSwitch` `RWOutputImageType` `RWGrabImageMode` `RWCropImageSwitch` `RWGaussianFilterWindow` `RWLineCompressSwitch` `RWLineGrayThr` `RWVariMark*` `RW qpValue` `write triggerMode/triggerNum` | capture/algorithm parameters | conflict with the vendor app during a live session; idle only; full restore |
| `RWOffLineScanCtrl` | offline scanning mode | behaviour not studied; diagnostics |

### Tier D - FORBIDDEN (never; documented so that it stays "closed")

- `onePageIO write` (writing pages of device memory),
  `WUSBBulkTransferTest`, `readCustomInfo`/`BulkCustomMsg` AIO-raw,
  `WUSBClientType` - factory channels.
- `RWSerial` (writing the serial number) - PII/warranty; the serial is never shown.
- `RWCountryCode` and any regulatory workarounds.
- `RWLaserLuminance`, `RWLaserWorkMode`, `RWInfraredSwitch/Luminance/
  25LineLuminance/WorkMode`, `RWStrobeSwitch/Luminance`, hidden
  workmodes (`ROI`, `LaserCalibrate`), `RWChargeOtpProtect` (battery/OTP
  hardware, semantics unclear → quarantined) - the vendor's calibration/optics
  territory.
- Patching binaries on the device's disk, writing flash, our own
  firmware update (the `Firmware TCP/Bulk update` flow) - never.

---

## 5. Firmware: what could be extracted offline

### 5.1 The format of `..._update_s.img` (TX2 1.71)

- SquashFS v4 (little endian, gzip, blocks=128K), **the superblock is intact**
  (the magic `hsqs` reads), but **the vendor cut the per-block size headers of
  the data blocks**: blocks run back to back from offset `0x60`; the metadata
  blocks kept their headers (2-byte LE, flag `0x8000`=stored).
- Tables: `inode_table=0x0afb9133`, `dir_table=0x0afbb1da`,
  `bytes_used=0x0afbb2e7` (~176 MiB of content).
- The directory (dir-table decoded): 12 files - `boot.img(.sign)`,
  `rootfs.ext4(.sign)`, `update_pre(.sign)`, `update_initram(.sign)`,
  `update_after(.sign)`, `version(.sign)`.
- The inode metadata contains block size lists; the marker `0x1020000`
  (16 908 288) is a "stored" extent with no zlib header.
- Unpacking by the table: the first 163 blocks → a logical stream of 21 364 736 B
  = **U-Boot FIT** (`d0 0d fe ed`) → this is `boot.img`; then two stored
  extents and further ~174 MiB of high-entropy area **without a single signature**
  (no `ext4` superblock `EF53`, no `hsqs`, no `ustar`, no gzip/LZ4) -
  rootfs.ext4 sits in the image encrypted (the FIT configuration is signed
  `sha256,rsa2048`, `.sign` files are next to it, there is a `rollback-index`).
  **Conclusion: the rootfs and the update scripts do not read offline without a key**;
  the kernel + DTB read completely.

### 5.2 Kernel and DT (extracted, sha of the FIT)

- `Linux version 5.10.198-Shining3d-TX2-V0001-gee744a2511c4`,
  `#2 SMP Mon Nov 2 20:07:58 CST 2026`, aarch64 (Cortex-A55), GCC 10.3.
- DT: `compatible = "rockchip,rk3568-tx2", "rockchip,rk3568"`,
  `model = "SHINING3D TX2 (Linux)"`; nodes `tx2-pins`,
  **`shining3d,sn-key`** (the hardware serial key - do not touch),
  `Shining3d-power`.
- Confirms everything seen over SSH: RK3568, the Buildroot stack, USB gadget.

### 5.3 Dashboard ⇄ hardware (the report's main table)

| Dashboard metric | Protocol key | Hardware/driver in kernel 1.71 |
|---|---|---|
| SoC temperature | `ZCPUTEMP` | thermal-zones (cpu-thermal); the Rockchip thermal governor with PID strings (`err_integral`, `p=`) - vendor throttling |
| Fan RPM/duty | `RWFanActualSpeed`/`RWFanSpeed`, `/dev/hwmon/pwm1`, `fan1_input` | `pwm-fan` registered **as a cooling device**; PWM controllers `fdd700xx`, `fe6e00xx`, `fe6f0000` |
| Girder/projector temperature | `ZGIRDERTEMP` | an i2c/hwmon sensor (node to be pinned in the checklist) |
| Mono camera temp ×2 | `ZSENSOR0/1MONOTEMP` | the `imx464` driver + `csi2-dphy0/1` |
| Color camera temp | `ZSENSORCOLORTEMP` | `imx415` + `csi2-dphy2` |
| Battery V/I/%/health | `ZBATTERYVTG/CUR/STATUS`, `BATTERYGAUGESTATUS` | fuel gauge **CW221X** (`cw221X_battery@40`, cw2017 driver: voltage/current/capacity/charge_counter/health) |
| Charging | `ZCHGSTATUS`, `ZPOWERSIZE` | charger **BQ25700_1@6b** (bq25703), + SMB bq20z65/z75 support |
| USB-C connection/polarity | `ZUSBTYPE`, `ZTYPECPOLAR` | **RT1711/RT1715 Type-C PD** (`rt1711_typec@4e`, `set_cc`) + `dwc3` gadget (USB network 192.168.40.3) |
| Buttons | `readKeyStatus`/`BUTTON*STATE` | `gpio-keys` (input0) |
| Indication | `RWLEDControlType` | led-class + `leds-gpio`/`leds_pwm`/`led-class-flash` |
| IMU | `RWIMUSwitch`, `ACC*/GYRO*` | a custom `spidev_imu_*` (vendor-patched spidev; `/dev/spidev_imu_misc`, ICM-42680) |
| Disk | `rootDiskInfo` (hub) / `df` (SSH) | `sdhci@fe310000` (eMMC) |
| Wi-Fi AP | `WIFICHANNEL`/`WIFIQUALITY` | `wireless-wlan`; the vendor's `wifi-monitor-apchan.sh` pushes quality/chanspec into `app_tx2` over the unix socket `/tmp/sk_app_tx_wificm` - i.e. the device itself computes the channel quality |
| Camera stream errors | `MIPIERROR`, `FrameIDErrorCount`, `SYNCTRIGGERFLAG` | MIPI-CSI pipeline |

- Confirms: a PID-like thermal-governor is compiled into the kernel -
  there is a chance that the "native" fan curve also lives in the kernel, and
  not only in `app_tx2` (check the `thermal_zone*/` trips in the checklist).

### 5.4 TX5 FWPKG - reference only, NOT Rockit

`tx5_FWPKG_H2_V1.1.2` = 6 packages: MCU `TX5_MCU_app_V17_H1.bin`
(IAP AS5), AV 1.1.2, **FSV 0.0.6 (`product=EinstarEZ`)**, FV 2.0.4,
KV 0.0.2, UV 0.0.1. The TX5 SoC is **SStar** (LED control
`/sys/class/sstar/pwm/...`), not RK3568. Valuable only as a pattern:
the same control style over a unix socket (`/tmp/sk_app_tx_wificm`,
socat), the `monitor.sh`/`app_boot_guard.sh` watchdogs, USB gadget
`0x3267:0x2005` (Rockchip VID), `dnsmasq` for AP/USB. **Note in the
design/implementation that TX5 scripts ≠ TX2.**

### 5.5 What the TX2Plugin 2.4.1 strings added (on top of the 19.11 artifact)

Added to / clarified in the already known set: `ZSENSOR*TEMP` (3 camera
sensors), `ZBATTERYSTATUS`/`ZCHGSTATUS`/`ZPOWERSIZE`, `ZCONNECTSTATUS`,
`ZUSBTYPE`/`ZTYPECPOLAR`, `WORKMODE`, `SENSORID`, `writeCurrentTime`,
`writeDeviceReboot`, `writeClearFPGADDRState`, the camera-parameter family
(exposure/gain/auto-WB/crop/gaussian/line-gray/qp), `RWGrabImageMode`,
`RWOffLineScanCtrl`, `RWChargeOtpProtect`, `RWWiredRndisIP`,
`RWColorCameraRGBChannel`. The full raw list - appendix A.

---

## 6. The Scanner dashboard data model (how it lays out in the UI)

Mockup: **`scanner_ui_mockup.html`** (the repository root). The window, tokens
and idioms come from `src/manager.c` (C_* colors 1690–1712, fonts 5997–6007,
the SB_W/KPI_*/GRID_TOP/FOOT2_H geometry, dashed empty-state, KPI shimmer,
LED-halo, log `#151515/#2a2a2a/#c9c9c9/#5f5f5f`, Consolas).

Structure (top to bottom):

1. **Header** (78px, like the whole application header) - chips: `app 2.1.0-10`
   (an LED by version), `4 / 8 active`, `Ready/Polling`.
2. **KPI row, 3 tiles (96px)** - a redefinition of the current SCANNER tiles:
   - `SCANNER · LINK` - big `82 %` (WIFIQUALITY) + a gradient bar; sub:
     `Wi-Fi AP · 192.168.42.3` (or `USB · 192.168.40.3`, or "not found");
   - `THERMAL · CORE` - big `41.2 °C` (ZCPUTEMP), sub with an LED tone
     (OK <60, WARN 60..70, ERR >70): girder + the maximum of the sensors;
   - `POWER` (shimmer) - big `86 %`, sub `11.32 V · −1.94 A · discharging`.
3. **Seclabel `DEVICE TELEMETRY`** + hairline, a card grid of 2 columns
   (the module-card idioms: a heading + a source tag-chip, a description,
   switches/pills/sliders, ON/OFF caps, a gradient stripe on the left
   for the "enabled" ones):
   - **Thermal map** [vendor rw] - rows SoC/girder/mono1/mono2/color with
     rail bars (a 0–80 °C scale) and values;
   - **Fan** [ssh · rw] - RPM large, mode pills AUTO/FIXED/OFF, a duty
     slider, start/full thresholds, alert FANBLOCKED (a red pulse),
     footer "gate app_tx2 · rollback=reboot";
   - **Battery** [vendor rw] - V/A/%, a charge bar, charging status, gauge OK;
   - **Network · AP** [ssh] - channel+quality, an IP table (AP/USB/STA),
     an AP switch, `AP restart` / `Channels 36–48` buttons, a hint about
     the whitelist and the backup;
   - **Device** [vendor rw] - FW/kernel, uptime, an eMMC free bar, work mode,
     USB-C (role/CC), +/−/PWR buttons, DDR/MIPI/FrameErr flags;
   - **Expert / optics** [vendor rw] - collapsed, OFF; inside, the service
     camera/laser pills are inactive ("vendor session / idle only").
4. **Log** (band 82px, #151515): timestamp+event, Consolas; it writes
   connections, mode switches, alerts, write results.

States: not connected → the existing dashed empty-state (it is already
implemented as the current Scanner page); connected without SSH → cards
grey with an `unreachable` tag; all numbers in the mockup are simulated by a
random walk (a 1 s tick, the log, an FANBLOCKED event ~once in 40 s, the
interactive switches write into the log).

Refresh: 1 Hz (a push of vendor telemetry from hub memory / SSH polling),
events - asynchronously; on the page - a polling indicator in the `Polling` chip.

---

## 7. Live checklist 2026-11-29 (an extension of §E of the 19.11 artifact)

1. Response formats of `readAll`/`SerialAll`: capture the full packet (parsing
   of the Z* fields: units, signs; **cut the serial out of dumps immediately**).
2. `ZSENSOR*TEMP`/`ZBATTERYSTATUS`/`ZCHGSTATUS`/`ZPOWERSIZE`/`ZUSBTYPE`/
   `ZTYPECPOLAR`/`WORKMODE`: request them one by one, record the dictionaries.
3. `ls /sys/class/power_supply/` + `uevent` of each (CW221X vs BQ25700,
   node names); `ls /sys/class/thermal/thermal_zone*/` + trips
   (is there a vendor trip on the fan - see §5.3); a listing of `/dev/hwmon/`
   in full.
4. `SEGIP1..4`: which index corresponds to which interface.
5. TCP 9999: whether it accepts a second client, the handshake/KV format; if not -
   the only source is the application's memory (plane C).
6. UDP 35656 discovery: the device's broadcast answer (useful for
   auto-discovery in the dashboard).
7. The behaviour of `FANBLOCKED` (jam it with a finger? - no: it is only safe to
   check it by holding the rotor with `RWFanSpeed=0` and a read-back).
8. `writeCurrentTime` - the effect (`date` on the device).
9. Buttons: the `readKeyStatus` latency on +/- (for a future remap).
10. sha256 `/shining3d/app_tx2` + the vendor plugin version on the PC -
    record it as the gate of the fan mods and of the protocol.
11. Which of the fields the stock hub UI actually shows (battery/temp/disk)
    - so as not to duplicate them and to pick the volume
    (a hub card vs the manager page).
12. A network snapshot during a Wi-Fi scan: the data ports (for an STA bridge).

---

## 8. Policy (unchanged, a restatement of the mandatory)

- PC: memory/injections only; the device: the vendor protocol + read-only
  SSH; writes to the device's disk - its own configs only and only with
  consent; RAM mods with a reboot rollback; never - binaries, flash,
  firmware, factory-raw channels, regulatory, serial/PII.
- Every write: read-modify-restore + a line in the log + a reflection in the UI.

## 9. Open questions

- Exact units/scales of the new Z* keys (mV? 0.1 °C?).
- `RWChargeOtpProtect` - why "charge" next to OTP: do not touch until the
  semantics are decoded.
- Does `app_tx2` have an internal HTTP status (Mutumbo mentioned status.cgi
  on TX2?) - check `netstat -tlnp` in the checklist.
- A dashboard in the manager (SSH) or a card in the hub (memory) - the decision
  after the live check of what the stock UI already shows.

---

## Appendix A. Raw key register of TX2Plugin.2.4.1.dll

Extracted from strings (ASCII+UTF-16) on 28.11.2026; grouped.

- **Telemetry reads**: ZCPUTEMP, ZGIRDERTEMP, ZSENSOR0MONOTEMP,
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
- **Control**: RWFanSpeed, RWFanActualSpeed, RWLEDControlType,
  RWTrumpet, RWtrumpetVolmne, RWAPControl, APReboot, SelectWIFIChannel,
  RWWiredRndisIP, writeWiredIP, writeCurrentTime, writeDeviceReboot,
  writeScanIndication, writeBatteryIndication, writeClearFPGADDRState,
  RWIMUSwitch, write triggerMode/triggerNum.
- **Camera/algorithms**: RWCameraMode, RWCameraTriggerRatio,
  RWAutoExposureSwitch, RWAutoWhiteBalanceSwitch, RWColorCameraRGBChannel,
  RWCropImageSwitch, RWGaussianFilterWindow, RWGrabImageMode,
  RWLineCompressSwitch, RWLineGrayThr, RWOutputImageType,
  RWRightAngleSideOptimizeEnable, RWVariMarkMaxWidth/MinWidth,
  RW qpValue, CameraSetExposure, CameraSetGain, RWOffLineScanCtrl,
  LANDMARKPOINT*, EXTRACTLINEGRAY* (algorithm parameters).
- **Optics/service (tier D)**: RWLaserLuminance/WorkMode, RWInfraredSwitch/
  Luminance/25LineLuminance/WorkMode, RWStrobeSwitch/Luminance,
  RWChargeOtpProtect.
- **Forbidden**: RWSerial, RWCountryCode, onePageIO, WUSBBulkTransferTest,
  BulkCustomMsg AIO, WUSBClientType.
- **Protocol**: CMDDATA/REPLYDATA/RESULT; "read/write Bulk CustomInfo",
  "Firmware TCP update progress=", "Firmware Data Send By Bulk endpoint".

## Appendix B. Offline teardown artifacts (temp)

- Parsing scripts: `%TEMP%\opencode\sq_*.py`, `fw_scan1.py`,
  `fw_boot.py`, `fw_dtb.py`, `dll_keys*.py`.
- The extracted `boot.img` (21 364 736 B):
  `%TEMP%\opencode\tx2fw\boot.img`.
- DLL string lists: `%TEMP%\opencode\dll_keys.out`, `dll_keys2.out`.
- The DT teardown: `%TEMP%\opencode\fw_dtb.out`.
- These files are outside the repository; if needed, record them into
  `artifacts/` after the live session.

---

## 10. Live verification 2026-11-28 (USB, read-only)

The scanner is connected over USB. All checks are **read-only** + one
bounded CPU thermal test with triple insurance (the cycles terminate on their
own by an iteration limit, kill by the pid file, the monitor auto-aborts at
60 °C; the peak was 48.9 °C against trips 75/85/115). No RW writes, no changes
to AP/time/firmware; the serial and SSID are not exported. The device was left
in its original state (app_tx2 PID 4007 alive, fan 102/5715, /tmp clean).

### 10.1 The channel

- USB: composite **VID_2207:PID_2001** - `MI_00` NCM (usb0, 192.168.40.3),
  `MI_02` WinUSB **"EinstarRockit"** (the functionfs device endpoints
  `/dev/usb-ffs/tx2` ep0–ep4 - the vendor plugin's channel), `MI_03` HID
  (`/dev/hidg0`).
- SSH `root@192.168.40.3` (the factory password) works; the kernel on the device
  matched **byte for byte** the one extracted offline from `update_s.img`
  (5.10.198-Shining3d-TX2 #2 SMP 02.11.2026) - the offline teardown is confirmed.
- The local backup `new-2.1.0-10/tx2_1.71..._update_s.img` == the image
  `/userdata/update_s.img` on the device (sha256 610c6fad… matched) -
  exactly the installed build; the update log confirms installing on
  18.11 (`verify boot_b ok!`; next to it a line `check product name
  failed!` - a quirk of the pre-script that did not block the update).
- Ports: 22 sshd, 23 telnetd, 53 dnsmasq, 9999/10000/33353 - the last three
  belong to `app_tx2`. The TCP ports have **no greeting** (request-driven);
  passive probes (connect → listen 2.5 s → close) are harmless: the log has only
  `hal/tcp cmd recv error` from the closed sockets.
- The AP is active: **ch40 (5200 MHz, 80 MHz width)**, `chanlist=36,40,44,48` -
  the device is already in the "safe" band; `/tmp/wifi_monitor_apchan.log`
  computes quality from the channel's active/busy/tx/rx time (now 83–94).

### 10.2 The telemetry format is confirmed (the main thing)

`/userdata/logd/tx2.log` (25 MB, DEBUG) writes once a minute:

```
dev stat cpu_temp:35, snr0_temp:36, snr1_temp:37, snr2_temp:0, girder_temp:30
dev stat prsent:1, soc:87, bat_cur:2, bat_vtg:4092, chg_sta:0
typec_polar:0, usb_type:0, wifi_chn:1, wifi_quality:94
```

Correspondence to the DLL keys: `ZCPUTEMP`↔cpu_temp (°C, int), `ZGIRDERTEMP`↔
girder_temp, `ZSENSOR0/1MONOTEMP`↔snr0/1_temp, `ZSENSORCOLORTEMP`↔snr2_temp
(0 - the third sensor is inactive), `ZBATTERYCUR`↔bat_cur (mA), `ZBATTERYVTG`↔
bat_vtg (mV), `ZCHGSTATUS`↔chg_sta, charge in %↔soc. `wifi_chn` is an **internal
index**, not a channel number (the AP is meanwhile on 40). The system sources of
the SSH sweep agree with the log: `thermal_zone0` 35.0 °C (soc-thermal),
gauge `SQ52205-0`, `fan1_input` 5745, `pwm1` 102.

The vendor wire protocol uses **numeric commands** (`recv cmd:0x[09]` -
64 498 of them, heartbeat; `0x20/21/22` prev/frame; FPGA words `MONO_LED_ON`,
`TRIG_ON`, `LASER_WKMD`, `ROI_ON`, `RESOLUTION`, `IMU_WKMD`, …); there are no string
Z*/RW* keys in the device firmware - that is the PC-side layer of the DLL.

### 10.3 Hardware corrections to §5.3 (live vs offline DT strings)

| Offline guess | Live |
|---|---|
| fuel gauge CW221X | **SQ52205** @i2c-1 0x40 (`SQ52205-0`, plus `SQ52205_uboot`) |
| charger BQ25700 | **bq25703** @i2c-2 0x6b (`bq25700-charger_0` - the driver name) |
| USB-C RT1711 | **rt1715** @i2c-2 0x4e |
| cameras IMX464×2 + IMX415 | **ox05b (OV05B, global shutter)** @i2c-5 0x10 + **FPGA oc02c** @i2c-4 0x30 + SC233 (iq files `/backup/*TongJu_CHT842-MD.json`) |
| - | LED driver **ams TCS452x** @i2c-0 0x1c; PMIC RK809; buttons `rk805 pwrkey` + `adc-keys` + `gpio-keys` (event2 is read by app_tx2) |
| the `Shining3d-power` node | confirmed as a **dummy** power_supply (`MODEL_NAME="Test battery"`, serial = the kernel string) - we ignore its readings and take `SQ52205-0` |

### 10.4 The fan: control lives in the KERNEL, not in app_tx2 (important for the fan mod)

- `thermal_zone0`: `policy=power_allocator`, `sustainable_power=905 mW`,
  PID `k_po=92 k_pu=185 k_i=10 k_d=0`; trips **75 °C passive / 85 °C
  passive / 115 °C critical**; cooling bindings: `pwm-fan` (cdev0, weight 1024)
  + cpufreq + devfreq.
- Thermal test (4 nice cycles ≤40 s, auto-abort 60 °C): SoC 35→**48.9 °C**
  (far from the trips); `pwm1` 102→**204 at ~44 °C → 255 at ~45 °C** (in steps
  of ~2 s); RPM 5745→**~14 150**; after the burn stopped, pwm returned to 102
  in ~4 s (hysteresis down to ~38 °C), the temperature to 36 °C in ~25 s.
  Final health: 0 runaway cycles, /tmp clean, the app_tx2 PID is the same. Conclusion:
  the vendor loop is **not lazy** - narrow steps ~44/45 °C → 204/255.
- Who spins it: `app_tx2` holds the strings `/dev/hwmon/pwm1` + `/dev/hwmon/
  fan1_input` (it writes the cooler too), AND the kernel binds `pwm-fan` as
  cooling_device0 of thermal_zone0. The fan itself reacted to a pure
  CPU-burn → an active thermal loop (the kernel and/or an app_tx2 thread) writes
  pwm1 constantly. So our `echo > /dev/hwmon/pwm1` **intercepts a race**,
  it is not a free channel: to hold a duty you must either change
  `thermal_zone0/policy` (user_space/step_wise) and write through the cdev, or
  rewrite pwm1 more often than the vendor's tick, or settle for reading only
  (all of it RAM, rollback=reboot).
- The idle baseline: 35–37 °C → duty 102/255 ≈ 40 %, 5715–5760 RPM;
  the ceiling ~14 200 RPM at 255. The pwm1 scale: 0–255.

### 10.5 The rest

- Memory: RAM 3.4 GiB (available 3.0); eMMC 31.3 GB (C9A551): root
  972 MB (38 % used), `/userdata` 27 GB (1 %), `/backup` 125 MB.
- Battery: 89 %, 4.092 V idle (2 mA). Historical samples of the log: during
  a scan the current is 1.0–1.5 A, a sag to 3.34 V at 11 % - the dashboard
  genuinely needs a "sag under load" alert.
- `app_tx2`: 311 552 B, sha256 `6ff8c9e5…` (the gate of the fan mods is fixed);
  open fds: `/dev/i2c-2,3,4`, `/dev/spidev_imu_misc` - the IMU path
  is confirmed at the level of driver handles.
- Logs for a "log collector": `/userdata/logd/tx2.log` (25 MB),
  `/tmp/wifi_monitor_apchan.log` (473 KB); there is no `tx2_logs.tar.gz`.
- The log holds the whole daytime history of dev-stat (months, the RTC lies before
  NTP) - a ready-made source for calibrating the dashboard thresholds.

### 10.6 What was deliberately NOT done

Not one RW command or sysfs write, no switching of channel/AP/time,
no reboot, nothing laser/optics, nothing on 9999/10000/33353 except two
passive listens. `SerialNum.txt` was not read. The scanner is in its original
state.
