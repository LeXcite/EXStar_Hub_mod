#!/bin/sh
# ExStar Mod Manager - the fan control-law patch for app_tx2 (2026-12-01).
#
# Runs ON THE DEVICE. This is option D of
# docs/research/fan-ownership-recon-2026-11-30.md: the vendor's curve is NOT
# bypassed. A hook inside it lets a code cave rescale the duty the curve just
# computed, and the curve's own tail writes it, so the vendor process stays the
# only writer of pwm1 and there is no second controller to race. Proven in RAM
# on this device before any of it touched flash (recon doc, "RAM rehearsal of
# option D").
#
# What the patch is, in total:
#   one word at 0x27a3c   mov w1,#0x851f  ->  b 0x46930   (inside the law, the
#       first word after the two probes have been compared: w0 = duty in
#       percent, 40..100)
#   152 bytes at 0x46930  the cave: reads a 3-byte state at the tail of .bss
#       unarmed   -> replays the stolen word, returns to 0x27a40: the factory
#                    law, byte for byte
#       armed 'E' -> scales the vendor's own duty down toward W and lets cur
#                    chase that by +16 / -8 percent per vendor tick, then hands
#                    w0 back and returns to 0x27a40. The vendor's code after the
#                    hook still does duty*255/100 and still calls its own pwm
#                    writer at 0x28c10 - one write per tick, by the factory's
#                    own instruction.
#
# The hook is a textbook inline hook for one reason worth remembering: a return
# to the hooked word would be a return into our own `b 0x46930`, i.e. an endless
# loop and a watchdog. So the cave executes the stolen word itself and returns
# to the NEXT one; tools/fan_patch_build.py carries both addresses as HOOK_AT
# and RET_AT and the checks below fail if the stolen word is not the factory's.
#
# A patched binary is PASSIVE until the mode byte is armed through
# /proc/<pid>/mem (state in .bss is zeroed by exec). So the disk patch is the
# mechanism, the arm is the intent, every start of app_tx2 needs a fresh arm,
# and every failure mode of "patched but never armed" is exactly the factory
# behaviour. The manager owns the arm; this script owns the swap.
#
# And a swap does not touch the process that is ALREADY running: its code was
# mapped before the file changed, so `patch` alone cannot change a rotor. The
# vendor's app_tx2 is a child of init with no respawn (ppid=1, nothing in
# inittab/init.d/rc.local mentions it), so "wait for the next start" means a
# reboot of the scanner. That is what `live` is for: it writes the same cave and
# the same hook word into the running process through /proc/<pid>/mem - the one
# mechanism the arm already uses - and the machine starts obeying in about two
# vendor ticks (measured 2026-12-01: pwm 102 -> 81 -> 63 in 1.9 s, rpm 5 715 ->
# 2 694, the app's pid unchanged). `unpatch` goes the other way, RAM first.
#
# What it changes, in total:
#   /shining3d/app_tx2        swapped atomically (rename inside one fs)
#   /shining3d/app_tx2.orig   the factory bytes, kept until `unpatch`
# Nothing else: no /etc, no udev, no rcS, no kernel. The vendor firmware update
# rewrites rootfs and reverts both files - factory again, which is survivable.
#
# Order matters, because the thing being swapped is the application that owns
# the scanner's USB session (a dead app costs SSH nothing: sshd is its own
# service, S50sshd):
#
#   1. every check that can be done without writing - exact sha, length,
#      anchor words, a zero cave gap, free space,
#   2. the backup FIRST: factory bytes in app_tx2.orig, verified, renamed in.
#      From here on, every crash point leaves a restorable device,
#   3. the patched copy is built under a dot-name the boot never globs, and
#      refused unless its sha256 is exactly the builder's result,
#   4. one rename moves it into place. The running app keeps the inode it was
#      execed from - the patch takes effect at the NEXT start of app_tx2.
#
# A failure at any step leaves the fan, the file and the running app exactly as
# they were, and says which step it was.

BIN=${FAN_BIN:-/shining3d/app_tx2}
ORIG=${FAN_ORIG:-/shining3d/app_tx2.orig}

# The module's intent, on flash: one number, the idle duty the law is armed at.
# It exists because the state the armed law lives in is .bss - a reboot zeroes
# it, and without a record on flash the module silently becomes the factory law
# again after every power cycle. This file is that record, read at boot by
# /etc/init.d/S06exstar-fan (`rearm`) and written by `persist on|off`. It is
# deliberately next to the fan loop's own payload: one directory to look at for
# everything this project leaves on the scanner, and `purge` takes both.
MODE=${FAN_MODE:-/userdata/exstar/fan/module}
# the copy of this script a boot can reach. /tmp is gone by then, so the intent
# file alone would be a note with nothing to carry it: this is the same bytes,
# put where the launcher looks, and compared byte for byte against the copy that
# is running right now
HELPER=${FAN_HELPER:-/userdata/exstar/fan/fanpatch}
# The caller a boot needs, and the only file in /etc this project touches. It is
# the SAME launcher the legacy loop uses: one file deciding which owner wins is
# the only way the two cannot disagree at boot. `persist on` installs it, and it
# arrives staged next to this script by the manager that runs the verb.
LAUNCHER=${FAN_LAUNCHER_SRC:-/tmp/exstar.fand/S06exstar-fan}
INITD=${FAN_INITD:-/etc/init.d/S06exstar-fan}
LMARK='# ExStar Mod Manager - persistent fan loop launcher'

