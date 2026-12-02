<#
.SYNOPSIS
  Checks that the boot promise is wired the same way in every file that spells
  a part of it.

.DESCRIPTION
  The promise "a boot arms the module with no PC on the cable" is carried by
  four files that have to agree on three names, and none of the disagreements is
  a compile error or a shell error:

    src\manager.c            FAN_LMARK, FAN_INITD, and the PM= poll test
    tools\fan\fanpatch.sh    LMARK, INITD, HELPER, LAUNCHER, put_launcher
    tools\fan\faninst.sh     LMARK (the same launcher, installed by the loop)
    tools\fan\S06exstar-fan  the marker in its header, and the helper it runs

  What a drift looks like from the outside, and why each one is silent:

    * a marker spelled differently in one file -> `put_launcher` refuses to
      install a launcher it does not recognise, or the PM= poll stops matching
      and the card quietly says "this PC re-arms" on a machine that does not
      need the PC;
    * the helper renamed in fanpatch.sh but not in the launcher -> the boot
      looks for a file that is not there, logs one line, and the fan is the
      vendor's law from then on;
    * FAN_INITD moved in one place -> the launcher is installed at one path and
      the poll asks about another.

  So the check is not "do these files mention each other" but "do they spell the
  same name". Exit code is non-zero on any mismatch.
#>
param(
    [string] $Root = (Join-Path $PSScriptRoot '..')
)
$ErrorActionPreference = 'Stop'

$root = (Resolve-Path $Root).Path
function Text([string] $rel) { [IO.File]::ReadAllText((Join-Path $root $rel)) }

$mgr = Text 'src\manager.c'
$fp  = Text 'tools\fan\fanpatch.sh'
$fi  = Text 'tools\fan\faninst.sh'
$s06 = Text 'tools\fan\S06exstar-fan'

$bad = 0
function Check([string] $what, $got, $want) {
    $ok = ($got -eq $want)
    $g = if ($null -eq $got) { '<missing>' } else { $got }
    $w = if ($null -eq $want) { '<missing>' } else { $want }
    "  {0}  {1}: {2}" -f $(if ($ok) { 'ok  ' } else { 'FAIL' }), $what, $g
    if (-not $ok) { "        want: $w"; $script:bad++ }
}

function One([string] $text, [string] $pattern, [string] $what) {
    $m = [regex]::Match($text, $pattern)
    if (-not $m.Success) { "  FAIL  ${what}: not found"; $script:bad++; return $null }
    return $m.Groups[1].Value
}

"gate: the boot promise is spelled the same in manager.c, fanpatch.sh, faninst.sh, S06exstar-fan"

# ---- the marker: four spellings, one string ---------------------------------
$mark = @{
    'manager.c'   = One $mgr '#define\s+FAN_LMARK\s+"([^"]+)"'      'FAN_LMARK in manager.c'
    'fanpatch.sh' = One $fp  "(?m)^LMARK='([^']+)'"                  'LMARK in fanpatch.sh'
    'faninst.sh'  = One $fi  "(?m)^LMARK='([^']+)'"                  'LMARK in faninst.sh'
}
# the launcher carries the marker as a comment line, which is what grep sees at
# boot: an exact whole-line match, not a substring anywhere in the file
$s06mark = [regex]::Match($s06, '(?m)^(# ExStar.*)$').Groups[1].Value
Check 'fanpatch.sh LMARK == manager.c FAN_LMARK' $mark['fanpatch.sh'] $mark['manager.c']
Check 'faninst.sh  LMARK == manager.c FAN_LMARK' $mark['faninst.sh']  $mark['manager.c']
Check 'S06 header line == manager.c FAN_LMARK'   $s06mark            $mark['manager.c']

# ---- the poll's own test: the marker with dots for spaces -------------------
# The PM= one-liner carries no quotes of any kind, and `#` unquoted starts a
# shell comment, so the leading `# ` is dropped and the spaces become `.`. If the
# marker changes, this string has to change with it or the card starts lying.
$dotted = ($mark['manager.c'] -replace '^#\s*', '') -replace ' ', '.'
Check 'manager.c PM= tests the same marker' ($mgr.Contains($dotted)) $true

# ---- the paths: one install path, one helper name ---------------------------
$initd = One $fp '(?m)^INITD=\$\{FAN_INITD:-([^}]+)\}' 'INITD in fanpatch.sh'
$minitd = One $mgr '#define\s+FAN_INITD\s+"([^"]+)"'   'FAN_INITD in manager.c'
Check 'fanpatch.sh INITD == manager.c FAN_INITD' $initd $minitd

$helper = One $fp '(?m)^HELPER=\$\{FAN_HELPER:-([^}]+)\}' 'HELPER in fanpatch.sh'
$hname = Split-Path $helper -Leaf
# the launcher runs the helper by name, twice: the sanity answer and the verb
Check 'S06 runs the helper fanpatch.sh installs' `
      ($s06.Contains("`$PAYLOAD/$hname")) $true

$launcher = One $fp '(?m)^LAUNCHER=\$\{FAN_LAUNCHER_SRC:-([^}]+)\}' 'LAUNCHER in fanpatch.sh'
$lname = Split-Path $launcher -Leaf
# the manager stages the launcher under this name, and put_launcher reads it
Check 'manager.c stages the launcher under that name' `
      ($mgr.Contains('"S06exstar-fan"') -and $mgr.Contains('L"FAN_LAUNCHER"')) $true
Check 'S06exstar-fan is the name staged' ($lname) 'S06exstar-fan'

# ---- the wiring: who calls whom --------------------------------------------
Check 'S06 has an _rearm verb' ($s06.Contains('_rearm)')) $true
Check 'S06 calls the helper''s rearm verb' ($s06.Contains("`$PAYLOAD/fanpatch`" rearm")) $true
Check 'persist on installs the launcher' ($fp.Contains('put_launcher')) $true
Check 'put_launcher refuses a foreign boot script' `
      ($fp.Contains('is not ours; not touching a boot script')) $true
Check 'manager.c stages the launcher for persist on' `
      ([regex]::IsMatch($mgr, 'strncmp\(verb, "persist on", 10\)[\s\S]{0,200}FAN_LAUNCHER')) $true

if ($bad) { "FAIL: $bad mismatch(es)"; exit 1 }
'PASS: one promise, one set of names'
