#!/bin/sh
# ExStar Mod Manager - persistent fan install/uninstall (PROTOTYPE 2026-11-30).
#
# Runs ON THE DEVICE. It is the thing the manager will drive with its
# install|uninstall|purge commands, written as a script first so that every
# decision in it can be seen and re-run by hand before any of it is compiled in.
#
# What it changes, in total:
#   /userdata/exstar/fan/            payload: fand, conf, logs, state
#   /etc/init.d/S06exstar-fan        the launcher (see that file for why)
# Nothing else. No udev rule, no inittab, no rcS, no kernel, no vendor file.
# `uninstall` removes the launcher and the enabled flag and leaves the payload
# (the calibration and the log are the user's); `purge` removes the directory.
#
# Order matters, because a mistake here is a device that boots differently:
#
#   1. check everything that can be checked without writing,
#   2. write the payload (never the launcher first: a launcher with no payload
#      is survivable, a payload with an arm/enable mismatch is just confusing),
#   3. run the gate - the loop's own self-test, on this machine, right now,
#   4. only then create `enabled` and install the launcher,
#   5. start the loop and report what it says about itself.
#
# A failure at any step leaves the fan with the vendor and says which step it
# was. Nothing is attempted twice, and nothing is silently skipped.

PAYLOAD=${FAN_PAYLOAD:-/userdata/exstar/fan}
INITD=${FAN_INIT:-/etc/init.d/S06exstar-fan}
SRC=${FAN_SRC:-/tmp/exstar.fand}
MARK=${FAN_MARK:-/tmp/exstar-fan.boot}   # the launcher's breadcrumb for this boot
FMARK='# ExStar Silent Fan'                 # payload marker: not a truncated file
LMARK='# ExStar Mod Manager - persistent fan loop launcher'

note() { echo "faninst: $*" >&2; }
die()  { note "FAIL: $*"; exit 1; }

# the fan's pwm attribute by the name the driver publishes (the loop resolves it
# the same way; the installer wants to say "no fan here" before it writes)
fan_node() {
  local H N
  for H in /sys/class/hwmon/hwmon*; do
    read N 2>/dev/null < "$H/name" || continue
    [ "$N" = pwmfan ] || continue
    [ -f "$H/pwm1" ] && { echo "$H/pwm1"; return 0; }
  done
  [ -f /dev/hwmon/pwm1 ] && { echo /dev/hwmon/pwm1; return 0; }
  return 1
}

# one file, copied the way a file has to be copied onto flash: written under a
# name nothing boots from, checked after the write, then renamed into place. A
# copy cut short by a full filesystem or a dropped connection leaves a zero-byte
# or short file, and `bash -n` passes on zero bytes - the upload check that let
# the first broken test run through was [ -s ], and this is that lesson on the
# other side of the wire.
#
# The temporary name is `.installing.X`, with a dot on purpose: rcS boots
# /etc/init.d/S??* , so a temp file that survives a crash between cp and mv must
# not match that pattern. Renaming inside one filesystem is atomic, so the name
# the boot looks at either is not there or is complete.
put() {
  local F=$1 T=$2 W
  [ -s "$F" ] || { note "refusing to install empty $F"; return 1; }
  sh -n "$F" || { note "refusing to install $F: does not parse"; return 1; }
  W=$(dirname "$T")/.installing.$(basename "$T")
  cp "$F" "$W" || { note "cp $T failed"; rm -f "$W"; return 1; }
  [ "$(wc -c < "$F")" = "$(wc -c < "$W")" ] \
    || { note "size changed copying $T"; rm -f "$W"; return 1; }
  sh -n "$W" || { note "copy of $T does not parse"; rm -f "$W"; return 1; }
  chmod 755 "$W"
  mv -f "$W" "$T" || { note "mv $T failed"; rm -f "$W"; return 1; }
  return 0
}

# the preconditions, all of them readable without writing anything
check() {
  local OK=1 N ANS
  N=$(fan_node)
  [ -n "$N" ] || { note "no pwmfan node in sysfs and no /dev/hwmon"; OK=0; }
  [ -s "$SRC/fand" ] || { note "$SRC/fand missing or zero bytes"; OK=0; }
  [ -s "$SRC/S06exstar-fan" ] || { note "$SRC/S06exstar-fan missing or zero bytes"; OK=0; }
  if [ -s "$SRC/fand" ]; then
    grep -q "^$FMARK" "$SRC/fand" || { note "$SRC/fand is not the fan loop"; OK=0; }
    sh -n "$SRC/fand" 2>/dev/null || { note "$SRC/fand does not parse"; OK=0; }
    # and it has to answer: a file cut short at a line boundary parses, and the
    # launcher's own check asks the same question at boot
    ANS=$(FAND_DIR=$SRC sh "$SRC/fand" version 2>/dev/null)
    case "$ANS" in
      exstar-fand*) ;;
      *) note "$SRC/fand did not answer as a fan loop (got: ${ANS:-nothing})"; OK=0 ;;
    esac
  fi
  if [ -s "$SRC/S06exstar-fan" ]; then
    grep -q "^$LMARK" "$SRC/S06exstar-fan" || { note "launcher is not ours"; OK=0; }
    sh -n "$SRC/S06exstar-fan" 2>/dev/null || { note "launcher does not parse"; OK=0; }
  fi
  # a foreign file at the name we want is not ours to overwrite
  if [ -e "$INITD" ] && ! grep -q "^$LMARK" "$INITD" 2>/dev/null; then
    note "$INITD exists and is not ours; not touching it"; OK=0
  fi
  grep -q " /userdata " /proc/mounts || { note "/userdata is not mounted"; OK=0; }
  [ "$OK" = 1 ]
}

