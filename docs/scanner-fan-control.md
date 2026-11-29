# Smart Fan (`--scanner-fan`)

The scanner's fan is driven by a curve hardcoded inside the vendor app
(`app_tx2`): it idles at 40 % duty (~5 800 rpm) and steps up under load in
jumps of 25-77 PWM, which is the audible stepping. Smart Fan replaces that
behaviour with a smooth loop, **memory-only**: nothing on the scanner's flash
is modified outside `/tmp` (RAM), and a scanner reboot always brings the
factory curve back.

Smart Fan is a **module, not a control panel**. Switched on it runs our loop
in RAM; switched off the vendor owns the fan again. The card shows what the
device says (rpm, duty, mode, the fan's measured band) and offers one action
besides the switch: **Calibrate fan**. There are deliberately no duty sliders
- a duty knob is how the fan got into trouble in the first place.

```
ExStarModManager.exe --scanner-fan status                 # read-only
ExStarModManager.exe --scanner-fan apply                  # attach our loop
ExStarModManager.exe --scanner-fan stop                   # let go
ExStarModManager.exe --scanner-fan learn                  # measure the fan
ExStarModManager.exe --scanner-fan restore                # memhook rollback
ExStarModManager.exe --scanner-fan probe                  # diagnostics report

    --fan-mode shell|memhook    default: shell
    --fan-curve pid|auto|fixed|off   pid is what the switch runs
    --fan-start 44  --fan-full 47    hold, and where the duty tops out (C)
    --fan-min 72  --fan-max 255      duty clamp
    --fan-poll 200                   loop interval, ms
    --fan-slew 20                    max PWM change per second
    --fan-kp 5 --fan-ki 1 --fan-kd 5 trim around the feed-forward curve
    --fan-kick 200 --fan-kick-ms 1500 --fan-stall-ms 1000 --fan-stall-rpm 300
                                   the anti-stall rescue (see below)
    --fan-duty 40                  fixed-mode duty, percent
    --scanner-ip 192.168.40.3 (USB) or 192.168.42.3 (Wi-Fi)
```

Requires: scanner on and reachable, Windows optional feature **OpenSSH
Client**. The login is the vendor's factory-default account used by the
vendor's own PC software.

## What the loop does

A shell script in `/tmp` (`exstar_fan.sh`), one per tick (200 ms):

- reads `thermal_zone0/temp` and filters it (EMA, about four ticks), so a
  one-off spike cannot move the fan;
- feed-forward: `MIN` at `--fan-start`, `MAX` at `--fan-full`, interpolated in
  deci-degrees - not whole degrees, which is what made the old curve step;
- PI trim around that line (integral authority capped at a fifth of the
  span, and it only winds up above the target) plus derivative damping, so a
  scanner that is cooling does not get a fan that is still accelerating;
- a slew limit of 20 PWM/s, three times that above `--fan-full` and eight
  times three degrees past it: the limit exists to hide steps, not to slow
  down an emergency;
- the duty is seeded from whatever `pwm1` holds when the loop starts, so
  attaching never moves the fan in one step.

Everything the loop is, it keeps on the device, not in the ini:
`/tmp/exstar_fan.mode` (`MODE HOLD MAX DUTY`), `/tmp/exstar_fan.state`
(the duty), `/tmp/exstar_fan.kicks` (rescues since boot),
`/tmp/exstar_fan.cal` (the measured band). Telemetry reads them back, so the
card reports what is actually running - set from this GUI, from the command
line, or from another PC.

## The node is contested: why the loop never stops writing

`app_tx2` writes its own duty to `/dev/hwmon/pwm1` about once a second and
last writer wins. A duty on this machine is therefore a request that has to
be repeated, not a state: measured with the loop attached at 72, the vendor's
102 reappears roughly every second and is corrected within one tick; the fan
never changes audibly, because the tachometer moves less than 5 % in the 200
ms it takes. (`--fan-poll 100` halves even that.)

This matters most when the fan is **stopped**: at a 250 ms write rate a
standing fan failed to start even at 255/255, while the same duty written
every 20 ms had it turning in 0.6 s. Full measurements in
[research/fan-calibration-2026-11-29.md](research/fan-calibration-2026-11-29.md).

## The anti-stall rescue

Starting this fan is a probability, not a duty: measured from a standstill,
the same fan started at 36 PWM in one run and sat still at 60 PWM in another,
decided by the last few seconds of history. A temperature controller cannot
see a stopped fan with a cool SoC at all, so the loop also watches the
tachometer:

- no rotation (`--fan-stall-rpm`, 300 rpm) for `--fan-stall-ms` (1 s) is a
  stall;
- the rescue is a blocking phase written every 20 ms: 0 for half a second (a
  stalled fan's own driver has to see the power taken away before it will try
  again), then `--fan-kick` (200) until the tachometer answers, at most
  `--fan-kick-ms`;
- the duty then returns to the control law through the usual slew limit, so a
  rescue is one swell rather than a jump;
- rescues are counted in `/tmp/exstar_fan.kicks`. A floor that rescues is a
  floor that is too low, and the card says so in amber. After five the loop
  stops trying and holds `MAX`: at that point the fan is not coming back and
  the SoC needs whatever air it can still get.

Verified on the device: a fan held stopped against the loop for 1.6 s was
detected inside one second, restarted by the rescue, and returned to its
floor over ~8 s.

## Calibrate fan (`--scanner-fan learn`)

Because the start duty is not repeatable, a compiled constant is only an
assumption. `learn` measures the fan that is actually fitted:

1. stops our loop, notes the duty on the node and puts it back on exit;
2. brings the fan to a standstill (a start duty measured while the wheel is
   still flying down from the vendor's idle is not a start duty at all);
3. sweeps the duty range, and every point is **its own cold start**: the
   power is taken away, then the duty is re-asserted every 40 ms for the
   point's whole duration and judged on its last tachometer reading (the tach
   lags the duty by a second or two of fan inertia);
4. bisects inside the no-rotation/running bracket, one cold start per point,
   and if the sweep never saw a stall it **probes downward** (halving: 18, 9,
   4) until the wheel stays still, so "no rotation below N" is always a
   measurement and never an extrapolation off the bottom of the sweep;
5. **cold-starts candidate duties until one of them starts the fan every
   time** (`--fan-cal-confirm 3`, raised by `--fan-cal-raise 8` when one
   fails). The bracket alone would be too low: it is a single observation of
   a coin toss.

Step 3 is a cold start and not a walk up the duty range because of what the
device did to the first version of this test: a fan *held* at a duty it cannot
start at stops accepting duty at all - it read 0 rpm at 66/255 and then 0 rpm
at 255/255 for three full seconds, and started again the moment a mid duty was
applied after the power had been taken away. "Would this fan start at 48?" is
the only question a floor cares about, and it is not a question you can ask a
locked fan. It is also why a measurement costs a coast-down per point.

The result is left in `/tmp/exstar_fan.cal` as `KICK` (no rotation below
this), `MARG` (top of the coin-toss band), `FLOOR` (confirmed by cold
starts), `RPM` (what that floor turns). The card draws its band from those
numbers and marks it "measured"; until a machine has been measured it draws
the compiled constants and says "assumed". `apply` then never asks for less
than the measured floor.

The compiled `--fan-min 72` sits on purpose above anything the fan on the bench
has been measured needing - its confirmed floors run 44..58/255. It is what a
machine nobody has ever calibrated runs on, and a floor that turns out too low
is not quiet: the rescue restarts a standing fan with a strong kick, which is
louder than the floor that failed to hold it. A lower number is *earned* by
calibrating, per machine - on the bench that earned 50/255 at ~1 800 rpm where
the vendor idles at 102 and ~5 800 rpm.

While the measurement runs, the point being held is left in
`/tmp/exstar_fan.cal.prog` (`coarse 48 1539`), the poll telemetry carries it
as `FP=` and the card's band line becomes *sweeping duties · holding 48/255 ·
last 1539 rpm* in the accent colour - a measurement is minutes long and a
window that says nothing for minutes is indistinguishable from a window that
hung. `stop` and `apply` clear that file, so an interrupted ssh cannot leave
a card stuck in its measuring state.

```
    --fan-cal-start 36 --fan-cal-stop 255 --fan-cal-step 24
    --fan-cal-wait 3500 --fan-cal-res 3 --fan-cal-rest 0
    --fan-cal-run-rpm 600 --fan-cal-margin 8 --fan-cal-confirm 3
    --fan-cal-raise 8 --fan-cal-quiet-rpm 0 --fan-cal-apply keep|no|yes
```

A calibration is audible by design and takes about 200 s with the defaults -
11 sweep points, up to three more by bisection, then up to nine cold starts,
each with its coast-down. The CLI refuses settings it estimates past 300 s and
the GUI gives a fan task eight minutes. `--fan-cal-apply no`
measures without touching the loop; `keep` (the default) re-attaches the loop
only if one was running.

## memhook mode (advanced, strictly gated)

The in-process control loop designed for the factory EXStar 2.1.0-10
`app_tx2`: one vendor instruction is replaced by a branch into a 25-word A64
loop in a code cave; it reads the app's own temperature variable and writes
the app's own PWM variable, then returns so the app re-executes the untouched
instruction behind the hook. Applied through `/proc/<pid>/mem` of the running
process only - the binary on disk is never touched.

The file on the current firmware (311 552 bytes, sha256 `6ff8c9e5...`) is
outside the profile the gate accepts, so shell mode is what runs today; the
gate exists to make that a refusal rather than a guess. Before anything is
written it verifies file size, seven anchor words, that the cave lies in a
mapped and writable `PT_LOAD`, and that the hook site still holds the factory
instruction; every failure prints the reason and aborts with zero writes, and
after writing it reads everything back and auto-restores on a mismatch. The
pre-patch RAM is saved to
`%LOCALAPPDATA%\ExStarHubMods\scanner\fan-snap-<ip>.txt`;
`--scanner-fan restore` replays it, and a reboot also reverts.
`--scanner-fan probe` writes the report (`fan-snap-<ip>-probe.txt`) a profile
for a new build is derived from.

## Safety

- apply while idle is recommended (the loop survives scanning, but rebooting
  a device mid-scan is how you test rollback, not how you finish a scan);
- `FANBLOCKED` - no RPM at a high duty - is a physical obstruction: stop the
  module and check the fan;
- a floor inside the coin-toss band is survivable (the rescue covers it) but
  wrong: run Calibrate fan;
- the tool never changes transmit power, regulatory tables or any vendor
  binary, and the file-patching "fan patch" modes other tools write to flash
  are not offered here.
