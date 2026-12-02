# Silent Fan (`--scanner-fan`)

The scanner's fan is driven by a control law compiled into the vendor app
(`app_tx2`). It idles at 40 % duty - 102/255, about 5 700 rpm - and climbs in
steps of 25-102 PWM: on the build measured here the node goes 102 → 204 between
42.5 °C and 43.1 °C, which is the stepping a listener hears. The fan turns
roughly 55 rpm per PWM, so that one step is about 5 600 → 10 000 rpm in a
second.

**Silent Fan is a module, not a control panel.** Its card is one switch and
read-outs. OFF is the stock machine: factory control law, nothing armed, the
vendor's own bytes on flash. ON scales the vendor's own law down to an idle duty
kept between runs, arms that in the running app, and leaves the scanner able to
re-arm itself at boot with no PC on the cable. There is deliberately nothing to
type: the command line still carries every parameter for anyone who wants to
retune.

Everything below is the shipped implementation. Numbers marked *measured* were
read off the device (SHA-256 of the binary, `/proc`, `/dev/hwmon`, uptime
stamps), not derived from a model; every offset and byte in this page is
re-derived from the factory binary by the tools in §7 before a build passes.

---

## 1. The machine as it ships

- **One writer.** `app_tx2` is started by `/etc/init.d/S05usbdevice.sh` →
  `/usr/bin/usbdevice` → `tx2_prepare()` → `/shining3d/app_tx2 &`. It touches
  exactly three paths for the fan: `thermal_zone0/temp`, `/dev/hwmon/pwm1`,
  `/dev/hwmon/fan1_input`. There is no fan configuration file or profile: the
  law is compiled in. It writes `pwm1` about once a second, so a duty on this
  machine is a request that has to be repeated, not a state.
- **The kernel does not compete.** `pwm-fan` is registered as a cooling device
  but bound to no thermal zone - `soc-thermal` cools with cpufreq and devfreq.
  `cur_state` is a mirror of the last `pwm1` write.
- **The vendor has no stall protection.** With the rotor stopped (0 rpm) at
  33.75 °C, `app_tx2` resumed and wrote its usual 102, not 255. `fan1_input` is
  reported, not used.
- **Persistence layout.** `/etc` is `/dev/mmcblk0p7` (ext4, rw) - a vendor
  update rewrites that partition, so anything installed there is lost.
  `/userdata` is `/dev/mmcblk0p8` and survives. `inittab` does not respawn
  `app_tx2`: "restart the app" on this device means reboot the scanner.

### 1.1 The stock law

`0x279c0` of the factory binary - 36 instructions, and the only writer of
`/dev/hwmon/pwm1`. It takes two temperatures as signed bytes and asks each for
a duty:

| probe | source | below | ramp | above |
|-------|--------|-------|------|-------|
| A | `thermal_zone0` (the SoC - the number the card prints) | 39 °C: 40 % | +10 % a degree, over 6 degrees | 45 °C: 100 % |
| B | an ioctl probe; when it fails it answers 72 °C, so a dead probe means full speed and never silence | 32 °C: 40 % | +6 % a degree, over 10 degrees | 42 °C: 100 % |

`duty = max(A, B)`, then `pwm = duty * 255 / 100` - a `mul` by 255 and the
magic divide `(x * 0x51eb851f) >> 37`. The constants live in `src/manager.c` as
`FAN_LAW_*`, and `python tools/fan_curve_re.py --check` re-derives every one of
them from the binary and fails the build on drift (see §7).

Measured on this machine, with the vendor in charge:

| duty | pwm | rpm |
|------|-----|-----|
| 40 % | 102 | 5 848 at 38.3 °C |
| 80 % | 204 | reached from 102 in one tick |
| 90 % | 229 | at 44.4 °C |
| 100 % | 255 | at 45 °C |

Cooling is stepped and lagged (255 → 178 → 153 → 127 → 102), which is the
law's hysteresis, not a bug in anything of ours.

---

## 2. The control-law module

One instruction word of the vendor's law is redirected into a small block of
code that rescales the duty the law has just computed. Everything after that
block is still the vendor's code: it still scales `duty * 255 / 100` and still
calls its own writer, so `pwm1` keeps exactly one writer, running factory code,
once a tick.