# the only build this understands. A different firmware is not a different
# offset - it is a different program, and words borrowed from this one would
# run in it. tools/fan_check_patch.ps1 keeps these values equal to what
# tools/fan_patch_build.py derives from the factory image, byte for byte.
FSHA=6ff8c9e5eadc98fb2dfb2dbd0f5ef0eb5ee011de617b69421e2f8285af59fdff
PSHA=62ada7b2e8ad0659020894e1a3853da3fba385d56c01694482cbca81e0c936dd
FLEN=311552
STATE_OFF=10287872       # 0x9cfb00, the 3-byte magic/want/cur at the tail of .bss
                         # (want and cur are duty PERCENT, the unit the law speaks)

CAVE_OFF=289072          # 0x46930, the zero gap at the end of the r-x segment
CAVE_LEN=152
CAVE_B64=UEwAsBECbDk/FgFxAQQAVAEGbDkCCmw5BKAAUYUHgFKfAAVrpICEGoUMgFKlAAFLhHwFG4UHgFKECMUaJAAEC4UMgFKfAAVrpICEGp8AAGsEgIQanwACa8sAAFSFAAJLv0AAcUVAABGigIQaBQAAFEUABEu/IABxRSAAUaKAhBoCCiw54AMCKgIAABQBAAAU4aOQUh+E/xc=
HOOK_OFF=162364          # 0x27a3c, inside the law: the word after the probes' max
HOOK_LEN=4
HOOK_FACT_B64=4aOQUg==   # 0x5290a3e1  mov w1, #0x851f (factory; the cave replays it)
HOOK_PAT_B64=vXsAFA==    # 0x14007bbd  b   #0x46930    (patched)
MAGIC=69                 # 0x45 'E': the byte the cave reads to know it is armed

# The band for the idle duty, the same two numbers manager.c spells FAN_IDLE_MIN
# and FAN_LAW_FLOOR. A device-side re-arm cannot ask a human, so it needs the
# bounds of a duty that is known to spin this rotor: below IDLE_MIN the fans of
# this model were measured not to start from a standstill (44/255 pwm is the
# lowest confirmed cold start, 17.25 % of duty, so the band opens a whole
# percent above it), and FLOOR itself is the top of the band: ours degenerates
# to the stock numbers there, byte for byte, so accepting it costs nothing and
# an older command line that typed 40 still works - exactly what the C side
# does (arm refuses above FLOOR, never at it). tools/fan_check_patch.py fails
# the build if either number drifts from the C side.
IDLE_MIN=18
FLOOR=40

note() { echo "fanpatch: $*" >&2; }
die()  { note "FAIL: $*"; exit 1; }

sha() { sha256sum "$1" 2>/dev/null | cut -c1-64; }

# read N bytes at an offset of a file, hex, no spaces - the same shape the RAM
# rehearsal used, so status and the rehearsal say the same things about a word.
rd() { dd if="$1" bs=1 skip="$2" count="$3" 2>/dev/null | od -An -v -tx1 | tr -d ' \n'; }

# write a base64 blob over a file at an offset, without truncating
wr() { # $1=file $2=off $3=b64 $4=expected-bytes
  local T
  T=/tmp/fanpatch.w
  printf %s "$3" | base64 -d > "$T" || { note "b64 decode failed"; return 1; }
  [ "$(wc -c < "$T")" = "$4" ] || { note "blob is $(wc -c < "$T") bytes, want $4"; rm -f "$T"; return 1; }
  dd if="$T" of="$1" bs=1 seek="$2" conv=notrunc 2>/dev/null || { note "dd seek=$2 failed"; rm -f "$T"; return 1; }
  rm -f "$T"; return 0
}

# One file that a boot reads, copied the way such a file has to be copied:
# written under a dot-name that /etc/init.d/S??* never globs, checked after the
# write, then renamed into place. A copy cut short by a full filesystem leaves
# a name the boot does not look at instead of a half-script it would run.
#
# This is the one write this project makes outside its own payload directory, so
# it is the one that refuses the most: a foreign boot script is never
# overwritten, and the bytes are compared back before the verb reports success.
put_launcher() {
  local W
  [ -s "$LAUNCHER" ] \
    || die "persist refused: no launcher staged at $LAUNCHER - a promise with no caller at boot is a note, not a promise"
  grep -q "^$LMARK" "$LAUNCHER" 2>/dev/null \
    || die "persist refused: $LAUNCHER is not this project's launcher"
  sh -n "$LAUNCHER" 2>/dev/null \
    || die "persist refused: the staged launcher does not parse"
  if [ -e "$INITD" ] && ! grep -q "^$LMARK" "$INITD" 2>/dev/null; then
    die "persist refused: $INITD exists and is not ours; not touching a boot script this project did not write"
  fi
  if [ -f "$INITD" ] && cmp -s "$LAUNCHER" "$INITD"; then
    note "persist: $INITD already holds these bytes"
    return 0
  fi
  W=$(dirname "$INITD")/.installing.$(basename "$INITD")
  cp "$LAUNCHER" "$W" || { rm -f "$W"; die "persist: the launcher would not be staged at $W"; }
  [ "$(wc -c < "$LAUNCHER")" = "$(wc -c < "$W")" ] \
    || { rm -f "$W"; die "persist: the staged launcher changed size"; }
  sh -n "$W" 2>/dev/null \
    || { rm -f "$W"; die "persist: the staged launcher does not parse"; }
  chmod 755 "$W"
  mv -f "$W" "$INITD" || { rm -f "$W"; die "persist: $INITD would not take its place"; }
  cmp -s "$LAUNCHER" "$INITD" \
    || die "persist: $INITD does not read back as the bytes that wrote it"
  note "persist: launcher installed at $INITD - the caller the promise needs"
  return 0
}

