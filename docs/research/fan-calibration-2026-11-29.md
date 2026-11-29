# Scanner fan - live measurements, 2026-11-29 (USB NCM)

Device: `root@192.168.40.3`, `app_tx2` 311552 bytes, sha256 `6ff8c9e5...`
(the 2.1.0-10 build, `soc-thermal` as `thermal_zone0`), fan on
`/dev/hwmon/pwm1` (0..255) with the tachometer on `/dev/hwmon/fan1_input`.
Everything here is RAM-only: duties written to the node while the vendor app
kept running, the vendor curve back in charge as soon as the writing stopped.

**This file replaces the version of 29 Nov that claimed a start threshold of
42-44 PWM and a stable floor at 60.** Those numbers were taken while the fan
was still flying down from the vendor's idle duty, so every duty looked like
it started the fan. Measured from a standstill the picture is different, and
the difference is the whole "fan on, fan off, fan on" complaint.

## The node is contested

`app_tx2` writes its own duty to `/dev/hwmon/pwm1` about **once a second**
while it is running. Observed directly: with a script writing 255 every
250 ms, the node read 102 on every fourth sample; the same with the control
loop attached at 200 ms, the vendor's 102 reappeared every 8-10 s and was
corrected on the next tick.

Consequence, and it is the one that matters most: **a duty is a request, not
a state.** Anything that controls this fan has to keep writing, and how often
it writes decides whether the fan sees the duty at all.

| write interval | share of the node | effect |
|---|---|---|
| 250 ms | ~75 % | a stopped fan failed to start **even at 255/255** |
| 120 ms | ~90 % | started |
| 100 ms | ~92 % | started |
| 20 ms  | ~97 % | started within 0.6 s at 150 and at 255 |

## Idle and top

| duty | rpm | note |
|---|---|---|
| 0 | 0 after 2-3.6 s of coasting | the tachometer never reports a clean 0 on the way down |
| 72 | 3700-3900 | our loop's quiet floor |
| 102 | 5834-5848 | the vendor's idle |
| 255 | 13 267-13 563 | top of the curve |

## Duty -> rpm (measured twice, re-asserted at 100 ms, 3.5 s per point)

| duty | rpm run A | rpm run B | duty | rpm run A | rpm run B |
|---|---|---|---|---|---|
| 60 | 2 739 | 2 576 | 180 | 9 950 | 9 861 |
| 84 | 4 455 | 4 545 | 204 | 10 990 | 10 957 |
| 108 | 6 159 | 6 189 | 228 | 11 890 | 11 683 |
| 132 | 7 618 | 7 581 | 252 | 13 385 | 13 149 |
| 156 | 8 766 | 8 943 | 255 | 13 267 | 13 563 |

About 55 rpm per PWM, flattening above 230. The two runs agree to ~2 %, so
the *running* curve is trustworthy even though the *starting* behaviour is
not. The tachometer lags the duty by one to two seconds of fan inertia, which
is why a point is judged on its last reading and not on an average.

## Starting is not a duty, it is a probability

From a standstill, same fan, same machine, minutes apart:

| duty | one run | another run |
|---|---|---|
| 36 | 0 rpm | 992 rpm (turned) |
| 60 | 2 472 rpm | 0 rpm (sat still) |
| 63 | 2 798 rpm | - |
| 255 | started at a 20 ms write rate | 0 rpm for 3 s at a 250 ms write rate |

So between roughly 36 and 61 the answer to "does this duty start this fan" is
decided by the last few seconds of history - how it was stopped, where the
blades came to rest, how fast the node is being re-asserted - and not by the
duty. Any control law that only *asks* for a duty therefore cannot promise
the fan is turning, and a stopped fan with a cool SoC is invisible to a
temperature controller: it would sit at its floor for minutes while the
machine heats.

A fan that is *held* at a duty it cannot start at also stops accepting
duties: with no gap between sweep points it read 0 rpm at 66 and then 0 rpm
at 255 for three full seconds, and started again the moment a mid duty was
applied after the power had been taken away. So "what happens if I raise the
duty" is not a question you can ask a locked fan - the answer is no. Every
sweep point is therefore its own cold start (stop, then apply), which is also
the only question a floor cares about.

That is the measured mechanism of the complaint:

1. the old AUTO floor was 25/255 (10 %), below anything that turns this fan;
2. the fan stopped;
3. the loop kept asking for 25/255 because the SoC was still cool;
4. the SoC warmed until the ramp demanded ~100, the fan started, air moved,
   the temperature fell, the ramp went back to 25, the fan stopped;
5. repeat. Each round is one stop and one start, which is exactly what the
   owner hears.

The old whole-degree ramp made it worse: MIN 25 -> 101 -> 178 -> 255, so
steps of 77 PWM at every boundary.

## Confirmed floors (the same fan, several `learn` runs)

`--scanner-fan learn` stops the fan, sweeps to find where it begins to move
and then **cold-starts candidate duties until one of them starts it every
time**. The last step is the only honest way to get a floor from a fan whose
start is probabilistic.

Runs A to C are the first version of the sweep: one write per point, walked
upward. Two of its numbers were wrong in two different ways - the vendor
overwrote points it was not holding, and a point reached through a motor the
previous point had locked measured the lock, not the start.