| what | where | value |
|------|-------|-------|
| hook | `0x27a3c` (file offset 162364) | factory `e1 a3 90 52` = `0x5290a3e1` `mov w1, #0x851f` → ours `bd 7b 00 14` = `0x14007bbd` `b #0x46930` |
| cave | `0x46930 .. 0x469d8` | 38 instructions / 152 bytes, laid into the zero gap at the end of the executable page (the gap is 168 bytes) |
| return | `0x27a40` | the word *after* the hook, after replaying the stolen `mov w1, #0x851f` |
| state | `0x9cfb00` (`FANP_STATE_OFF` 10287872) | three bytes: magic `0x45` (`FANP_MAGIC`), `want`, `cur` |
| program headers | untouched | the cave lives in a page that is already mapped and executable |

Three decisions in that layout are load-bearing:

- **The hook is inside the law, not at its call site.** `0x27b54` looks like the
  natural place and is not: `0x279c0` returns a value its caller never reads,
  because the law writes the pwm itself on the way out. Hooking the caller would
  mean reading the answer back out of the node - a second writer, which is the
  thing this module exists to end. At `0x27a3c` the two probes have just been
  compared, `w0` holds the duty in percent and `w3` the live `0xff`.
- **The return is `HOOK + 4`, never the hook itself.** Returning to the hook
  lands in our own `b` and spins until the watchdog takes the machine.
  `tools/fan_check_patch.py` refuses a cave whose trailing branch is not
  `HOOK_AT + 4`.
- **The state is in `.bss`.** Every boot and every restart of `app_tx2` zeroes
  it, so a patched binary that has not been armed is the factory law byte for
  byte. The magic byte exists so that "all zeros" means *stock*, not *ours with
  duty 0*.

### 2.1 The control law

`S` is the duty the vendor's law just computed (already the `max` of the two
probes); `W` is the idle duty the module is armed at.

```
d    = min(S - 40, 60)              the vendor's own ramp, in steps
ours = W + d * (100 - W) / 60       the same 60 steps, from W upward
ours = min(ours, 100); ours = min(ours, S)
```

So the module **rescales** the stock law rather than replacing it, and that
gives the properties the design is judged on:

- `ours <= S` at every temperature - the fan is never louder than the vendor;
- `ours == S` where the stock law is at its top, so at 45 °C both laws ask for
  100 %: an armed machine is never cooler than the vendor's own worst case;
- `ours == W` while the stock law is on its 40 % floor;
- `--fan-duty 40` degenerates to exact parity with the stock curve - a legal,
  useful value, kept so an old command line still works.

Both statements are proved, not asserted: `fan_curve_re.py --check` verifies
`ours <= stock`, `ours == stock` at the top and `ours == W` at the floor over
every duty and every idle duty, using the builder's own arithmetic.

The ramp toward the wanted duty is asymmetric: **+16 % of duty a tick toward
heat, −8 % away from it** (`FANP_STEP_UP`, `FANP_STEP_DOWN`). Climbing is the
safety direction; dropping is the one a listener hears.

`want` and `cur` are duty in **percent** - the unit the law itself speaks. The
state never sees pwm: the vendor's code after the cave still does the
`* 255 / 100`. `arm` seeds `cur` by converting the node's own pwm back to duty,
so the first tick eases from where the rotor actually stands.

### 2.2 The idle duty `W`

`W` is bounded to **18..40 %**, default **25** (`FAN_IDLE_DEFAULT`). The lower
bound is a measurement in pwm, not an opinion: the lowest duty this project has
confirmed a *standing* fan of this model to start from is 44/255 (three cold
starts; cold-start runs land at 44..58). 44/255 is 17.25 % of the law's duty, so
the band opens at the whole percent above it - 18 % is pwm 45. Below it the arm
refuses outright: a fan that cannot start is not a quiet fan, it is a stopped
one. A stored value outside the band is treated as missing and falls back to 25.

Measured with the module armed at 25 %: duty 102 → 81 in 0.4 s → 63 in 1.4 s,
`state=451928`, 2 709 rpm, pid unchanged, flash untouched; `disarm` walked it
back to 102 in 3.2 s.

---

## 3. Verbs and what each one writes