# The launcher leaves only when nothing else needs it. The legacy loop's own
# enable flag keeps it alive, because that boot has nothing to do with this
# promise and breaking it would be a change nobody asked for.
drop_launcher() {
  [ -e "$INITD" ] || return 0
  if [ -f "$(dirname "$MODE")/enabled" ]; then
    note "note: $INITD stays - $(dirname "$MODE")/enabled still needs it at boot"
    return 0
  fi
  grep -q "^$LMARK" "$INITD" 2>/dev/null \
    || { note "note: $INITD is not ours, leaving it"; return 0; }
  rm -f "$INITD" && note "note: $INITD removed - nothing of ours starts at boot" \
                 || note "note: removing $INITD failed"
}

# classify one file: echo factory|patched|orig-shape|unknown <sha>
classify() {
  local S
  [ -f "$1" ] || { echo missing ""; return; }
  [ "$(wc -c < "$1")" = "$FLEN" ] || { echo unknown ""; return; }
  S=$(sha "$1")
  [ -z "$S" ] && { echo unknown ""; return; }
  [ "$S" = "$FSHA" ] && { echo factory "$S"; return; }
  [ "$S" = "$PSHA" ] && { echo patched "$S"; return; }
  echo unknown "$S"
}

# everything checkable without writing; `patch` runs it and refuses on any miss
check() {
  local OK=1 R
  R=$(classify "$BIN")
  case "$R" in
    "factory "* ) note "bin: $BIN is our factory build" ;;
    "patched "* ) note "bin: $BIN is already patched"; return 2 ;;
    "missing "* ) note "bin: $BIN missing"; return 1 ;;
    *) note "bin: $BIN is NOT the build this patch knows (${R%% *}$( [ "${R%% *}" = unknown ] && echo ", sha ${R##* }"))";
       note "  it knows only sha $FSHA - a refusal, not a guess"; return 1 ;;
  esac
  [ "$(rd "$BIN" "$HOOK_OFF" 4)" = "$(printf %s "$HOOK_FACT_B64" | base64 -d | od -An -v -tx1 | tr -d ' \n')" ] \
    || { note "hook word at $HOOK_OFF is not the factory 'mov w1, #0x851f'"; OK=0; }
  [ -z "$(rd "$BIN" "$CAVE_OFF" "$CAVE_LEN" | tr -d '0')" ] \
    || { note "the cave gap at $CAVE_OFF is not zero"; OK=0; }
  if [ -f "$ORIG" ]; then
    R=$(classify "$ORIG")
    case "$R" in
      "factory "* ) note "orig: $ORIG already holds the factory bytes" ;;
      *) note "orig: $ORIG exists and is ${R%% *} (sha ${R##* }) - it is not ours to overwrite"
         note "  move it away or delete it by hand first"; OK=0 ;;
    esac
  fi
  # space for a backup and a staged copy, on the filesystem that holds them
  local AV
  AV=$(df -k "$(dirname "$BIN")" 2>/dev/null | awk 'NR==2{print $4}')
  [ -n "$AV" ] && [ "$AV" -ge $(( (FLEN / 1024) * 3 + 1024 )) ] \
    || { note "filesystem at $(dirname "$BIN") has '${AV:-?}' KiB free, need ~3 copies + 1 MiB"; OK=0; }
  [ -e "$(dirname "$BIN")/.app_tx2.patching" ] \
    && { note "a staged file $(dirname "$BIN")/.app_tx2.patching survives from an interrupted run - look at it, then remove it"; OK=0; }
  # the swap is only worth making if the cave's target page is the one the
  # rehearsal proved: vaddr==off for the first PT_LOAD (a plain, uncompressed
  # binary). The anchor words above already pin the program layout; a loader
  # that moved things would be caught by those words not matching the file.
  [ "$OK" = 1 ] || return 1
  return 0
}