| run | sweep shape | bracket (no rotation -> running) | floor confirmed by cold starts |
|---|---|---|---|
| A | walked up | 60 -> 63 (3 PWM) | 70, 2 starts |
| B | walked up | 36 -> 60 | 68, 3 starts |
| C | walked up | nothing below 36 was stalled | 44, 2 starts |
| D | cold start per point | 39 -> 42 (3 PWM) | 58, 2 starts |
| E | cold start per point | turned at every point (no probe yet) | 44, 3 starts |
| F | cold start per point | 36 -> 39 (3 PWM) | 47, 3 starts |
| G | cold start, sweep started high | probed to 24, closed 39 -> 42 | 50, 1 start |
| H | cold start, sweep started high | probed to 24, closed 42 -> 45 | 53, 1 start |

The brackets still disagree - that is the fan, not the test - but the
confirmed floors now land in **44..58** instead of 44..70: walking the duty up
through a motor that had just been held still had been inflating them. The
compiled `FAN_QUIET_DUTY` stays at 72, because it is what a machine that has
never been measured runs on, and a fan that has aged or gathered dust starts
higher than one on the bench; a calibrated machine is handed its own number and
uses it. The loop still kicks a fan it finds standing still, because a duty a
marginal fan happens to accept is not a promise.

Two things about the boundary are worth writing down, both from runs D to F:

- the same duty is a coin toss **at the threshold of the test too**. Duty 36
  read 636 rpm in run E (counted as running) and 562 rpm in run F (counted as
  no rotation against `--fan-cal-run-rpm 600`). Nothing here says "36 is safe"
  or "36 is not"; it says the whole band from about 36 to about 50 is where
  this fan's answer is not decided by the duty, which is exactly why the floor
  comes from repeated cold starts and not from a bracket.
- run E never saw a stall at all, so the sweep's bottom was inside the running
  band and the card would have drawn a band edge nobody had measured. The
  sweep now probes downward when that happens (halving: 18, 9, 4) until the
  wheel stays still, so "no rotation below N" is always something the fan was
  actually seen doing.

## What the measurement costs

With the defaults a full run is about three minutes: eleven sweep points held
3.5 s each, up to three more by bisection, up to three more probing downward,
and up to nine cold starts to confirm a floor - each with its coast-down, which
is what a standstill actually takes on this wheel (1.1 to 1.8 s measured, from
0/255). `learn` prints its own estimate before it starts and the CLI refuses
settings that would run past 300 s; the GUI gives a fan task eight minutes.

Because three minutes is long enough for a window to look hung, the point being
held is left in `/tmp/exstar_fan.cal.prog` while the script runs (`coarse 108
6159`), the poll telemetry carries it as `FP=`, and the card's band line shows
it - *sweeping duties · holding 108/255 · last 6159 rpm*. Verified on the
device during run F.

## The rescue, verified on the device

With the loop attached at its floor (72, fan at ~3 900 rpm), a script held 0
against it for 1.6 s until the fan stopped (340 rpm), then let go:

| t + s | pwm | rpm | kicks |
|---|---|---|---|
| 0.0 | 0 | 340 | - |
| 0.5 | 72 | 236 | - |
| 1.6 | 0 (rescue's dead gap) | 3 213 | 1 |
| 2.1 | 196 | 3 213 | 1 |
| 4.2 | 164 | 9 772 | 1 |
| 9.9 | 72 | 4 101 | 1 |

Detected inside one second, dead gap, kick, and back to the control duty
through the slew limit (20 PWM/s), so the recovery is one long swell and not
a jump. `/tmp/exstar_fan.kicks` counts it, and the card turns the footer
amber when the count is not zero.

## Vendor curve, for comparison (4 busy loops, 40 s)

| SoC | PWM | RPM |
|---|---|---|
| 40.0 | 102 | 5 745 |
| 41.25 | 127 | 6 382 |
| 42.5 | 204 | 8 854 |
| 44.4 | 229 | 11 490 |
| 45.0 | 255 | 12 615-13 889 |

Steps of 25-77 PWM, i.e. the audible stepping. Our loop's slew limit exists
to hide exactly that.

## Idle and load with the loop attached (750 samples at 100 ms)

`--fan-curve pid --fan-start 44 --fan-full 47 --fan-min 72`, four busy loops
for 25 s, then 40 s of cooldown.

| phase | duty | rpm | SoC |
|---|---|---|---|
| idle 10 s | 72 (vendor blips to 102) | 3 524-3 865 | 37.2-38.3 C |
| load 25 s | 72 -> 255 | 3 657-14 200 | 41.3-53.1 C |
| cool 40 s | 255 -> 72 | 3 534-14 217 | 38.3-51.3 C |

- **Samples with the fan stopped: 0.** The old floor of 25 produced a stop
  every few minutes at idle; this run never lost rotation, at idle or after
  being driven to full speed.
- The ramp is a ramp: 76, 80, 84, 88, 92 ... 240, 252, 255 on the way up and
  the same 4 PWM per 200 ms tick on the way down (255 needs ~9 s to reach 72
  again). Nothing approaches the vendor's 25-77 PWM steps.
- The only discontinuities in the trace are the vendor's own writes landing
  between two of our ticks (we hold 72, it writes 102 about once a second;
  during cooldown it wrote 204, 178 and 127 for up to 200 ms). The fan sees
  them for at most one tick and the tachometer never moved more than ~5 %
  because of them - which is what fan inertia means in practice. A
  `--fan-poll 100` halves even that exposure.

## Still unknown

- Whether the alternating-write start failure is the fan's own driver, the
  SoC's PWM IP latching, or both. The rescue (dead gap, then a fast re-assert)
  works, which is what is needed either way.
- How the numbers age. Dust, bearing wear and temperature all move a start
  threshold; that is why the number is measured per machine
  (`/tmp/exstar_fan.cal`: `KICK`, `MARG`, `FLOOR`, `RPM`) instead of being
  baked into a build.
