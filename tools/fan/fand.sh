#!/bin/bash
# ExStar Silent Fan - persistent control loop (PROTOTYPE 2026-11-30).
#
# This is the loop the design in docs/scanner-fan-control.md ("Persistent
# mode") describes, written to be run from /tmp on the device first: nothing
# here belongs to /userdata or /etc yet, and the vendor app stays the fallback
# owner of the node at every moment.
#
# Control law: identical to the shipped RAM loop (src/manager.c,
# fanBuildLoopScript): EMA temperature filter, the floor holding up to TGT with
# MAX at FULL, PI trim with a capped integral, derivative damping, a slew limit
# that scales with heat, the vendor out-rank rule, and the anti-stall rescue.
#
# Structure: the assert tick IS the main loop (the RAM loop is the reverse: a
# 200 ms loop with a 40 ms hold burst inside a manual mode).
#   assert tick (20 ms requested, 23-25 ms measured floor): read pwm1, write
#     the held duty back only when the vendor overwrote it.
#   control tick (CTRL x assert ticks): mode file, temperature, curve+PI,
#     stall check, state file.
# Rules, from the measurements in docs/research/fan-ownership-recon-2026-11-30.md:
#   no `cat` and no `date` inside the tick - both are forked binaries (~7 ms,
#   ~8 ms) and the whole budget is ~23 ms; node reads are `read X < file`.
#   `date` is forked once per STAT_EVERY assert ticks and that is the tick
#   meter: the loop always reports the period it actually keeps.
#
# Usage:
#   fand run               start the loop in the background (detached)
#   fand manual DUTY       type a duty (hand-editing mode does the same)
#   fand auto              release a typed duty back to the curve
#   fand stop              hand the fan back to the vendor, exit
#   fand status            one line: duty, rpm, temp, tick, mode, corrections
#   fand selftest [secs]   the installer's gate, two phases: 1) the loop runs
#                          for a while in the foreground and reports the tick it
#                          actually keeps (non-zero if it cannot keep up or is
#                          not sleeping), 2) the curve is driven against a
#                          temperature file the test writes, and the duty has to
#                          come down at 30 C and reach the top of its range at
#                          48 C. A gate that only measures time passes a loop
#                          that cannot move the fan
#   fand log [n]           last n log lines
#   fand version           "exstar-fand 1" - what the boot launcher asks the
#                          payload before it will run it
#
# All state lives under $DIR. On the prototype DIR=/tmp/exstar.fand; the
# installed loop will use /userdata/exstar/fan.