# --- the running process, through /proc/<pid>/mem -------------------------
#
# The same offsets as above, but of the LIVE image. Writing an r-x page this way
# is not a trick invented here: the arm writes its three state bytes exactly
# this way, and the RAM rehearsal in the recon doc put a hook in this process by
# the same route and watched the node follow it. A hook word is a single 4-byte
# aligned store, which is the smallest thing the CPU fetches, so the law sees
# either the factory word or ours - never half of each, whatever the fan thread
# is executing at that instant.
MEMPID=''
MEMBASE=''
mem_open() {
  MEMPID=$(pidof app_tx2)
  [ -n "$MEMPID" ] || { note "live: app_tx2 is not running"; return 1; }
  MEMBASE=$(awk '$3=="00000000" && $6=="'"$BIN"'"{split($1,a,"-");print a[1];exit}' /proc/$MEMPID/maps)
  [ -n "$MEMBASE" ] || { note "live: no offset-0 mapping of $BIN in /proc/$MEMPID/maps"; return 1; }
  return 0
}
mem_rd() { dd if=/proc/$MEMPID/mem bs=1 skip=$((0x$MEMBASE + $1)) count=$2 2>/dev/null | od -An -v -tx1 | tr -d ' \n'; }
mem_wr() { # $1=off $2=b64 $3=expected bytes
  local T
  T=/tmp/fanpatch.m
  printf %s "$2" | base64 -d > "$T" || { note "live: b64 decode failed"; return 1; }
  [ "$(wc -c < "$T")" = "$3" ] || { note "live: blob is $(wc -c < "$T") bytes, want $3"; rm -f "$T"; return 1; }
  dd if="$T" of=/proc/$MEMPID/mem bs=1 seek=$((0x$MEMBASE + $1)) conv=notrunc 2>/dev/null \
    || { note "live: dd into /proc/$MEMPID/mem at $1 failed"; rm -f "$T"; return 1; }
  rm -f "$T"; return 0
}
mem_zero() { dd if=/dev/zero of=/proc/$MEMPID/mem bs=1 count=$2 seek=$((0x$MEMBASE + $1)) conv=notrunc 2>/dev/null; }
mem_alive() { [ "$(pidof app_tx2)" = "$MEMPID" ] || { note "live: app_tx2 is not the process we came in on ($MEMPID -> $(pidof app_tx2))"; return 1; } ; return 0; }

# The PREVIOUS shape of this patch (until 2026-12-01) hooked the curve's CALL
# SITE at 0x27b54 rather than the word inside the law, and its cave began at the
# same 0x46930 this one needs. A rehearsal of it can therefore still be live in
# RAM - measured on this machine: 0x27b54 = 777b0014, cave bytes at 0x46930,
# state 00 3f 3f, nine hours after the fact. Same address, different registers,
# different meaning, so `live` takes it down BEFORE writing anything of its own,
# and refuses if that word is neither the factory's nor the one this project
# wrote there. Writing the new cave over a live old hook would have the old call
# site jump into a cave that expects a different w0 and a different return: that
# is a crash of the vendor's app, which is the one thing this mode may not do.
OLD_HOOK_OFF=162644          # 0x27b54, the curve's call site
OLD_PAT_HEX=777b0014         # b 0x46930, the previous scheme's hook word
OLD_FACT_B64=m///lw==        # 0x97ffff9b  bl 0x279c0 (factory, what it goes back to)
GAP_LEN=168                  # 0x46930..0x469d7: the whole gap, old cave included

# the same words as hex, read back out of the base64 above rather than typed a
# second time: a comparison against a hand-copied constant is a check that can
# only ever agree with itself
HOOK_FACT_HEX=$(printf %s "$HOOK_FACT_B64" | base64 -d | od -An -v -tx1 | tr -d ' \n')
HOOK_PAT_HEX=$(printf %s "$HOOK_PAT_B64" | base64 -d | od -An -v -tx1 | tr -d ' \n')
OLD_FACT_HEX=$(printf %s "$OLD_FACT_B64" | base64 -d | od -An -v -tx1 | tr -d ' \n')
CAVE_HEX=$(printf %s "$CAVE_B64" | base64 -d | od -An -v -tx1 | tr -d ' \n')

livefail() {
  note "live: $* - putting the live law back the way it was"
  mem_clean
  die "live failed: $*"
}

# take anything of ours out of the live law. Best effort by design: `unpatch`
# calls it after the file is factory again, and a failure here must not be
# allowed to leave the FLASH unrestored - the file is the thing that outlives a
# reboot. Every step says what it did. ONE step is not best-effort: the gap
# may only be zeroed after each hook word that pointed into it has been put
# back to factory AND read back as factory, because zeroing the destination
# under a hook that still jumps there turns the vendor's next tick into a jump
# into zeros. A return of 1 says "RAM is not fully cleaned - above says what
# is left".
mem_clean() {
  mem_open || return 1
  mem_zero "$STATE_OFF" 1                      # unarmed first: nothing of ours acts
  OLDOK=1
  H=$(mem_rd "$OLD_HOOK_OFF" 4)
  if [ "$H" = "$OLD_PAT_HEX" ]; then
    mem_wr "$OLD_HOOK_OFF" "$OLD_FACT_B64" 4 || OLDOK=
    [ "$(mem_rd "$OLD_HOOK_OFF" 4)" = "$OLD_FACT_HEX" ] || OLDOK=
    if [ -n "$OLDOK" ]; then
      note "  live: the previous scheme's hook at $OLD_HOOK_OFF is factory again"
    else
      note "  live: could not put $OLD_HOOK_OFF back factory (write or read-back)"
    fi
  fi
  NEWOK=1
  if [ "$(mem_rd "$HOOK_OFF" 4)" = "$HOOK_PAT_HEX" ]; then
    mem_wr "$HOOK_OFF" "$HOOK_FACT_B64" 4 || NEWOK=
    [ "$(mem_rd "$HOOK_OFF" 4)" = "$HOOK_FACT_HEX" ] || NEWOK=
    if [ -n "$NEWOK" ]; then
      note "  live: the hook at $HOOK_OFF is the factory word again"
    else
      note "  live: could not put $HOOK_OFF back factory (write or read-back)"
    fi
  fi
  if [ -z "$OLDOK" ] || [ -z "$NEWOK" ]; then
    note "  live: a hook word did not read back factory - NOT zeroing the cave under a live hook"
    return 1
  fi
  mem_zero "$CAVE_OFF" "$GAP_LEN"
  note "  live: cave gap zeroed, state byte zero (pid $MEMPID, base 0x$MEMBASE)"
  mem_alive || return 1
  return 0
}