stamp() {
  local H SUM UP ROOT
  read UP _ < /proc/uptime; UP=${UP%%.*}
  ROOT=$(awk '$2=="/"{print $1}' /proc/mounts)
  H=$(sha256sum /shining3d/app_tx2 2>/dev/null | cut -d' ' -f1)
  [ -n "$H" ] || H=$(md5sum /shining3d/app_tx2 2>/dev/null | cut -d' ' -f1)
  echo "booted_from=$ROOT"
  echo "kernel=$(uname -r)"
  echo "app_tx2=${H:-unknown}-$(wc -c < /shining3d/app_tx2 2>/dev/null)"
  echo "installed_at_uptime=${UP}s"
  echo "fand_bytes=$(wc -c < "$PAYLOAD/fand" 2>/dev/null)"
  echo "launcher_bytes=$(wc -c < "$INITD" 2>/dev/null)"
}

install() {
  check || die "preconditions failed, nothing written"
  mkdir -p "$PAYLOAD" || die "cannot create $PAYLOAD"
  put "$SRC/fand" "$PAYLOAD/fand" || die "payload not installed"
  put "$SRC/S06exstar-fan" "$PAYLOAD/launcher.staged" \
    || die "launcher not staged (installed at the next step, after the gate)"

  # conf is the calibration. It is created once and never overwritten by an
  # install - re-flashing the loop must not quietly reset floors somebody earned.
  #
  # One key per line, and the keys are the conf's own: the first version of this
  # file wrote `mode 450 470 72 -1`, which is the MODE FILE's format, and conf
  # parses that as one value into MODE. The loop came up, kept its tick and
  # passed the tick gate while unable to raise the duty above the floor. Read
  # the shape of a file from the code that reads it, not from a similar file
  if [ ! -f "$PAYLOAD/conf" ]; then
    cat > "$PAYLOAD/conf" <<'CONF'
# exstar silent fan - persistent loop. One key per line: `key value`.
# The numbers are the shipped RAM loop's, in its units; docs/scanner-fan-control.md
# explains each one, and every measured number in docs/research/ was taken with
# these or with values named here. A value that is not a number, or a curve whose
# pair is inverted, is corrected by the loop and the correction is logged.
# The process we are taking the fan away from. `vproc` names it (conf), `vwait`
# says how long the hand-over waits for it at boot. Both exist because of the
# first real boot, 2026-11-30: the launcher ran at boot+14 s and `app_tx2` at
# boot+15 s, so the loop's seed was the pwm driver's own default (150 on this
# machine) and not a duty anybody had asked for - the hand-over took it, the floor
# of the whole session became 128, and the fan sat above the vendor's 102 until
# the next restart. See the hand-over block in fand.sh. Set `vproc` empty on a
# machine with no vendor app and the loop takes its seed at once.
mode pid
tgt 450
full 470
min 72
max 255
duty -1
# stat_every: how often (in assert ticks) the loop forks `date` to measure its
# own period. The self-test runs it at 50 whatever is here; 250 is ~6 s, which
# is enough to see a stuck loop and 5x less written to flash.
stat_every 250
CONF
    note "wrote default conf (a machine nobody calibrated)"
  else
    note "kept the existing conf"
  fi

  # a running loop would make the gate refuse (it measures the loop, and two of
  # them measure nothing true), so stop ours first - which hands the fan to the
  # vendor for the ~35 s of the gate. That is the safe direction and it is said
  # out loud rather than done silently. If a loop of ours will not stop, the gate
  # is not run at all: measured on 2026-11-30 with a stray loop left over from
  # another test, phase 2 reported the OTHER loop's duty and the gate failed with
  # a number that described neither of them
  note "stopping any loop of ours for the gate"
  if ! STOP=$(FAND_DIR=$PAYLOAD sh "$PAYLOAD/fand" stop 2>&1); then
    echo "$STOP"
    die "a loop of ours is still running; refusing to gate against it"
  fi
  [ "$STOP" = "not running" ] || note "$STOP"

  note "gate: the loop's own self-test on this machine"
  GATE=$(FAND_DIR=$PAYLOAD sh "$PAYLOAD/fand" selftest 15 2>&1)
  GRC=$?
  echo "$GATE"
  if [ "$GRC" != 0 ]; then
    # whatever enable flag was there before (a re-install over a working
    # install) is removed: after a failed gate the one state that must not be
    # left behind is "armed"
    rm -f "$PAYLOAD/enabled" "$PAYLOAD/launcher.staged"
    note "self-test failed (rc=$GRC): payload left in $PAYLOAD, NOT armed"
    note "the fan stays with the vendor. Nothing in /etc was touched, and the"
    note "enable flag is gone, so nothing will start at boot either."
    exit 2
  fi

  echo "installed" > "$PAYLOAD/enabled" || die "cannot write the enabled flag"
  put "$PAYLOAD/launcher.staged" "$INITD" || {
    rm -f "$PAYLOAD/enabled"
    die "launcher could not be installed; enabled flag removed again"
  }
  rm -f "$PAYLOAD/launcher.staged"
  # one line per key: install.info is read by the manager, and a value with
  # newlines in it is four lines to anything that parses it
  { stamp; echo "gate=$(echo "$GATE" | tr '\n' '|')"; } > "$PAYLOAD/install.info" 2>/dev/null
  note "installed: $INITD"
  FAND_DIR=$PAYLOAD sh "$PAYLOAD/fand" run
  FAND_DIR=$PAYLOAD sh "$PAYLOAD/fand" status
}