# Everything the loop keeps lives next to the script: /tmp/exstar.fand while it
# is a prototype on the bench, /userdata/exstar/fan once installed. A path the
# script finds for itself cannot disagree with the path it was installed to, and
# FAND_DIR still overrides it (the tests and the launcher use that).
SELFDIR=${0%/*}
[ "$SELFDIR" = "$0" ] && SELFDIR=$PWD
DIR=${FAND_DIR:-$SELFDIR}
CONF=$DIR/conf
MODEF=$DIR/mode
STATE=$DIR/state
PIDF=$DIR/pid
LOGF=$DIR/log
TICKF=$DIR/tick
KICKF=$DIR/kicks

# The fan's attributes. Left empty on purpose: see resolve_nodes.
PWM=; RPMF=; HWNAME=pwmfan
TEMPF=/sys/class/thermal/thermal_zone0/temp

# defaults: what a machine nobody ever calibrated runs on. Earned floors from
# calibration land in conf (measured floors on the bench: 44..58/255).
#
# Everything here is the SHIPPED loop's number, in the shipped loop's units
# (src/manager.c, fanBuildLoopScript), so the two loops answer the same way:
#   TGT/FULL  deci-degrees; the floor holds up to TGT, MAX is reached at FULL
#   KP        PWM per deg C x10 (the law divides by 10)  -> 0.5 PWM/deg C
#   KI/KD     PWM per deg C/s, scaled by the control period
#   SLEW_PS   PWM per second, divided into the control period
#   TRIM      integral authority in milli-PWM, a fifth of the duty span
# Time is always given in MILLISECONDS and derived into ticks below. REL and
# HAND used to be one number counted in two different bases, which is the
# oldest bug there is: REL is control periods, HAND is assert ticks.
MODE=pid; TGT=450; FULL=470; MIN=72; MAX=255; DUTY=-1
KP=5; KI=1; KD=5; TRIM=-1; SLEW_PS=20
TICK=20000                                       # us; measures 23-25 ms here
CTRL=10                                          # control every CTRL ticks
REL_MS=3000; HAND_MS=3000; STALL_MS=1000; KICK_MS=2000
RUN=300; KICKD=200; DMIN=0
STAT_EVERY=50                                    # tick-meter period
# A node that differs from what we hold is NOT automatically a vendor write:
# while the loop is ramping, it differs because of our own last write. Vendor
# traffic is counted, and the vendor's duty learned, only after the loop has
# held one value for HOLD_MIN ticks. Without this the loop chases its own
# ramp: measured on 2026-11-30, a manual 35 drove V to the loop's own 141 and
# the floor climbed with it - a self-inflicted ratchet, and 170 "vendor
# writes" a second that were all ours.
HOLD_MIN=5
LOG_EVERY=43                                     # ~1 log line/s while ramping
# The process we are taking the fan away from. `vproc` names it (conf), `vwait`
# says how long to wait for it at boot. Both exist because of the first real
# boot, 2026-11-30: the launcher ran at boot+14 s and `app_tx2` at boot+15 s, so
# the loop's seed was the pwm driver's own default (150 on this machine) and not
# a duty anybody had asked for - the hand-over took it, the floor of the whole
# session became 128, and the fan sat above the vendor's 102 until the next
# restart. See the hand-over block. Empty means "no vendor process to wait for".
VPROC=${FAN_VENDOR_PROC:-/shining3d/app_tx2}
VWAIT=${FAN_VENDOR_WAIT:-120}

num() { case "$1" in ''|*[!0-9]*|-[0-9]*) return 1 ;; *) return 0 ;; esac; }

# Where the fan lives. The vendor's `/dev/hwmon` is a symlink its udev rule
# makes (/etc/udev/rules.d/99-pwm-fan.rules matches SUBSYSTEM=="hwmon",
# ATTR{name}=="pwmfan" and runs `ln -s /sys$devpath /dev/hwmon`), and it is not
# something to wait for: on the boot measured 2026-11-30 the sysfs device was
# there from +0 s while the symlink's own mtime read +9m49s. The hwmon NUMBER is
# not stable either - it is handed out in probe order, so `hwmon5` today can be
# another number after a kernel or dtb change. Match the name the driver
# publishes, which is what the vendor's own rule matches on, and fall back to
# the vendor's link only if nothing matched. A path named in conf wins.
resolve_nodes() {
  local H N
  [ -n "$PWM" ] && return 0
  for H in /sys/class/hwmon/hwmon*; do
    read N 2>/dev/null < "$H/name" || continue
    [ "$N" = "$HWNAME" ] || continue
    [ -f "$H/pwm1" ] || continue
    PWM=$H/pwm1; RPMF=$H/fan1_input; NODESRC=$H
    return 0
  done
  if [ -f /dev/hwmon/pwm1 ]; then
    PWM=/dev/hwmon/pwm1; RPMF=/dev/hwmon/fan1_input; NODESRC=/dev/hwmon
    return 0
  fi
  NODESRC=none
  return 1
}

load_conf() {
  # derive runs on BOTH paths. A machine with no conf is the machine a freshly
  # installed loop meets first, and when only the parse was guarded the derived
  # times stayed empty: `[ $HT -ge "" ]` is an error, not a comparison, so the
  # loop could never leave hand-over and never wrote anything at all.
  local L K V
  if [ -f "$CONF" ]; then
    while IFS= read -r L || [ -n "$L" ]; do
      case "$L" in ''|\#*) continue ;; esac
      K=${L%%[ =]*}; V=${L#*[ =]}
      case "$K" in
        mode) MODE=$V ;;  tgt) TGT=$V ;;   full) FULL=$V ;;
        min)  MIN=$V ;;   max) MAX=$V ;;   duty)  DUTY=$V ;;
        kp)   KP=$V ;;    ki)  KI=$V ;;    kd)    KD=$V ;;    trim) TRIM=$V ;;
        slew) SLEW_PS=$V ;; tick) TICK=$V ;; ctrl) CTRL=$V ;;
        run)  RUN=$V ;;   kick) KICKD=$V ;;
        rel_ms) REL_MS=$V ;;   hand_ms) HAND_MS=$V ;;
        stall_ms) STALL_MS=$V ;; kick_ms) KICK_MS=$V ;;
        hold_min) HOLD_MIN=$V ;; log_every) LOG_EVERY=$V ;;
        stat_every) STAT_EVERY=$V ;;
        pwm)  PWM=$V ;;    rpm)  RPMF=$V ;;  temp) TEMPF=$V ;;
        hwname) HWNAME=$V ;;
        # which process owns the fan before us, and how long the hand-over waits
        # for it at boot. A machine with no vendor app names `vproc` empty and the
        # loop takes its seed at once instead of waiting
        vproc) VPROC=$V ;;  vwait) VWAIT=$V ;;
      esac
    done < "$CONF"
  fi
  # the self-test asks for its own meter cadence, through the environment
  # because loop() reads the conf again and would otherwise put the installed
  # (slower) cadence back
  [ -n "$FAND_STAT_EVERY" ] && STAT_EVERY=$FAND_STAT_EVERY
  # the self-test also runs the curve against a temperature file it writes
  [ -n "$FAND_TEMPF" ] && TEMPF=$FAND_TEMPF
  valid_conf
  derive
}

# A conf that says something impossible must not turn into a loop that quietly
# does nothing. Every correction is logged, because a silent one is how this
# project's worst bug almost shipped: the installer's own default conf had a
# `mode 450 470 72 -1` line in the MODE FILE's format, which parses into
# MODE="450 470 72 -1". The loop came up, kept a 24 ms tick, corrected the
# vendor a dozen times and passed the gate - while holding the floor forever,
# because a mode the law does not know takes the PI branch never. Alive,
# measuring itself, and unable to speed the fan up. Values are corrected to
# what the compiled defaults are, and the reason goes in the log.
valid_conf() {
  case "$MODE" in pid|auto|manual|fixed|off) ;; *)
      say "conf: mode=[$MODE] is not pid auto manual fixed off, using pid"; MODE=pid ;;
  esac
  num "$TGT"     || { say "conf: tgt=$TGT is not a number, using 450";  TGT=450; }
  num "$FULL"    || { say "conf: full=$FULL is not a number, using 470"; FULL=470; }
  num "$MIN"     || { say "conf: min=$MIN is not a number, using 72";   MIN=72; }
  num "$MAX"     || { say "conf: max=$MAX is not a number, using 255";  MAX=255; }
  num "$KP"      || { say "conf: kp=$KP is not a number, using 5";      KP=5; }
  num "$KI"      || { say "conf: ki=$KI is not a number, using 1";      KI=1; }
  num "$KD"      || { say "conf: kd=$KD is not a number, using 5";      KD=5; }
  num "$SLEW_PS" || { say "conf: slew=$SLEW_PS is not a number, using 20"; SLEW_PS=20; }
  num "$TICK"    || { say "conf: tick=$TICK is not a number, using 20000"; TICK=20000; }
  num "$CTRL"    || { say "conf: ctrl=$CTRL is not a number, using 10"; CTRL=10; }
  num "$RUN"     || { say "conf: run=$RUN is not a number, using 300";  RUN=300; }
  num "$KICKD"   || { say "conf: kick=$KICKD is not a number, using 200"; KICKD=200; }
  # the shape of the curve: TGT under FULL, MAX over MIN, the duties inside 0..255.
  # An inverted pair is a hand-edit or a bad calibration, and it makes the law
  # drive the fan DOWN as the machine gets hot
  if [ "$FULL" -le "$TGT" ]; then
    say "conf: full=$FULL is not above tgt=$TGT, using $((TGT + 20))"; FULL=$((TGT + 20))
  fi
  [ "$MAX" -lt "$MIN" ] && { say "conf: max=$MAX is below min=$MIN, using 255"; MAX=255; }
  [ "$MIN" -lt 0 ]   && { say "conf: min=$MIN is negative, using 0";   MIN=0; }
  [ "$MAX" -gt 255 ] && { say "conf: max=$MAX is above 255, using 255"; MAX=255; }
  [ "$TICK" -lt 5000 ]  && { say "conf: tick=$TICK is below 5 ms, using 5000"; TICK=5000; }
  [ "$TICK" -gt 500000 ] && { say "conf: tick=$TICK is above 500 ms, using 500000"; TICK=500000; }
  [ "$CTRL" -lt 1 ]  && { say "conf: ctrl=$CTRL is below 1, using 1"; CTRL=1; }
  # a boot with no vendor app at all is a real machine (a bench board, a unit
  # where the app crashed at start), so the wait is bounded rather than infinite -
  # but 120 s of silence before a fan starts moving is a long time to be warm
  [ "$VWAIT" -lt 5 ] && { say "conf: vwait=$VWAIT is below 5, using 10"; VWAIT=10; }
  # a slew of 0 is a loop that can never change the duty: it keeps a tick, it
  # corrects the vendor, and it is deaf. `num` lets it through, so it needs its
  # own bound - the gate would then fail it for a reason the user cannot read
  [ "$SLEW_PS" -lt 1 ] && { say "conf: slew=$SLEW_PS would pin the duty, using 20"; SLEW_PS=20; }
  case "$DUTY" in
    -1|''|*[!0-9]*) [ "$DUTY" != -1 ] && { say "conf: duty=$DUTY is neither -1 nor a number, using -1"; DUTY=-1; } ;;
      *) [ "$DUTY" -gt "$MAX" ] && { say "conf: duty=$DUTY is above max=$MAX, using $MAX"; DUTY=$MAX; } ;;
  esac
  return 0
}

# milliseconds -> ticks, in the base each rule is counted in. Called after the
# conf is read and after every mode-file parse, because both can move MIN, and
# TRIM is a fraction of the duty span. All of it is arithmetic: no fork, so it
# costs nothing in the tick.
derive() {
  CPM=$((CTRL * TICK / 1000)); [ "$CPM" -lt 1 ] && CPM=1     # control period, ms
  SLEW=$((SLEW_PS * CPM / 1000)); [ "$SLEW" -lt 1 ] && SLEW=1
  [ "$TRIM" -lt 0 ] && TRIM=$(((MAX - MIN) * 1000 / 5))
  [ "$TRIM" -lt 1000 ] && TRIM=1000
  REL=$((REL_MS / CPM)); [ "$REL" -lt 3 ] && REL=3            # control periods
  HAND=$((HAND_MS * 1000 / TICK)); [ "$HAND" -lt 10 ] && HAND=10
  STALL=$((STALL_MS / CPM)); [ "$STALL" -lt 2 ] && STALL=2    # control periods
  KICKT=$((KICK_MS * 1000 / TICK))                            # assert ticks
}

say() { echo "$(date '+%H:%M:%S') $*" >> "$LOGF"; }

# write the held duty and remember it - the only place pwm1 is written. LH
# counts our writes; HOLD restarts, because from this tick on the node holds
# what we put there and a difference is no longer evidence about the vendor.
setduty() { echo "$1" > "$PWM" 2>/dev/null; D=$1; HOLD=0; LH=$((LH + 1)); echo "$D" > "$STATE"; }

# stall rescue, same shape as the shipped loop: take the power away first (a
# stalled fan's driver will not try again until you do), then KICKD until the
# tach answers. The vendor has no rescue at all: measured 2026-11-30, it
# resumed at 102 with the fan standing at 0 rpm.
rescue() {
  local j=0 r
  say "rescue: stalled, power off"
  while [ $j -lt 25 ]; do echo 0 > "$PWM" 2>/dev/null; usleep 20000; j=$((j+1)); done
  j=0
  while [ $j -lt "$KICKT" ]; do
    echo "$KICKD" > "$PWM" 2>/dev/null
    if [ $((j % 15)) -eq 0 ]; then
      read r 2>/dev/null < "$RPMF"
      num "$r" || r=0
      [ "$r" -ge "$RUN" ] && break
    fi
    usleep 20000; j=$((j+1))
  done
  say "rescue: kick ended at rpm=${r:-?}"
  # KCNT is global on purpose: control() decides on it and bash would not
  # let a function increment its own local and have the caller see it
  KCNT=$((KCNT + 1)); echo "$KCNT" > "$KICKF"
}

control() {
  local M A B C E P DM OUT BASE S2 r zskip
  # the mode file is re-read every control tick: `fand manual 35` moves a
  # running loop without restarting it.
  if [ -f "$MODEF" ]; then
    read M 2>/dev/null < "$MODEF"
    set -- $M
    num "$2" || { [ -z "$1" ] || say "mode: bad hold $2"; }
    if [ -n "$1" ] && [ -n "$2" ] && [ "$2" -gt 99 ] 2>/dev/null \
       && [ -n "$3" ] && [ "$3" -gt "$2" ] 2>/dev/null \
       && [ -n "$4" ] && [ "$4" -ge 0 ] 2>/dev/null && [ "$4" -le "$MAX" ] 2>/dev/null; then
      MODE=$1; TGT=$2; FULL=$3; MIN=$4
      if [ -n "$5" ] && { [ "$5" = -1 ] || { num "$5" && [ "$5" -ge 0 ] && [ "$5" -le "$MAX" ]; }; }; then
        DUTY=$5
      fi
      # the mode file carries the floor, and TRIM and the slew are derived from
      # the floor and the periods, so re-derive it here too
      derive
    fi
  fi
  read T 2>/dev/null < "$TEMPF"
  if num "$T"; then
    if [ -z "$TF" ]; then TF=$T; TP=$T; else TF=$((TF + (T - TF) / 4)); fi
    TD=$(((TF + 50) / 100))
  fi
  # a typed duty is in charge while the SoC stays at or below the hold
  # temperature; above it the curve out-ranks the typed number
  MNL=0
  if [ "$MODE" = manual ] && [ -n "$TD" ] && [ "$TD" -le "$TGT" ]; then MNL=1; fi
  # the vendor's last request out-ranks our floor, never the other way round
  F=$MIN
  if [ "$MNL" = 1 ]; then
    F=$DUTY
  elif [ "$MODE" = manual ] || [ "$MODE" = fixed ]; then
    F=$DUTY
    if [ "$V" -gt "$F" ]; then F=$((V + 1)); [ "$F" -gt "$MAX" ] && F=$MAX; fi
  elif [ "$MODE" = pid ] || [ "$MODE" = auto ]; then
    if [ "$V" -gt 0 ]; then
      if [ "$VN" -ge "$REL" ] && [ "$V" -lt "$MAX" ]; then V=0; VN=0
      else VN=$((VN + 1)); fi
    fi
    if [ "$V" -gt "$F" ]; then F=$((V + 1)); [ "$F" -gt "$MAX" ] && F=$MAX; fi
  fi
  [ "$F" -gt "$MAX" ] && F=$MAX
  # (no { } groups below: a group is a subshell in bash, and OUT/BASE written
  # in one would be invisible to the caller - which is how the first version
  # of this loop logged a base it could no longer see)
  if [ -z "$TD" ]; then
    OUT=$F
  elif [ "$MODE" = fixed ]; then
    OUT=$DUTY
  elif [ "$MODE" = off ]; then
    OUT=$MIN
  else
    # the shipped curve, not a linear feed-forward: the floor holds up to TGT,
    # the PI term is what lifts the duty through the TGT..FULL band, and FULL
    # is where it tops out. Interpolating F..MAX over a wider band was the
    # prototype's own idea and it is wrong to keep quietly: it answers a
    # different question than the loop the user already listened to.
    # the three branches exactly as the shipped loop has them. The MIN clamp
    # belongs to the middle band ONLY: applying it below TGT made a typed duty
    # of 60 stop at the floor 72, so the card said one number and the fan did
    # another - the one thing the typed field exists to find out
    if [ "$TD" -le "$TGT" ]; then
      BASE=$F
    elif [ "$TD" -ge "$FULL" ]; then
      BASE=$MAX
    else
      BASE=$F
      [ "$MIN" -gt "$BASE" ] && BASE=$MIN
    fi
    if [ "$MODE" = pid ]; then
      E=$((TD - TGT))
      P=$((E * KP / 10))
      DM=$(((TP - TF) * KD * 1000 / CPM))
      if [ "$E" -gt 0 ]; then I=$((I + E * KI * CPM / 10))
      else                     I=$((I + E * KI * CPM / 20)); fi
      [ "$I" -lt 0 ] && I=0
      [ "$I" -gt "$TRIM" ] && I=$TRIM
      OUT=$((BASE + P + (I + DM) / 1000))
    else
      OUT=$BASE
    fi
  fi
  [ "$OUT" -lt "$F" ] && OUT=$F
  [ "$OUT" -gt "$MAX" ] && OUT=$MAX
  # the slew: the node never sees a step, only the ramp. Up fast when the
  # SoC is hot, down at the same gentle rate whatever the reason was.
  S2=$SLEW
  if [ -n "$TD" ]; then
    [ "$TD" -ge "$FULL" ] && S2=$((SLEW * 3))
    [ "$TD" -ge $((FULL + 50)) ] && S2=$((SLEW * 8))
  fi
  [ "$OUT" -gt $((D + S2)) ] && OUT=$((D + S2))
  [ "$OUT" -lt $((D - S2)) ] && OUT=$((D - S2))
  [ "$OUT" -gt "$MAX" ] && OUT=$MAX
  # stall: a typed duty below the floor that stops the fan is the reading
  # that was asked for, not a fault; at or above it, a stopped fan is the
  # lock a low duty leaves behind and the rescue has to beat it.
  zskip=0
  if [ "$MNL" = 1 ] && [ "$DUTY" -lt "$MIN" ]; then zskip=1; Z=0; fi
  if [ "$RUN" -gt 0 ] && [ "$zskip" = 0 ]; then
    read r 2>/dev/null < "$RPMF"
    if   ! num "$r"; then Z=0
    elif [ "$r" -lt "$RUN" ]; then Z=$((Z + 1))
    else Z=0; fi
    if [ "$Z" -ge "$STALL" ]; then
      Z=0
      if [ "$KCNT" -lt 5 ]; then rescue; OUT=$KICKD
      else OUT=$MAX; say "rescue: 5 kicks used, holding MAX"; fi
    fi
  fi
  # one log line per LOG_EVERY ticks (about a second), plus every real event.
  # A ramp moves the duty every control tick, and on /userdata the log is
  # flash: the first version wrote 5 lines a second, which is wear for noise.
  CHG=0
  [ "$OUT" != "$D" ] && CHG=1
  if [ "$MODE" != "$pMODE" ] || [ "$MNL" != "$pMNL" ] || [ "$F" != "$pF" ]; then CHG=1; fi
  if [ "$CHG" = 1 ] && { [ $((CTICK % LOG_EVERY)) -eq 0 ] || [ "$pMODE" != "$MODE" ] ||
     [ "$pMNL" != "$MNL" ] || [ "$pF" != "$F" ]; }; then
    say "duty=$OUT want=${BASE:-$OUT} mode=$MODE mn=$MNL temp=${TD:-?} floor=$F v=$V"
  fi
  pMODE=$MODE; pMNL=$MNL; pF=$F
  if [ "$CHG" = 1 ]; then setduty "$OUT"; fi
  CTICK=$((CTICK + 1))
  TP=$TF
}

# the tick meter: what one tick of this loop costs on this machine, averaged
# over a window and published for `status` and the self-test. `date +%s%N` is
# nanoseconds and the field says microseconds, because TICK is written in
# microseconds and that is what the self-test compares against - the first
# version printed ns under this label and failed a healthy 24 ms loop for being
# "23 892 775 us"
meter() {
  local MT1
  [ "${NSTAT:-0}" -gt 0 ] || return 0
  MT1=$(date +%s%N)
  # `us` and `ticks` are the window; the rest are totals since the loop started,
  # and the field names say so, because a cumulative number in a per-window
  # column reads like a rate
  echo "us=$(( (MT1 - MT0) / NSTAT / 1000 )) ticks=$NSTAT vendor_writes_total=$VSAW write_gap_ticks=$MAXGAP dirty_intervals=$VDIRTY corr_total=$COR pid=$$" > "$TICKF"
  MT0=$MT1; NSTAT=0
}

loop() {
  mkdir -p "$DIR" || exit 1
  # the meter describes THIS loop or nothing. Without this delete, a `status` in
  # the seconds before the first window flushes prints the previous loop's numbers
  # under this loop's pid: measured 2026-11-30, a loop eight seconds old reported
  # `vendor_writes_total=1503`, which had been the boot loop's 25 minutes. The pid
  # stamped into the line is the other half of the rule: `status` shows the meter
  # only when it belongs to the live loop
  rm -f "$TICKF"
  load_conf
  # refusing to start is the safe answer to a fan we cannot find, and it has to
  # come before the pid file: a loop that claims to be running while it holds
  # nothing is the worst of both worlds
  if ! resolve_nodes; then
    echo "$0: no fan node named $HWNAME in /sys/class/hwmon and no /dev/hwmon: not starting" >&2
    say "abort: no fan node (hwname=$HWNAME)"
    exit 1
  fi
  # never run two loops: they would fight over the node and over the stat files,
  # and the log would blame each other's writes on the vendor. Measured with two
  # of them running: one held 103, the other 141, each wrote the tick and state
  # files, and corr_total climbed by 240 in six seconds while each one blamed the
  # other for the vendor's writes.
  #
  # Taking over is what the owner means by "start it again", so this does not
  # refuse to run; it replaces the others - but only processes the scan names as
  # this instance's loop, never a number read out of a file.
  for OLDP in $(find_loops); do
    [ "$OLDP" = "$$" ] && continue
    say "taking over from pid=$OLDP"
    kill "$OLDP" 2>/dev/null
  done
  # time for the killed loops to run their trap and hand the duty back. What
  # survives 500 ms and two looks 300 ms apart is not a fork on its way out, and
  # it is named here and the start is REFUSED: two writers of one node is the one
  # fault this section exists to prevent - measured, two of them holding 103 and
  # 141 flickered the fan and each blamed the other's writes on the vendor (240
  # corrections in six seconds). Not starting leaves the fan with whoever is
  # asserting it, which after a stop is the vendor within ~1 s: the quiet,
  # recoverable direction. A refusal that only logs and starts anyway is what this
  # said until 2026-11-30, when a run logged `still there` and started next to it.
  usleep 500000
  STRAY=$(stable_loops | tr '\n' ' ')
  if [ -n "$STRAY" ]; then
    say "not starting: would not take over, still there:$STRAY"
    echo "loop: another loop of $DIR will not stop ($STRAY); not starting a second writer" >&2
    exit 1
  fi
  OLDP=$(cat "$PIDF" 2>/dev/null)
  if [ -n "$OLDP" ] && [ "$OLDP" != "$$" ] && [ -d "/proc/$OLDP" ] && ! is_loop "$OLDP"; then
    # the file names something alive that is not ours - most often a number the
    # kernel handed out after our loop died without cleaning up. Killing it would
    # be app_tx2, and that is the side effect this loop must never have
    say "pid file names pid=$OLDP, not this loop: leaving it alone"
  fi
  echo $$ > "$PIDF" || exit 1
  # the trap gives the pid file up only if it still names us. After a take-over
  # (this loop's pid is in the file, then a new loop writes its own) a TERM here
  # would delete the NEW loop's claim and make a live process invisible to
  # `status` and `stop` - which is how two loops end up running against each other
  trap 'echo "stop" >> "$LOGF" 2>/dev/null
        RP=$(cat "$PIDF" 2>/dev/null)
        [ "$RP" = "$$" ] && rm -f "$PIDF"
        exit 0' INT TERM
  read D 2>/dev/null < "$PWM";  num "$D" || D=$MIN     # seed from the node
  [ "$D" -lt "$DMIN" ] && D=$DMIN
  [ "$D" -gt "$MAX" ] && D=$MAX
  T=; TF=; TP=; TD=; I=0; Z=0
  V=0; VN=0; H=1; HT=0                                 # hand-over: wait for the vendor
  SEEN=0; HW=0                                         # vendor process seen? ticks waited
  VCKT=$((1000000 / TICK)); [ "$VCKT" -lt 1 ] && VCKT=1
  VWAITT=$((VWAIT * 1000000 / TICK))
  # a bounded run (the self-test) must not spend its whole budget waiting for a
  # vendor that is not there: give it half, so a gate that fails says "never
  # wrote" rather than timing out in the wait
  [ -n "$MAXT" ] && [ "$VWAITT" -gt $((MAXT / 2)) ] && VWAITT=$((MAXT / 2))
  COR=0; MAXCOR=0; RUNS=0; VSAW=0                      # vendor traffic
  VTK=0; DIRTY=0; VDIRTY=0; MAXGAP=0                   # see MAXGAP below
  HOLD=$HOLD_MIN; LH=0                                 # hold state, our writes
  CTICK=0; pMODE=; pMNL=; pF=                          # log throttling
  read KCNT 2>/dev/null < "$KICKF"; num "$KCNT" || KCNT=0
  MT0=$(date +%s%N); MC=0; AC=0; NSTAT=0
  say "start: dir=$DIR node=$PWM($NODESRC) tick=${TICK}us control=${CPM}ms mode=$MODE min=$MIN tgt=$TGT full=$FULL duty=$DUTY seed=$D rel=$REL hand=$HAND stall=$STALL kickt=$KICKT"
  while :; do
    # the self-test bounds itself: MAXT ticks, counted here so that hand-over
    # and error ticks are counted too (a loop that cannot get through the
    # hand-over in the alloted time is exactly what the test must catch)
    if [ -n "$MAXT" ]; then
      TALL=$((TALL + 1))
      [ "$TALL" -ge "$MAXT" ] && { say "selftest: $TALL ticks"; break; }
    fi
    # assert: the only work most ticks do is this read and one comparison
    read CUR 2>/dev/null < "$PWM"
    if [ -z "$CUR" ]; then
      if [ "$RUNS" -ge 10 ]; then say "node gone, handing back"; break; fi
      RUNS=$((RUNS + 1)); usleep "$TICK"; continue
    fi
    RUNS=0
    HOLD=$((HOLD + 1))
    VTK=$((VTK + 1))
    # a node that differs from what we hold is a vendor write only when we are
    # holding a value - see HOLD_MIN. We correct either way (the fan must sit
    # at our target), but during a ramp a difference says nothing about the
    # vendor, and treating it as its request made the loop ratchet upward.
    #
    # MAXGAP is the interval between counted vendor writes, in ticks - how often
    # the vendor speaks, measured as 41-42 here (1.00 s). It is not a latency:
    # the answer goes out in the same tick the node is read, so that is one tick
    # by construction (~24 ms), and no fork-free shell can time anything shorter
    # than the tick it runs in - a "measured 2 ms" would be a number out of thin
    # air. An interval that contained a difference we did not count is poisoned
    # and is dropped rather than reported (DIRTY), because the first version of
    # this printed 123 ticks of "vendor silence" that was the loop's own
    # three-second ramp. dirty_intervals says how often that happened, so the
    # number in the log can be questioned instead of believed
    if [ "$CUR" != "$D" ]; then
      if [ "$H" = 1 ]; then
        # the hand-over, and the node is not what our seed said. Until the first
        # boot test this branch answered by pushing the SEED back over the value
        # it had just read (the `setduty "$D"` two branches below ran for it too),
        # so a loop that came up before the vendor had written anything corrected
        # the fan UP to the driver's default and only then ramped down from there:
        # seed 150, vendor's own 102, measured 2026-11-30 at boot+14 s - a step at
        # boot, louder than stock, from the one wait whose entire purpose is not to
        # move the fan. Adopt instead. What we read is the vendor's duty; it
        # becomes what we hold, and the first write this loop makes is a
        # correction from a number we already agree with.
        H=0; VN=0; SEEN=1; HOLD=0
        D=$CUR; V=$CUR
        say "hand-over: vendor duty $CUR taken from the node, taking over"
        echo "$D" > "$STATE" 2>/dev/null
        MT0=$(date +%s%N); NSTAT=0; VTK=0; DIRTY=0; MAXGAP=0
      else
        if [ "$HOLD" -ge "$HOLD_MIN" ]; then
          VSAW=$((VSAW + 1))
          if [ "$DIRTY" = 0 ]; then
            [ "$VTK" -gt "$MAXGAP" ] && MAXGAP=$VTK
          else
            VDIRTY=$((VDIRTY + 1))
          fi
          VTK=0; DIRTY=0
          VN=0; [ "$CUR" -gt "$V" ] && V=$CUR
        else
          DIRTY=1
        fi
        # the correction, ours now that the hand-over is over: the loop holds its
        # duty whatever the reason for the difference was - during a ramp it just
        # may not call a difference a vendor write, which is what HOLD_MIN is for
        COR=$((COR + 1)); [ "$COR" -gt "$MAXCOR" ] && MAXCOR=$COR
        setduty "$D"
      fi
    else
      if [ "$H" = 1 ]; then
        HT=$((HT + 1))
        # Nothing has moved the node. Before calling the seed the vendor's
        # request, ask whether the vendor is running at all: at boot the seed is
        # whatever the pwm driver probed with, and a duty nobody asked for set the
        # floor of a whole session (measured: floor 128 against the vendor's 102).
        # Once the vendor is alive, a node that sits still really is its duty and
        # HAND ticks of it is evidence.
        if [ "$SEEN" = 0 ]; then
          HW=$((HW + 1))
          # one grep over /proc is not something to do every 24 ms: ask about the
          # vendor once a second. The wait itself is still counted in ticks, so
          # VWAIT means seconds whatever the tick turned out to be
          if [ "$HW" = 1 ] || [ $((HW % VCKT)) = 0 ]; then
            if vendor_alive; then
              SEEN=1
              say "hand-over: $VPROC is alive at $D, waiting ${HAND} ticks for it to speak"
            elif [ "$HW" -ge "$VWAITT" ]; then
              SEEN=1
              say "hand-over: no $VPROC after ${VWAIT}s, taking the seed as the vendor's"
            else
              usleep "$TICK"; continue
            fi
          else
            usleep "$TICK"; continue
          fi
        fi
        if [ "$HT" -ge "$HAND" ]; then
          H=0; V=$D
          say "hand-over: seed $D taken as the vendor's after ${HAND} ticks, taking over"
          # publish what we hold now. `state` is the read-out the manager and
          # `status` show, and it is only written when the duty changes: without
          # this, a loop that adopted the vendor's value kept printing whatever
          # the previous loop had left in the file (measured: state=255 with the
          # node at 102, right after a self-test that ended at 255)
          echo "$D" > "$STATE" 2>/dev/null
          # the meter measures the loop that runs from now on. Without this reset
          # the first window averages the hand-over wait into the tick and the
          # installer self-test reports a tick several times slower than the real one
          MT0=$(date +%s%N); NSTAT=0; VTK=0; DIRTY=0; MAXGAP=0
        else usleep "$TICK"; continue; fi
      fi
    fi
    NSTAT=$((NSTAT + 1))
    [ "$NSTAT" -ge "$STAT_EVERY" ] && meter
    MC=$((MC + 1))
    if [ "$MC" -ge "$CTRL" ]; then MC=0; control; fi
    usleep "$TICK"
  done
  # flush the partial window: a bounded run (the self-test) has to report the
  # ticks it did measure instead of leaving the file at whatever an earlier run
  # wrote. Reading a stale tick file is how a gate passes a loop that never got
  # far enough to measure anything
  meter
  say "exited: vendor_writes=$VSAW corrected=$COR write_gap_ticks=$MAXGAP kicks=$KCNT"
  # and give up the claim, only if it is still ours: a loop that exits after a
  # take-over must not delete the pid file the new loop wrote (that is how a live
  # loop becomes invisible to `status` and `stop`)
  RP=$(cat "$PIDF" 2>/dev/null)
  [ "$RP" = "$$" ] && rm -f "$PIDF"
  return 0
}

# NOTE: the pid variable is spelled `rpid` everywhere, never `p` or `pid`. The
# first version used a one-letter name for a helper and for its result in the
# same shell; the pid check stopped meaning anything, two loops ended up running
# at once, and each one wrote the stat files and blamed the other's writes on the
# vendor. A shell will not warn about that; the log will, after the fact.
#
# Every live loop of THIS instance, one per line, found by scanning /proc instead
# of trusting the pid file. Both directions of that matter:
#
#  - a pid file can be lost or deleted (the installer's own `rm -rf` of a payload
#    directory, a crash between the write and the start, somebody clearing tmpfs),
#    and a loop that is running and holds the fan must never become unstoppable
#    because a file went away;
#  - a pid file can name a number the kernel gave to something else, and killing
#    that takes the scanner down.
#
# So the process's own cmdline is the index. One grep over every cmdline in the
# system is a single process (~200 entries here, a few tens of ms), which is why
# this is called by `status`, `stop` and the takeover, and never from the tick.
# The match is the loop's canonical name (`$DIR/fand loop`), so an instance can
# only ever see its own loops.
# A candidate that is the child of another candidate is that loop's own fork, not
# a second loop. This matters: a subshell keeps its parent's argv, so every
# `$(...)` inside the loop looks exactly like another loop to a cmdline scan. The
# take-over proved it on 2026-11-30 - one loop plus three of its transient forks
# were named: `still running after the take-over: 6664 6711 6712`. Killing those
# would be harmless but pointless, and reporting them as loops would be a lie
# about the one thing this module has to be certain of.
#
# ppid comes from /proc/<pid>/stat after the last ')', because the comm field is
# in parentheses and may contain spaces; the fields after it are state ppid ...,
# so the second one is the parent.
is_fork_of() {
  local me=$1 parent=$2
  local pp
  pp=$(sed 's/.*) //' "/proc/$me/stat" 2>/dev/null | cut -d' ' -f2)
  [ -n "$pp" ] && [ "$pp" = "$parent" ]
}

# The writer we are taking the fan from, alive right now? `vproc` is the binary's
# path and it appears in its own argv, which is why a pattern with no space is
# used (see find_loops on the NUL separator).
#
# This costs one grep over /proc/*/cmdline, so it runs ONLY during the hand-over
# and while the vendor has not been seen yet. In a normal tick it would be a fork
# every 24 ms - the load of a second scanner, next to the scanner, which is not a
# trade the tick's budget makes. Once the vendor has been seen the loop never asks
# again: if `app_tx2` dies later, the loop holds and corrects nothing, and that is
# already what a dead vendor looks like to a loop that races it.
vendor_alive() {
  [ -n "$VPROC" ] || return 1
  grep -q -s -F -- "$VPROC" /proc/[0-9]*/cmdline 2>/dev/null
}

find_loops() {
  local F rpid cl all C1 C2 keep
  # the first pass is one grep for the payload's path; the second checks the
  # arguments. They cannot be one pattern: /proc/<pid>/cmdline separates argv with
  # NUL bytes, so a pattern containing a space matches nothing in that file - the
  # loop's argv is "path\0loop\0", and `path loop` with a space is not in it.
  # Latching on to the path alone is not enough either: `fand status` mentions the
  # same path, and calling the manager's own shell a fan loop would be worse than
  # not looking. Hence the two passes, the second exact and on a handful of pids.
  for F in $(grep -l -s -F -- "$DIR/fand" /proc/[0-9]*/cmdline 2>/dev/null); do
    rpid=${F#/proc/}; rpid=${rpid%%/*}
    num "$rpid" || continue
    # ourselves? KEPT in the list, dropped from the OUTPUT below. It has to stay
    # in the list: our own forks name us as their parent, and excluding us from
    # the list is what made one of them look like a stray - the boot-path run of
    # 2026-11-30 logged `would not take over, still there:32729`, and 32729 was a
    # command substitution of the very process doing the reporting.
    cl=$(tr '\0' ' ' 2>/dev/null < "/proc/$rpid/cmdline") || continue
    case " $cl " in
      *" $DIR/fand loop "*) all="$all $rpid" ;;
    esac
  done
  # drop the forks: a candidate whose parent is another candidate is that loop's
  # own subshell, and so is a candidate whose parent is us
  for C1 in $all; do
    [ "$C1" = "$$" ] && continue
    keep=1
    for C2 in $all; do
      [ "$C1" = "$C2" ] && continue
      if is_fork_of "$C1" "$C2"; then keep=0; break; fi
    done
    [ "$keep" = 1 ] && echo "$C1"
  done
  return 0
}

# Is process $1 one of our loops? Used where only a number is available - a pid
# file we did not write - to keep `kill` away from a reused number.
is_loop() {
  [ -n "$1" ] && [ -d "/proc/$1" ] || return 1
  tr '\0' ' ' 2>/dev/null < "/proc/$1/cmdline" | grep -qF "$DIR/fand loop"
}

# Loops that are still there after a delay long enough for a fork to have finished.
# Used to decide "could I not take this over?" or "did it not die?", where the
# answer must not be about a process that no longer exists.
#
# A subshell inherits its parent's argv, and when the kill gets the parent first
# the subshell is reparented to init - so by the time of a second look it has the
# argv of a loop and the ppid of nothing we can blame. That is what the leftover
# single pid in each of these lines was, measured 2026-11-30 (`still running after
# the take-over: 11586`, three times, each one a fork mid-`date` from a loop that
# was already dead). Taking the intersection of two looks 300 ms apart separates a
# process that lives forever from one that lives milliseconds, and costs the two
# calls a fork and a nap - both at startup or at stop, never in the tick.
stable_loops() {
  local FIRST rpid
  FIRST=$(find_loops | tr '\n' ' ')
  [ -n "$FIRST" ] || return 0
  usleep 300000
  for rpid in $(find_loops); do
    case " $FIRST " in *" $rpid "*) echo "$rpid" ;; esac
  done
}