The card's switch runs one child, and that child is the documented CLI chain.
`&&` is the manager's own separator, not a shell's: the segments run left to
right and the first one that refuses stops the chain with its own report - so
the node never gets two writers, and a partial action is never reported as done.
The card and the command line speak literally the same words.

```
ON   stop && patch && live && arm --fan-duty N && persist-on
OFF  disarm && unpatch
```

| verb | flash | process RAM | what it does |
|------|-------|-------------|--------------|
| `status` | - | - | read-only report (`app_tx2`, node, duty, rpm, patch state, owner) |
| `patch` | yes | - | swaps `app_tx2` for the patched image. Refuses unless the live file's sha is byte-exactly this build's factory image; factory bytes go to `app_tx2.orig`, the patched image is re-sha256ed *after* it lands, and only then moved onto the binary (two atomic `mv`s) |
| `unpatch` | yes | yes | restores from `.orig` under the same gate, and clears the arming intent, so OFF is the stock machine rather than a stock-looking one |
| `patch-status` | - | - | the hook word on disk, the hook word in the running app, the three state bytes |
| `live` | - | yes | writes the same cave and hook word into the **running** process through `/proc/<pid>/mem`: `magic = 0` first, then the previous scheme's hook at `0x27b54` is taken down, the 168-byte gap is zeroed, the cave is laid and read back byte for byte, and only then is the law redirected. Each step reads back before and after; it refuses rather than inject over a binary it does not recognise |
| `arm --fan-duty N` | - | 3 bytes | arms the cave with `W` (18..40). Refuses while a shell loop of ours runs, and refuses a foreign hook word |
| `disarm` | - | 3 bytes | `magic = 0`: the factory law is the owner again, immediately |
| `rearm` | - | 3 bytes | the boot's verb, runnable by hand: state only, never code; one honest line when the RAM still shows the factory hook (nothing to re-arm into) |
| `persist-on` | yes | - | installs the boot chain (§4) for duty `N` |
| `persist-off` | yes | - | removes the intent, and the launcher when nothing else needs it |
| `persist-status` | - | - | what the next boot will do, in the scanner's own words |

A patched file whose app has not started yet is a real, reportable state: the
poll reads the disk word and the RAM word separately, so the card can say *the
patch waits for the next start of `app_tx2`* instead of guessing. A reboot
always leaves the machine stock until the module is armed again - by this PC or
by the scanner's own boot, which is the difference §4 settles.

`scanFanAutoArm()` runs at the end of every poll: when the intent is on and the
poll's own snapshot says patched-file + patched-RAM + magic-zero - exactly what
a fresh boot of a patched scanner looks like - it writes the three bytes again
with the same `fanArmBytes` as `arm`, the same refusal over a foreign hook word
and the same per-pid throttle after failures.

---

## 4. The promise across a boot

Two layers, because the machine has to be quiet with no PC on the cable:

- **The intent is a fact on both sides.** `[scanner] fan_module_on=1` in the
  manager's ini is what *this PC* will re-arm; one digit in
  `/userdata/exstar/fan/module` is what *the scanner's own boot* will arm.
  `unpatch` clears both, the RAM state and the file.
- **The boot has a caller.** `/etc/init.d/S06exstar-fan` (the same file the
  legacy loop uses, because one file deciding which owner wins is the only way
  the two cannot disagree at boot) waits for `app_tx2` - bounded at 180 s,
  detached so `rcS` never blocks on it - asks the staged helper for `rearm`, and
  writes the helper's own answer into `/userdata/exstar/fan/boot.log`, one line
  per fact.

`persist on` installs three things, and the order is the design:

1. the launcher `/etc/init.d/S06exstar-fan` - written under a dot-name, parsed
   with `sh -n`, renamed into place, compared byte for byte; it **refuses**
   outright to overwrite a boot script this project did not write;
2. the helper `/userdata/exstar/fan/fanpatch`;
3. the intent `/userdata/exstar/fan/module` **last** - the intent is the only
   thing a boot acts on, so it must not exist before both the caller and the
   helper are in place.

The launcher is deliberately named **without a `.sh` suffix**. The vendor's
`rcS` sources anything ending in `.sh` and forks everything else:

```sh
for i in /etc/init.d/S??* ;do
    [ ! -f "$i" ] && continue
    case "$i" in
    *.sh) ( trap - INT QUIT TSTP; set start; . $i ) ;;   # SOURCED
    *)    $i start ;;                                    # forked
    esac
done
```

An `exit` inside a sourced script ends the boot for every script after it - that
is the only real bricking mechanism here, and it is why the launcher is forked.
`/userdata` is mounted by `S00mountall.sh`, long before `S06`.

**Two owners of one node is a state a boot must never resolve by guessing.** If
both `/userdata/exstar/fan/module` and `/userdata/exstar/fan/enabled` are on
flash, `S06exstar-fan` starts **neither**, logs one `conflict` line, and the fan
runs the vendor law until a human picks one.

`PM=` in the poll reports the boot duty only when the boot can actually act on
it: intent **and** helper **and** launcher present. An intent whose caller is
missing is a half-promise, so the card then says *this PC re-arms it after a
boot*, and *the scanner's own boot arms it at N % · no PC needed* only when all
three are there.

Measured on this device, 2026-12-02, twice:

- `S06exstar-fan start` by hand returned in **14 ms** - `rcS` does not wait for
  it - and the detached `_rearm` found `app_tx2` at once and armed:
  `state=451928` (magic `45`, want `19` = 25 %, cur `28` = 40 %), easing to
  `451919` within 8 s, `pwm1=63`, 2 680 rpm.
- a real **reboot**: `rcS` ran the same file at **14 s** uptime, `_rearm` found
  `app_tx2` (pid 4095) after 1 s and armed at 25 % from cur 58 %
  (`state=45193a`), easing to `451919`, `pwm1=63`, **2 665 rpm** - with no PC on
  the cable. The same log shows the shutdown path: `rcK` calls `$i stop` for a
  non-`.sh` name in reverse order, so the launcher is part of the way down too
  (`1540s stop no payload to stop`) and does not block it.
- the refusal paths, the conflict rule, the bounded wait and the `persist on` /
  `persist off` ordering were exercised against a tmpfs copy of the payload and
  of `/etc/init.d`: six `_rearm` cases and eight `persist` cases, all as
  designed.

---

## 5. Device-side files

`build.ps1` embeds each file below into the manager as `RCDATA` and refuses the
build over a missing, zero-byte or CR-carrying file. The manager stages them to
`/tmp/exstar.fand/`, each upload checked against the byte count the device
answers with, and then runs the script's own verb. So the GUI, the CLI and a
hand-run `sh /tmp/exstar.fand/<name>` are the same program byte for byte.

| file | resource | installed as | role |
|------|----------|--------------|------|
| `tools/fan/fanpatch.sh` | `FANPATCH` | `/userdata/exstar/fan/fanpatch` | the module's device half: `patch`, `unpatch`, `live`, `rearm`, `arm`, `disarm`, `status`, `persist`, sha gate, `.orig`, snapshots |
| `tools/fan/S06exstar-fan` | `FAN_LAUNCHER` | `/etc/init.d/S06exstar-fan` | boot caller: owner arbitration, bounded detached wait for `app_tx2`, `rearm`, `boot.log` |
| `tools/fan/fand.sh` | `FAND` | `/userdata/exstar/fan/fand` | the legacy shell loop (§6) |
| `tools/fan/faninst.sh` | `FANINST` | not installed | the legacy installer: `install`, `uninstall`, `purge`, `check`, `gate`, `status` |

Runtime state on the device, all under `/userdata/exstar/fan/` unless stated:
`module` (the boot intent, one digit), `fanpatch` (the helper), `boot.log`,
`enabled` + `conf` + `log` + `state` + `cal.json` + `install.info` (legacy loop),
`/tmp/exstar_fan.*` (the RAM loop). Lines carry uptime, not wall time: this
device has no RTC.

**Release check:** `cmp` of the device's files against `tools/fan/`, plus the
sha-256 of `/shining3d/app_tx2` against the table below.

| image | size | sha256 |
|-------|------|--------|
| factory `app_tx2` | 311 552 | `6ff8c9e5eadc98fb2dfb2dbd0f5ef0eb5ee011de617b69421e2f8285af59fdff` |
| patched `app_tx2` | 311 552 | `62ada7b2e8ad0659020894e1a3853da3fba385d56c01694482cbca81e0c936dd` |