uninstall() {
  FAND_DIR=$PAYLOAD sh "$PAYLOAD/fand" stop 2>/dev/null
  rm -f "$PAYLOAD/enabled"
  if [ -e "$INITD" ]; then
    grep -q "^$LMARK" "$INITD" 2>/dev/null \
      || die "$INITD is not our launcher; leaving it alone"
    rm -f "$INITD" || die "cannot remove $INITD"
    note "launcher removed"
  else
    note "no launcher to remove"
  fi
  note "payload kept in $PAYLOAD (conf and logs); purge removes it"
}

purge() {
  uninstall
  if [ -d "$PAYLOAD" ]; then
    # only remove the directory if it is ours or empty: something else's
    # /userdata/exstar is not ours to delete
    if [ -f "$PAYLOAD/fand" ] || [ -z "$(ls -A "$PAYLOAD" 2>/dev/null)" ]; then
      rm -rf "$PAYLOAD" && note "removed $PAYLOAD"
    else
      note "$PAYLOAD has other files in it, leaving the directory"
    fi
  fi
}

status() {
  # every read here has to answer on a machine where NOTHING is installed: after a
  # purge this is the command that says so, and the first version of it leaked raw
  # redirection errors (`sh: /etc/init.d/S06exstar-fan: No such file or directory`)
  # into the answer the GUI would show. A `2>/dev/null` does not cover a failed
  # `<` - the shell reports that on the stderr it had before the redirections
  echo -n "launcher: "
  if [ -f "$INITD" ]; then echo "yes $(wc -c < "$INITD" 2>/dev/null) bytes"; else echo no; fi
  echo "enabled:  $([ -f "$PAYLOAD/enabled" ] && echo yes || echo no)"
  echo "payload:  $(ls "$PAYLOAD" 2>/dev/null | tr '\n' ' ')"
  if [ -f "$PAYLOAD/install.info" ]; then
    cat "$PAYLOAD/install.info"
    NOW=$(awk '$2=="/"{print $1}' /proc/mounts)
    REC=$(sed -n 's/^booted_from=//p' "$PAYLOAD/install.info" | head -1)
    [ -n "$REC" ] && [ "$REC" != "$NOW" ] \
      && echo "ROOT CHANGED: installed on $REC, booted from $NOW (an A/B rollback?)"
  else
    echo "install.info: none"
  fi
  echo "boot:     $(cat "$MARK" 2>/dev/null | tr '\n' '|')"
  # and the loop's own answer, when there is a loop program to ask
  if [ -s "$PAYLOAD/fand" ]; then
    FAND_DIR=$PAYLOAD sh "$PAYLOAD/fand" status 2>&1
  else
    echo "loop:     nothing installed to ask"
  fi
  :
}

case "$1" in
  install)   install ;;
  uninstall) uninstall ;;
  purge)     purge ;;
  check)     check && echo "faninst: ok to install" ;;
  gate)      FAND_DIR=$PAYLOAD sh "$PAYLOAD/fand" selftest "${3:-15}" ;;
  status)    status ;;
  *)         sed -n '1,30p' "$0" | grep '^# ' ;;
esac