# Put the law under the hook in state. Three bytes: the magic the cave looks
# for, the idle duty to hold, and where the rotor stands now, so the first tick
# eases from the real number instead of from a floor two units off. awk's %c is
# how a computed byte becomes a byte here (printf with \x escapes is not a
# promise busybox makes), and base64 is how it survives the trip into
# /proc/mem - the same two tricks `patch` uses on a file.
ARM_CURD=0
mem_arm() { # $1 = idle duty in percent
  local CUR CURD B EXP
  CUR=$(cat /dev/hwmon/pwm1 2>/dev/null)
  case "$CUR" in ''|*[!0-9]*) CUR=255 ;; esac   # never start easing from a bogus floor
  CURD=$((CUR * 100 / 255))
  B=$(awk -v m="$MAGIC" -v w="$1" -v c="$CURD" 'BEGIN{printf "%c%c%c", m, w, c}' | base64)
  [ -n "$B" ] || { note "arm: the state blob did not build"; return 1; }
  mem_wr "$STATE_OFF" "$B" 3 || { note "arm: the state would not be written"; return 1; }
  EXP=$(awk -v m="$MAGIC" -v w="$1" -v c="$CURD" 'BEGIN{printf "%02x%02x%02x", m, w, c}')
  [ "$(mem_rd "$STATE_OFF" 3)" = "$EXP" ] \
    || { note "arm: the state reads $(mem_rd "$STATE_OFF" 3), want $EXP"; return 1; }
  ARM_CURD=$CURD
  return 0
}

# the magic as hex, once: an expected value typed by hand is a check that can
# only ever agree with itself
MG_HEX=$(awk -v m="$MAGIC" 'BEGIN{printf "%02x", m}')