Every other firmware is a different binary and a different law. The tool does
not adapt to it: it refuses, and says which word did not match.

---

## 6. Legacy shell-loop modes

Before the control-law module, quieting the fan meant a second writer: a shell
loop racing the vendor for `pwm1`. It is still in the CLI and still works; it is
not what the card runs, and `arm` refuses to run it at the same time as the
module, because two controllers of one duty do not add up - they flicker it.

- `apply` starts a loop in `/tmp` (RAM only, a reboot is the rollback);
  `stop` hands the fan back within a second. `duty --fan-curve manual` moves a
  running duty through the mode file, `--fan-curve pid` gives it back to the
  curve. `learn` measures the fan (§6.2).
- `install` / `uninstall` / `purge` put the same loop on flash: the loop, a
  `conf`, an `enabled` flag and the `S06exstar-fan` launcher. Nothing else - no
  udev rule, no `inittab`, no `rcS`, no kernel, no bootloader.
- The loop keeps two ticks: a 200 ms control tick (filtered temperature, curve,
  PI trim, slew limit 20 PWM/s) and an assert tick that reads `pwm1` and writes
  only when the vendor overwrote it. The assert tick measures **23-25 ms** on
  the device: `usleep` is an external binary that overshoots by ~3 ms, and a
  `cat` in a tick costs ~7 ms more than a builtin read. Hence the rules: no
  `cat` in the tick, no `date` in the tick, one `usleep` per tick.
- The installer's **gate** is why a persisted loop is safe: it runs the loop's
  own self-test on this machine before anything is armed - the tick it actually
  keeps, the node following the target, a vendor write corrected inside one
  tick, and a curve that must come down at 30 °C and reach at least 200 at
  48 °C. A failure leaves no launcher and no `enabled`, exits 2, and the fan
  never leaves the vendor's hands.

### 6.1 Why a loop still races instead of taking the node

Redirecting `/dev/hwmon` to a sink file was built and tested for four seconds:
it works. It is **fail-closed** - we become the only owner, and the one failure
that matters (loop and guard both gone) leaves the fan at its last number until
a reboot. Racing is fail-open: the vendor is always the fallback, and at a
23-25 ms tick the step does not reach the motor (rotor time constant ~0.5 s).
Given "never brick" and "stop the stepping", the race is the correct trade. The
measured floor of that design is one 10-40 ms excursion per vendor second, no
matter how the loop is tuned - which is exactly why the module exists: the only
fix that reaches the motor is the vendor writing *our* number.

### 6.2 `learn`: why a compiled floor is only an assumption

Starting this fan is a probability, not a duty: from a standstill the same fan
started at 36 PWM in one run and sat still at 60 PWM in another. A temperature
controller cannot see a stopped fan with a cool SoC. So `learn` measures the fan
that is fitted - coast to a standstill, then a sweep where every point is its
own cold start, bisection, then cold-starts of candidate duties until one starts
it every time (`--fan-cal-confirm 3`) - and writes `KICK`, `MARG`, `FLOOR`,
`RPM`. The rescue covers a floor that turns out too low: no rotation
(< 300 rpm) for 1 s → duty 0 for 0.5 s → `--fan-kick` 200 every 20 ms until the
tach answers; after five rescues the loop stops trying and holds 255.

Confirmed floors on the bench run 44..58/255; the compiled `--fan-min 72` is
what a machine nobody has calibrated runs on, and it is deliberately above
anything the fan has been measured needing, because a floor that stalls is
louder than the floor that failed to hold. The card labels the band *measured*
or *assumed* accordingly.

---

## 7. Offline verification (run these before a release)