running() {
  local rpid
  rpid=$(find_loops | head -1)
  [ -n "$rpid" ] || return 1
  echo "$rpid"
}

case "$1" in
  run)
    if rp=$(running); then echo "already running pid=$rp"; exit 0; fi
    # the loop is started by its canonical name, `$DIR/fand`, not by `$0`: the
    # cmdline is what `is_loop` recognises, and a loop that started under a name
    # the next invocation cannot predict is a loop nobody can stop
    if [ ! -f "$DIR/fand" ]; then
      echo "run: $DIR/fand is not a file: the loop must be installed there to be identifiable"; exit 1
    fi
    if [ ! -x "$DIR/fand" ]; then
      # setsid execs the file through its shebang, so a non-executable payload
      # means no loop at all. Say that instead of reporting a start that failed
      echo "run: $DIR/fand is not executable (chmod 755 it)"; exit 1
    fi
    # setsid, not nohup: the loop has to survive the shell that started it, and
    # a controlling terminal would let a hangup kill it (measured on the
    # device: both work, setsid is the one that cannot be killed by accident)
    #
    # stdout is nothing; stderr is the log. A shell error inside a detached
    # loop has no other way out - the broken runs above were only diagnosable
    # because the test happened to run the loop in the foreground, and an
    # installer that cannot see them will ship them. The cost is stated rather
    # than hidden: a loop that errors every tick writes ~40 lines a second, so
    # the installer is to prune the log at install time, and `status` (tick and
    # duty) is where a broken loop shows up first anyway
    setsid "$DIR/fand" loop </dev/null >/dev/null 2>> "$LOGF" &
    sleep 1
    # "started" has to mean the loop is alive and says so: the first broken
    # builds printed a pid for a process that had already exited, and the fan
    # never moved
    if rp=$(running); then
      echo "started pid=$rp"
    else
      echo "did not start, last log lines:"; tail -n 4 "$LOGF" 2>/dev/null; exit 1
    fi
    ;;
  selftest)
    # the installer's gate. It measures the loop this device actually keeps,
    # it does not read the code: a tick the loop cannot hold is visible here
    if rp=$(running); then
      echo "selftest: a loop is already running (pid=$rp), stop it first"; exit 3
    fi
    load_conf
    # the gate runs the meter every 50 ticks whatever conf says: the installed
    # cadence is slower (less flash), and this is the harsher one, so a tick
    # that passes here passes there
    FAND_STAT_EVERY=50; export FAND_STAT_EVERY
    SECS=${2:-15}
    # SECS is a budget in ticks, not a wall-clock promise: at the measured tick
    # a "15 s" self-test runs 750 ticks and takes about 18 s of real time, so
    # the elapsed time is printed after the fact instead of claimed before it
    MAXT=$(( SECS * 1000000 / TICK ))
    TALL=0
    echo "selftest: ${MAXT} ticks tick=${TICK}us ctrl=${CTRL} -> control=${CPM}ms slew=${SLEW} rel=${REL} hand=${HAND} stall=${STALL} kickt=${KICKT} trim=${TRIM}"
    rm -f "$TICKF"
    T0=$(date +%s)
    loop
    T1=$(date +%s)
    read TLINE 2>/dev/null < "$TICKF"
    US=${TLINE#us=}; US=${US%% *}
    COR=${TLINE##* corr_total=}
    num "$US" || { echo "selftest: FAIL, the loop never measured a tick"; exit 4; }
    echo "selftest: $TLINE ticks_total=$TALL elapsed=$((T1 - T0))s"
    # 23-25 ms is the measured floor of any shell loop on this device: usleep is
    # a forked binary and overshoots ~3 ms. Above 30 ms the re-assert is not
    # keeping up and the window at the vendor's duty grows. Below 15 ms the loop
    # is not sleeping at all, which spins the CPU and hammers the node: a busy
    # writer is not a fast one, and it must not pass either
    if [ "$US" -lt 15000 ]; then
      echo "selftest: FAIL tick=${US}us - the loop is not sleeping"; exit 5
    elif [ "$US" -ge 30000 ]; then
      echo "selftest: FAIL tick=${US}us - the loop cannot keep up"; exit 5
    fi
    # did it own the node at all? The state file is what the loop believes it
    # holds and the node is what the fan sees. They usually agree, and when the
    # vendor has written since, the corrections counted during the run are the
    # proof that we wrote it and the vendor answered
    ST=$(cat "$STATE" 2>/dev/null)
    NW=$(cat "$PWM" 2>/dev/null)
    if ! num "$ST"; then
      echo "selftest: FAIL, the loop never wrote a duty (state=$ST)"; exit 6
    elif [ "$ST" = "$NW" ]; then
      echo "selftest: the node carries the duty the loop holds ($ST)"
    elif num "$COR" && [ "$COR" -gt 0 ]; then
      echo "selftest: the node was corrected $COR times; it reads $NW now, the loop holds $ST"
    else
      echo "selftest: FAIL, no duty on the node and nothing corrected (state=$ST node=$NW)"; exit 6
    fi

    # phase 2: can it move the fan? The tick gate says the loop keeps time; it
    # says nothing about the law. A conf whose MODE the law does not know takes
    # neither the PI branch nor any other, and that loop kept a 24 ms tick,
    # corrected the vendor, held the floor and passed phase 1 - so the gate has
    # to drive the curve, not only the clock. The temperature is taken from a
    # file the test writes; the fan, the node and the law are the real ones.
    echo "selftest: phase 2 - the curve, temperature from a file we write"
    CTEMP=$DIR/selftest.temp
    read REALT 2>/dev/null < "$TEMPF"
    echo 30000 > "$CTEMP"                       # 30.0 C, below the hold
    FAND_TEMPF=$CTEMP; export FAND_TEMPF
    MAXT=$(( 5 * 1000000 / TICK )); TALL=0
    loop
    read COLD 2>/dev/null < "$STATE"
    echo 48000 > "$CTEMP"                       # 48.0 C, above FULL (47.0)
    MAXT=$(( 12 * 1000000 / TICK )); TALL=0
    loop
    read HOT 2>/dev/null < "$STATE"
    # the machine's own temperature goes back before anything else, so a loop
    # started after this one cannot inherit a fake 48 C through the file
    echo "${REALT:-30000}" > "$CTEMP"
    num "$COLD" && num "$HOT" \
      || { echo "selftest: FAIL, no duty after the curve phases (cold=$COLD hot=$HOT)"; exit 7; }
    # The numbers, and why they are these: the slew is 20 PWM/s, so 12 s of hot
    # phase is 240 PWM of authority - from the vendor's 102 the loop reaches 255
    # with a second to spare, and asking for 200 rather than 255 leaves that
    # second out. Asking only for "it moved" would let a law with a weak middle
    # through. The cold bound is the other half: a duty that cannot come down is
    # the noise this module exists to remove, so an idle 30 C duty above 150 is a
    # failure, not a fast ramp
    echo "selftest: phase 2 - duty at 30.0C = $COLD, at 48.0C = $HOT"
    if [ "$COLD" -gt 150 ]; then
      echo "selftest: FAIL - it holds $COLD at 30 C, it cannot come down"; rm -f "$CTEMP"; exit 8
    fi
    if [ "$HOT" -lt 200 ]; then
      echo "selftest: FAIL - it only reaches $HOT at 48.0C, FULL is 47.0, it cannot go up"
      rm -f "$CTEMP"; exit 8
    fi
    rm -f "$CTEMP"
    unset FAND_TEMPF
    echo "selftest: PASS (the node is left at $HOT; the next loop ramps it down at ${SLEW_PS}/s)"
    ;;
  loop)  loop ;;
  manual)
    num "$2" || { echo "usage: fand manual DUTY (0..255)"; exit 2; }
    load_conf
    echo "manual $TGT $FULL $MIN $2" > "$MODEF"
    echo "manual $2 -> $MODEF"
    ;;
  auto)
    load_conf
    echo "pid $TGT $FULL $MIN -1" > "$MODEF"; echo "back to the curve"
    ;;
  stop)
    # every loop of this instance, not only the one the pid file names: a lost or
    # deleted pid file must never be able to make a running loop un-stoppable, and
    # a loop that cannot be stopped is a fan the vendor cannot get back.
    # See find_loops for why the cmdline, and not the file, is the index.
    RPS=$(find_loops)
    if [ -z "$RPS" ]; then
      echo "not running"
    else
      for rpid in $RPS; do kill "$rpid" 2>/dev/null; done
      echo "stopping pid=$(echo "$RPS" | tr ' ' ',')"
      # TERM is what the loop handles on purpose: it logs and releases the duty.
      # A second is generous; anything still alive after it is stuck, and the
      # fan staying ours is worse than a killed shell (measured: after kill -9
      # the vendor had the fan again within 4 s)
      i=0
      while [ -n "$(find_loops)" ] && [ "$i" -lt 5 ]; do usleep 200000; i=$((i + 1)); done
      LEFT=$(stable_loops)
      if [ -n "$LEFT" ]; then
        for rpid in $LEFT; do kill -9 "$rpid" 2>/dev/null; done
        echo "term did not take, killed -9 pid=$(echo "$LEFT" | tr ' ' ',')"
        usleep 500000
      fi
      LEFT=$(stable_loops | tr '\n' ' ')
      if [ -n "$LEFT" ]; then echo "STILL RUNNING after stop: $LEFT"; exit 1; fi
      # what is known is that no loop of ours is left; the vendor's own loop is
      # then free to write again, which it does within a second (measured). Not
      # claimed here as a fact about the node, because by then we are gone
      echo "no loop of ours left; the vendor's loop takes the fan again within ~1 s"
    fi
    rm -f "$PIDF"
    ;;
  status)
    # the mode file only exists once somebody asked for something; the loop's
    # own defaults are the answer otherwise, and printing an empty field made
    # a healthy machine look misconfigured
    load_conf
    resolve_nodes
    rp=$(running) || rp=-
    # more than one loop of one instance is a fault (they fight over the node),
    # and it has to be visible here rather than inferred from a correction count
    NL=$(find_loops | wc -l)
    [ "$NL" -gt 1 ] && rp="$(echo $(find_loops) | tr ' ' ',') WARNING_loops=$NL"
    M=$(cat "$MODEF" 2>/dev/null)
    # the meter, but only this loop's meter: a file the previous loop left is not
    # a measurement of anything still running (see the delete in loop()). Printed
    # as stale_of=<pid> rather than hidden, because "there is a meter and it is
    # not yours" is the truth and an empty field is a guess
    TK=$(cat "$TICKF" 2>/dev/null)
    if [ -n "$TK" ]; then
      TKP=$(echo "$TK" | sed -n 's/.* pid=\([0-9]*\)$/\1/p')
      case " $rp " in
        *" $TKP "*) ;;
        *) TK="stale_of=${TKP:-none}" ;;
      esac
    fi
    echo "mode=${M:-$MODE $TGT $FULL $MIN $DUTY} state=$(cat "$STATE" 2>/dev/null) pwm=$(cat "$PWM" 2>/dev/null) rpm=$(cat "$RPMF" 2>/dev/null) temp=$(cat "$TEMPF" 2>/dev/null) tick=$TK kicks=$(cat "$KICKF" 2>/dev/null) pid=$rp"
    ;;
  log) tail -n "${2:-30}" "$LOGF" ;;
  # what the boot launcher asks the payload before it will run it: an answer
  # means the file is a fan loop that got this far, which a truncated one does
  # not. Matched as a prefix, so a version bump cannot lock anybody out of a boot
  version) echo "exstar-fand 1" ;;
  *)   sed -n '1,40p' "$0" | grep '^# ' ;;
esac