cmd=${1:-status}
case "$cmd" in
  status)
    R=$(classify "$BIN"); echo "bin: ${R%% *} sha=${R##* } ($BIN)"
    R=$(classify "$ORIG"); echo "orig: ${R%% *} sha=${R##* } ($ORIG)"
    [ -f "$BIN" ] && echo "hook word: $(rd "$BIN" "$HOOK_OFF" 4) (factory $(printf %s "$HOOK_FACT_B64" | base64 -d | od -An -v -tx1 | tr -d ' \n'), patched $(printf %s "$HOOK_PAT_B64" | base64 -d | od -An -v -tx1 | tr -d ' \n'))"
    [ -f "$BIN" ] && echo "cave head: $(rd "$BIN" "$CAVE_OFF" 8) (zero means unpatched)"
    P=$(pidof app_tx2)
    if [ -n "$P" ]; then
      M=$(awk '$3=="00000000" && $6=="'"$BIN"'"{split($1,a,"-");print a[1];exit}' /proc/$P/maps)
      if [ -n "$M" ]; then
        echo "live: pid=$P base=0x$M hook=$(dd if=/proc/$P/mem bs=1 skip=$((0x$M + HOOK_OFF)) count=4 2>/dev/null | od -An -v -tx1 | tr -d ' \n') state=$(dd if=/proc/$P/mem bs=1 skip=$((0x$M + STATE_OFF)) count=3 2>/dev/null | od -An -v -tx1 | tr -d ' \n')"
        echo "live: old call site $(dd if=/proc/$P/mem bs=1 skip=$((0x$M + OLD_HOOK_OFF)) count=4 2>/dev/null | od -An -v -tx1 | tr -d ' \n') (factory $OLD_FACT_HEX, the previous scheme $OLD_PAT_HEX)"
      else
        echo "live: pid=$P base not found in maps"
      fi
    else
      echo "live: app_tx2 not running"
    fi
    if [ -f "$MODE" ]; then
      echo "mode file: $(tr -dc 0-9 < "$MODE") ($MODE) - a boot arms the law at that idle duty"
    else
      echo "mode file: none ($MODE) - a boot leaves the fan to the vendor"
    fi
    ;;
  check)
    check; R=$?
    [ "$R" = 0 ] && echo "fanpatch: check ok - $BIN can be patched on this device"
    [ "$R" = 2 ] && echo "fanpatch: check ok - already patched"
    { [ "$R" = 0 ] || [ "$R" = 2 ]; } || die "check refused (see lines above)"
    ;;
  patch)
    check; R=$?
    [ "$R" = 2 ] && { echo "patch: already patched, nothing to do"; exit 0; }
    [ "$R" = 0 ] || die "patch refused before writing anything"
    # 2. the backup FIRST - from here, every crash point leaves a restorable device
    if [ ! -f "$ORIG" ]; then
      W="$ORIG.installing"
      cp "$BIN" "$W" || die "backup cp failed (nothing written)"
      [ "$(wc -c < "$W")" = "$FLEN" ] || { rm -f "$W"; die "backup size wrong (bin still factory)"; }
      [ "$(sha "$W")" = "$FSHA" ] || { rm -f "$W"; die "backup sha wrong (bin still factory)"; }
      mv -f "$W" "$ORIG" || die "backup rename failed (bin still factory)"
      note "backup: $ORIG holds the factory bytes"
    fi
    # 3. build the patched copy under a dot-name, verify, only then swap
    W=$(dirname "$BIN")/.app_tx2.patching
    cp "$BIN" "$W" || die "staging cp failed (bin factory, backup in place)"
    wr "$W" "$CAVE_OFF" "$CAVE_B64" "$CAVE_LEN" || { rm -f "$W"; die "cave write failed (bin factory, backup in place)"; }
    wr "$W" "$HOOK_OFF" "$HOOK_PAT_B64" "$HOOK_LEN" || { rm -f "$W"; die "hook write failed (bin factory, backup in place)"; }
    [ "$(wc -c < "$W")" = "$FLEN" ] || { rm -f "$W"; die "staged size changed (bin factory, backup in place)"; }
    S=$(sha "$W")
    [ "$S" = "$PSHA" ] || { rm -f "$W"; die "staged sha $S is not the builder's $PSHA (bin factory, backup in place)"; }
    chmod 755 "$W"
    mv -f "$W" "$BIN" || die "final rename failed (bin factory, backup in place)"
    note "patched: $BIN sha $PSHA; the app running NOW keeps the old code until it restarts"
    note "armed only through /proc/<pid>/mem - until then the patched binary is the factory law"
    note "want it obeyed NOW, without waiting for a start that only a reboot brings: 'live'"
    ;;
  live)
    # RAM has to end up agreeing with the file, because the file is what the next
    # exec maps. Injecting over a factory file would leave a process the binary
    # cannot reproduce, and the card would then be describing a machine that
    # does not exist - so this verb refuses that, and `patch` runs first.
    R=$(classify "$BIN")
    case "$R" in
      "patched "*) note "live: $BIN is the patched build, RAM can be brought to match it" ;;
      "factory "*) die "live refused: $BIN is factory. ON chains patch && live && arm; 'live' alone would change RAM that no file can reproduce" ;;
      *) die "live refused: $BIN is ${R%% *} (sha ${R##* }) - neither the factory build nor this patch's" ;;
    esac
    mem_open || die "live refused before writing anything"
    note "live: pid $MEMPID base 0x$MEMBASE node $(cat /dev/hwmon/pwm1 2>/dev/null) rpm $(cat /dev/hwmon/fan1_input 2>/dev/null)"
    # 1) nothing of ours may be acting while the law is being rewritten
    mem_zero "$STATE_OFF" 1
    [ "$(mem_rd "$STATE_OFF" 1)" = "00" ] || livefail "the state byte did not go to zero"
    # 2) the previous scheme, if it is the thing living at the old call site
    H=$(mem_rd "$OLD_HOOK_OFF" 4)
    case "$H" in
      "$OLD_FACT_HEX")
        note "live: nothing of ours at the old call site $OLD_HOOK_OFF" ;;
      "$OLD_PAT_HEX")
        note "live: the previous scheme is live at $OLD_HOOK_OFF, taking it down first"
        mem_wr "$OLD_HOOK_OFF" "$OLD_FACT_B64" 4 || livefail "the previous hook would not go back to factory"
        [ "$(mem_rd "$OLD_HOOK_OFF" 4)" = "$OLD_FACT_HEX" ] \
          || livefail "the old call site still reads $(mem_rd "$OLD_HOOK_OFF" 4)"
        sleep 2; mem_alive || livefail "the app did not survive taking the old hook down"
        note "live: old hook down, node $(cat /dev/hwmon/pwm1 2>/dev/null) - the vendor law is called directly again" ;;
      *)
        livefail "the word at the old call site is $H: neither factory nor our previous scheme" ;;
    esac
    # 3) the whole gap to zeros: whatever rehearsal was there may be longer
    mem_zero "$CAVE_OFF" "$GAP_LEN"
    case "$(mem_rd "$CAVE_OFF" "$GAP_LEN")" in
      *[!0]*) livefail "the cave gap did not read as zeros" ;;
    esac
    sleep 2; mem_alive || livefail "the app did not survive zeroing the gap"
    note "live: gap is zeros, node $(cat /dev/hwmon/pwm1 2>/dev/null)"
    # 4) the cave FIRST and verified, and only then the one word that reaches it:
    #    between these two writes nothing of ours is referenced by the law
    mem_wr "$CAVE_OFF" "$CAVE_B64" "$CAVE_LEN" || livefail "the cave would not be written"
    [ "$(mem_rd "$CAVE_OFF" "$CAVE_LEN")" = "$CAVE_HEX" ] \
      || livefail "the cave does not read back byte for byte as written"
    H=$(mem_rd "$HOOK_OFF" 4)
    if [ "$H" = "$HOOK_FACT_HEX" ]; then
      mem_wr "$HOOK_OFF" "$HOOK_PAT_B64" "$HOOK_LEN" || livefail "the hook word would not be written"
    elif [ "$H" != "$HOOK_PAT_HEX" ]; then
      livefail "the hook word in RAM is $H: neither factory nor this patch's"
    fi
    [ "$(mem_rd "$HOOK_OFF" 4)" = "$HOOK_PAT_HEX" ] || livefail "the hook word does not read back"
    sleep 2; mem_alive || livefail "the app did not survive the hook word"
    note "live: the cave is inside the running law, armed OFF - the duty is still the vendor's, byte for byte"
    echo "live: ok pid=$MEMPID hook=$(mem_rd "$HOOK_OFF" 4) cave=$(mem_rd "$CAVE_OFF" 4)..$(mem_rd $(($CAVE_OFF + $CAVE_LEN - 4)) 4) state=$(mem_rd "$STATE_OFF" 3)"
    ;;
  rearm)
    # The boot path's verb, and only that: it puts the three state bytes back
    # after an exec of an already-patched binary, which is the one thing a
    # reboot takes away (.bss is zeroed, and the zeroed magic means the factory
    # law). It NEVER injects code. A boot script that decided to rewrite a
    # running program's instructions on its own, with nobody watching, is not
    # something this project will do to a scanner unattended; if RAM is factory
    # code here, the boot says so in one line and the fan stays the vendor's.
    [ -f "$MODE" ] \
      || { note "rearm: no intent at $MODE - the module stays unarmed, which is the factory law";
           echo "rearm: skip no-intent"; exit 0; }
    W=$(tr -dc 0-9 < "$MODE")
    case "$W" in
      ''|*[!0-9]*) die "rearm: $MODE does not hold a plain number" ;;
    esac
    # the band matches the C side exactly, 18..40 inclusive: 40 is the law's
    # own floor, where ours degenerates to the vendor's numbers byte for byte,
    # and an older command line that typed 40 must still work (see
    # docs/scanner-fan-control.md, "The idle duty W is bounded")
    [ "$W" -ge "$IDLE_MIN" ] && [ "$W" -le "$FLOOR" ] \
      || die "rearm: $MODE says $W, the band this build was measured for is $IDLE_MIN..$FLOOR"
    R=$(classify "$BIN")
    case "$R" in
      "patched "*) : ;;
      *) note "rearm: $BIN is ${R%% *} - there is no patched law in the file to arm"
         echo "rearm: skip bin-not-patched"; exit 0 ;;
    esac
    # one writer: a fan loop of ours that booted from the same payload directory
    # already holds the node, and two writers on one duty is the fight the
    # patched law exists to end. Refusing is the answer, not a third writer
    for F in /tmp/exstar_fan.pid /userdata/exstar/fan/pid; do
      [ -f "$F" ] || continue
      LP=$(cat "$F" 2>/dev/null)
      case "$LP" in ''|*[!0-9]*) continue ;; esac
      kill -0 "$LP" 2>/dev/null || continue
      grep -q exstar "/proc/$LP/cmdline" 2>/dev/null || continue
      note "rearm: pid $LP ($F) is a fan loop holding the node - one writer only"
      echo "rearm: skip loop-running"; exit 0
    done
    mem_open || die "rearm: no running app_tx2 to arm"
    H=$(mem_rd "$HOOK_OFF" 4)
    if [ "$H" = "$HOOK_FACT_HEX" ]; then
      note "rearm: the running app is factory code (hook $H): the swap on flash waits for its start"
      note "rearm: 'live' does that injection, and it is a verb for a human, not for a boot"
      echo "rearm: skip app-is-factory-ram"; exit 0
    fi
    [ "$H" = "$HOOK_PAT_HEX" ] \
      || die "rearm: the hook word in RAM is $H - neither factory nor this patch's"
    if [ "$(mem_rd "$STATE_OFF" 1)" = "$MG_HEX" ]; then
      note "rearm: already armed at $(mem_rd $((STATE_OFF + 1)) 1) - nothing to do"
      echo "rearm: ok already-armed"; exit 0
    fi
    mem_arm "$W" || die "rearm: the state would not be armed"
    mem_alive || die "rearm: the app did not survive the arm"
    note "rearm: armed at $W % idle from cur $ARM_CURD %, node $(cat /dev/hwmon/pwm1 2>/dev/null) - the ramp is the cave's"
    echo "rearm: ok want=$W cur=$ARM_CURD state=$(mem_rd "$STATE_OFF" 3)"
    ;;
  persist)
    # The intent that survives a reboot, as one number in one file. Kept apart
    # from `arm` on purpose: the arm is what a running process holds right now,
    # this is what a future boot should make it. The card's ON writes both, so
    # they agree; writing them apart is possible, and the card then says which
    # one it saw.
    sub=${2:-status}
    if [ "$sub" = on ]; then
      W=${3:-}
      case "$W" in ''|*[!0-9]*) die "persist on wants the idle duty in percent: $IDLE_MIN..$FLOOR" ;; esac
      # same inclusive band as the C side and `rearm`: see the note there
      [ "$W" -ge "$IDLE_MIN" ] && [ "$W" -le "$FLOOR" ] \
        || die "persist on: $W is outside $IDLE_MIN..$FLOOR"
      R=$(classify "$BIN")
      case "$R" in
        "patched "*) : ;;
        *) die "persist refused: $BIN is ${R%% *} - there is no patched law for a boot to arm" ;;
      esac
      mkdir -p "$(dirname "$MODE")" || die "persist: cannot create $(dirname "$MODE")"
      # Order matters and it is the point of this block: the launcher first, the
      # helper second, the intent LAST. Each is something a boot needs, and the
      # intent is the only one a boot acts on - so it must not exist until both
      # the caller and the helper are in place. A failure at any step leaves a
      # device that arms nothing, which is the factory law.
      put_launcher
      # the boot has to find something to run, and it must be these bytes: an
      # intent without a helper is a note nobody can act on, and a helper copied
      # from a stale file is a boot running a version that no gate ever saw
      [ -f "$0" ] || die "persist: this script's own path ('$0') is not a readable file, so there is nothing to install as $HELPER"
      cp "$0" "$HELPER.tmp" || { rm -f "$HELPER.tmp"; die "persist: $HELPER would not be staged"; }
      cmp -s "$0" "$HELPER.tmp" \
        || { rm -f "$HELPER.tmp"; die "persist: the staged helper is not the script that staged it"; }
      sh -n "$HELPER.tmp" \
        || { rm -f "$HELPER.tmp"; die "persist: the staged helper does not parse"; }
      chmod 755 "$HELPER.tmp"
      mv -f "$HELPER.tmp" "$HELPER" \
        || { rm -f "$HELPER.tmp"; die "persist: $HELPER would not take its place"; }
      cmp -s "$0" "$HELPER" || die "persist: $HELPER does not read back as the bytes that wrote it"
      printf '%s\n' "$W" > "$MODE" || die "persist: $MODE would not be written"
      [ "$(tr -dc 0-9 < "$MODE")" = "$W" ] || die "persist: $MODE reads $(cat "$MODE")"
      note "persist: the promise is written: $MODE holds $W %, $HELPER is staged to act on it,"
      note "persist: and $INITD is the caller that does it at boot - with no PC on the cable"
      note "persist: nothing about the fan changes now - a boot is what reads this line"
      echo "persist: on $W helper=$HELPER launcher=$INITD"
    elif [ "$sub" = off ]; then
      if [ -f "$MODE" ]; then
        rm -f "$MODE" || die "persist: $MODE would not go away"
        note "persist: a boot now leaves the fan to the vendor"
      fi
      # the helper goes with the intent: a boot script must not keep a copy of a
      # patcher it will never be asked to run
      [ -f "$HELPER" ] && rm -f "$HELPER" && note "persist: $HELPER removed"
      # the launcher is shared with the legacy loop: see drop_launcher
      drop_launcher
      echo "persist: off"
    elif [ "$sub" = status ]; then
      if [ -f "$MODE" ]; then
        echo "persist: on $(tr -dc 0-9 < "$MODE") ($MODE)"
        # the number alone is not the promise: without a caller at boot it is a
        # note. Saying so here is the difference between the two.
        if grep -q "^$LMARK" "$INITD" 2>/dev/null; then
          echo "persist: the boot caller is installed at $INITD"
        else
          echo "persist: NO boot caller at $INITD - a boot will not arm anything"
        fi
      else
        echo "persist: off ($MODE)"
      fi
    else
      die "persist takes on <duty> | off | status"
    fi
    ;;
  unpatch)
    R=$(classify "$BIN")
    case "$R" in
      "factory "* ) note "bin is factory already"
        [ -f "$ORIG" ] && note "note: $ORIG still exists; remove it if you want the directory clean"
        if mem_open 2>/dev/null; then
          if [ "$(mem_rd "$HOOK_OFF" 4)" = "$HOOK_PAT_HEX" ]; then
            note "bin is factory but the RUNNING app carries our hook - cleaning RAM"
            mem_clean || note "  RAM not cleaned, a reboot does it"
          fi
        fi
        if [ -f "$MODE" ]; then
          rm -f "$MODE" || note "removing $MODE failed - delete it so a boot does not chase a law that is gone"
          note "note: $MODE was left over from an armed law; removed"
        fi
        [ -f "$HELPER" ] && rm -f "$HELPER" && note "note: $HELPER was left over; removed"
        drop_launcher
        echo "unpatch: nothing to do" ;;
      "patched "* )
        [ -f "$ORIG" ] || die "bin is patched but $ORIG is missing - restore from the factory image by hand, this script will not guess"
        [ "$(sha "$ORIG")" = "$FSHA" ] || die "$ORIG is not the factory bytes (sha $(sha "$ORIG")) - leaving everything alone"
        W="$BIN.restoring"
        cp "$ORIG" "$W" || die "restore cp failed (bin still patched)"
        [ "$(sha "$W")" = "$FSHA" ] || { rm -f "$W"; die "restored copy sha wrong (bin still patched)"; }
        chmod 755 "$W"
        mv -f "$W" "$BIN" || die "restore rename failed (bin still patched, orig intact)"
        rm -f "$ORIG" || note "bin is factory; removing $ORIG failed - do it by hand"
        # the boot's intent goes with the law it pointed at: a boot that armed a
        # factory binary would be a boot trying to arm nothing, and the mode
        # file would outlive the only thing that could explain it
        if [ -f "$MODE" ]; then
          rm -f "$MODE" || note "removing $MODE failed - delete it so a boot does not chase a law that is gone"
          note "unpatched: $MODE removed, a boot leaves the fan to the vendor"
        fi
        [ -f "$HELPER" ] && rm -f "$HELPER" && note "unpatched: $HELPER removed with it"
        drop_launcher
        note "unpatched: factory bytes at $BIN; the app running NOW kept the patched code until now"
        # ... and the RAM goes with it, because a file alone does not hand the fan
        # back: the process runs from its own mapping, not from the inode. Best
        # effort on purpose - the FLASH is factory whatever this reports.
        if mem_open 2>/dev/null; then
          if mem_clean; then
            note "unpatched: the running app is factory code again, this second"
          else
            note "unpatched: RAM was not fully cleaned (above) - a reboot finishes it"
          fi
        else
          note "unpatched: app_tx2 is not running, there is no RAM to clean"
        fi
        echo "unpatch: ok" ;;
      *) die "bin is ${R%% *} (sha ${R##* }) - this script restores only a patched $PSHA build" ;;
    esac
    ;;
  *)
    die "usage: fanpatch.sh status|check|patch|live|rearm|persist [on <duty>|off|status]|unpatch" ;;
esac