| gate | command | what it proves |
|------|---------|----------------|
| `tools/fan_patch_build.py` | `python tools/fan_patch_build.py` | derives every byte of the hook and the cave from the factory image by name and value, disassembles the result word by word, and runs **40 960** ramp cases against properties P0..P5 |
| `tools/fan_check_patch.py` | `python tools/fan_check_patch.py` | `fanpatch.sh` embeds exactly what the builder derives: cave bytes, hook word, the return being `HOOK+4`, the gap length, the state offset, the patched sha |
| `tools/fan_curve_re.py --check` | `python tools/fan_curve_re.py --check` | re-derives the stock law from `0x279c0` and compares it to the `FAN_LAW_*` the card draws, plus the ramp steps and the invariants `ours <= stock`, parity at the top, `ours == W` at the floor |
| `tools/fan_check_promise.ps1` | `powershell -File tools/fan_check_promise.ps1` | the four files that each spell part of the boot promise (launcher marker, install path, helper name, staging name) agree. Every drift here is silent at compile time and at boot |
| `tools/fan_check_commands.ps1` | `powershell -File tools/fan_check_commands.ps1 [-LocalOnly]` | splices the remote one-liners out of `src/manager.c` the way the preprocessor builds them, measures each against `SSH_CMD_CAP` (4096) and replays the read-only ones on the scanner. A C compiler cannot see that a string is not a valid shell line, and the failure on a scanner is silent |
| `tools/fan_blob_check.c` | `cl /W4 /Fe:build\fanblob.exe tools\fan_blob_check.c && build\fanblob.exe` | the memhook blob's branches and slots (§8) |
| `tools/check_formats.ps1` | `powershell -File tools/check_formats.ps1` | every printf-style call's format matches its argument count - this class of bug is a crash inside `USER32.dll` on the next click, not a compile error |
| `tools/check_eol.ps1` | `powershell -File tools/check_eol.ps1` | no CR in anything the scanner reads, no EOL drift in the tree. A CR in a shell script is a parse error on the device |

Current state: build clean, manager.c warning-free at `/W4`, all eight gates
green, `SCAN_TELE_CMD` at 3 451 characters with 645 of headroom.

---

## 8. memhook mode (advanced, strictly gated)

A separate, older design: one vendor instruction replaced by a branch into a
25-word A64 loop that reads the app's own temperature variable and writes its
own PWM variable, applied through `/proc/<pid>/mem` only - the binary on disk is
never touched. It was written for the factory EXStar 2.1.0-10 profile and is
gated on file size, seven anchor words, a mapped and writable `PT_LOAD` for the
cave, and the factory instruction still being at the hook site; every failure
prints the reason and aborts with zero writes, and after writing it reads
everything back and auto-restores on a mismatch.

The current firmware is **outside** the profile the gate accepts, so this mode
is a refusal rather than a guess - it is kept because `--scanner-fan probe`
writes the report (`fan-snap-<ip>-probe.txt`) from which a profile for a new
build is derived, and `--scanner-fan restore` replays the pre-patch RAM snapshot
saved at `%LOCALAPPDATA%\ExStarHubMods\scanner\fan-snap-<ip>.txt`.

---

## 9. Card and read-outs

The card is one switch plus what the poll measured. Two rules there are load-
bearing rather than cosmetic:

- **The duty read-out is the duty our law or loop holds** (the patched app's
  state bytes, or the loop's state file while a loop of ours is alive), and the
  node's own value only when neither is. The vendor's write is a real value on
  the node for tens of milliseconds at a time, and a read-out that samples the
  node will catch it and flash 40 % against a fan being held elsewhere. A
  read-out that changes for a value that is gone 40 ms later is not reporting
  the fan; it is reporting a race.
- **The row names whoever physically holds the fan** - the module, an installed
  loop, a RAM loop - rather than letting one switch lie about it.

Below the read-outs the card plots duty (%) against the SoC probe as **two
staircases**: the stock one, one segment per whole degree because the law
compares whole degrees, and ours, the same walk through `fanLawOurs()` - the C
mirror of the cave's arithmetic, so it cannot disagree with the device the way a
hand-drawn expected curve does. The law driving the rotor gets the full-stroke,
full-colour line with a halo; the waiting one is dimmed and thinner. Stock is
amber, ours is the accent blue, permanently - the picture never swaps
identities. The honest limit is printed on the plot: the vendor takes the hotter
of *two* probes and this axis can name only the SoC one, so when the node sits
above both staircases the caption says *the other probe is hotter now · the law
takes its max*.

`FANBLOCKED` - no rpm at a high duty - is a physical obstruction: turn the
module off and check the fan.

---

## 10. Safety

- Nothing is ever armed by a side effect. `status`, `apply`, `stop`, `duty`,
  `learn`, `restore` and `probe` work on `/tmp`; only `patch`, `arm`,
  `persist-on` and the installer write anything persistent, each behind a
  confirmation that says what it writes.
- The tool never changes transmit power, regulatory tables, the kernel,
  `inittab`, `rcS` or the bootloader, and never deletes a vendor file. The one
  place a vendor binary changes is `patch`: byte-exact factory gate, factory
  copy kept at `app_tx2.orig`, patched image verified after it lands, and
  `unpatch` reverses under the same gate. Blind file patching, as other "fan
  patch" tools do to flash, is not offered.
- Reboot is always a rollback of the *armed* state (`.bss`), and of the RAM loop
  (`/tmp`). After a reboot a patched file is inert until something arms it -
  either this PC or the scanner's own boot, and the card says which.
- A vendor update rewrites `/etc` (`rootfs.ext4` → `mmcblk0p7`), so the launcher
  is gone and the scanner boots stock; `/userdata` and the calibration survive.
  The poll compares the recorded `app_tx2` sha256 and size with the device and
  says so rather than leaving a surprise for the next boot.

| failure | behaviour |
|---------|-----------|
| the app is killed or the scanner reboots | `.bss` is zero, the law is stock until something arms it |
| the module is armed and something is wrong | the law is the vendor's with a lower floor: hotter always means more air, and at 45 °C both laws ask for 100 % |
| a patched file lands on a foreign build | impossible: the sha gate refuses the swap and `live` refuses the injection |
| the launcher errors at boot | `rcS` forked it, so the failure is ours alone and the boot continues; the fan runs the vendor law |
| `/userdata` missing | the launcher exits 0, the fan runs the vendor law |
| both owners present on flash | neither starts, one `conflict` line in `boot.log`, the fan runs the vendor law |
| power loss | `/tmp` gone, `/userdata` is journaled (`data=journal`), the boot starts fresh |

---

## 11. CLI

```
ExStarModManager.exe --scanner-fan status          # read-only
ExStarModManager.exe --scanner-fan patch-status
ExStarModManager.exe --scanner-fan patch
ExStarModManager.exe --scanner-fan live
ExStarModManager.exe --scanner-fan arm --fan-duty 25
ExStarModManager.exe --scanner-fan disarm
ExStarModManager.exe --scanner-fan rearm
ExStarModManager.exe --scanner-fan persist-on | persist-off | persist-status
ExStarModManager.exe --scanner-fan unpatch
ExStarModManager.exe --scanner-fan stop | apply | duty | learn | restore | probe
ExStarModManager.exe --scanner-fan install | uninstall | purge    # legacy loop

    --fan-duty 25          duty, percent. For `arm` it is the IDLE duty the
                           vendor's law is rescaled from: 18..40, 40 is exact
                           parity with the stock curve. For the RAM loop it is
                           what manual and fixed hold
    --fan-mode shell|memhook          default: shell
    --fan-curve pid|auto|fixed|off|manual
    --fan-start 44 --fan-full 47      hold, and where the duty tops out (°C)
    --fan-min 72 --fan-max 255        duty clamp (legacy loop)
    --fan-poll 200 --fan-release 3000 --fan-slew 20
    --fan-kp 5 --fan-ki 1 --fan-kd 5
    --fan-kick 200 --fan-kick-ms 1500 --fan-stall-ms 1000 --fan-stall-rpm 300
    --scanner-ip 192.168.40.3 (USB) or 192.168.42.3 (Wi-Fi)
```

Requires the scanner reachable and the Windows optional feature **OpenSSH
Client**. The login is the vendor's factory-default account, the same one the
vendor's own PC software uses.

---

## 12. What is not measured

So that "not verified here" means something specific:

- **Two owners on real hardware.** The conflict rule is proven in tmpfs cases
  and by reading the vendor's `rcS`; it has not been booted with both payloads
  on flash.
- **Behaviour across a vendor update with the module armed.** The layout says
  `/etc` is rewritten and `/userdata` is not, and the poll detects the sha
  change, but a real update image has not been run through it.
- **Every other firmware build.** One binary, one sha, one set of offsets. A
  different build is a different law, and the tools refuse it by design; §8
  explains how a profile for a new one is derived.
