<#
.SYNOPSIS
  Checks the fan one-liners the manager sends to the scanner: their length
  against the ssh argument cap, and that the scanner's shell accepts them.

.DESCRIPTION
  Every `--scanner-fan` verb and the Scanner page's poll run a shell command on
  the device that is built in C out of literals and macros. Two things can go
  wrong in such a string and neither is a compile error:

    * it can outgrow the cap. runSsh passes the command to ssh.exe as one
      argument and the cap there is SSH_CMD_CAP in manager.c, applied by
      *truncating* rather than by refusing, so a long command answers with half
      a poll. The C file carries the same rule as a static assert; this prints
      the numbers and the headroom, so a change can be judged before it is
      built.

    * it can be invalid shell. `echo PL=` followed by a bare `if ...; then ...;
      fi` reads `echo PL=if`, a test, then a bare `then` - a syntax error, and
      the failure on a scanner is silent: the command prints nothing, the parser
      fills -1, and the card sits on "unknown" with the device answering. That is
      exactly what this found the first time it was run, in `PL=` and `PLOOP=`.

  So the commands are spliced out of src/manager.c the way the preprocessor
  builds them and replayed on the device. They are the read-only ones only -
  `echo`/`cat`/`df`/`grep`/`sha256sum` - which is what makes this safe to run
  against a machine you are using: nothing here arms, writes or stops anything.
  Templates with %s (the staging and installer verbs) are measured, not run.

.USAGE
  powershell -ExecutionPolicy Bypass -File fan_check_commands.ps1 [-Ip 192.168.40.3]
                 [-Password ***] [-LocalOnly]

  -LocalOnly measures the commands and never connects. Exit code is non-zero if a
  command is over the cap, if the shell rejects one, or if a key the fan card
  reads is missing from the answer.
#>
param(
    [string]$Ip = '192.168.40.3',
    [string]$User = 'root',
    [string]$Password = 'sn3d',
    [switch]$LocalOnly
)
$ErrorActionPreference = 'Stop'

# The cap lives in manager.c as SSH_CMD_CAP, the buffer runSsh carries the
# command in; a second literal here would just be a drift waiting to happen,
# so it is read from the source next to the static asserts.
$capM = [regex]::Match([IO.File]::ReadAllText((Join-Path (Split-Path -Parent $PSScriptRoot) 'src\manager.c')),
                       '\#define\s+SSH_CMD_CAP\s+(\d+)')
if (-not $capM.Success) { 'SSH_CMD_CAP not found in src\manager.c'; exit 1 }
$CAP = [int] $capM.Groups[1].Value
# what the fan card and `--scanner-fan status` parse, and so what has to be there
$WANTED = @{
    'SCAN_TELE_CMD' = 'PWM RPM FL PE PL PD PU FM1 FM2 FM3 PM'
    'FAN_INFO_CMD'  = 'PWM RPM T LOOP MODE CAL KICKS PERSIST PLOOP PSTATE PAPP PDIR'
    'FAN_PLOOP_CMD' = ''
}
$root = Split-Path -Parent $PSScriptRoot
$src  = Join-Path $root 'src\manager.c'
$t    = [IO.File]::ReadAllText($src)
$DQ   = [char]0x22
$BS   = [char]0x5C
$SQ   = [char]0x27
$fail = 0

# Reads C text the way the preprocessor sees it: comments and literals are units,
# string literals concatenate, identifiers between the literals survive (they are
# the paths and expressions spliced in), and the declaration ends at the first ';'
# that is in neither. Skipping comments matters: the comments in these declarations
# contain English quotes, and an literals-only scan mistakes them for a string and
# then swallows the real literals with.
function Read-CDecl([string]$text, [int]$from) {
    $s = New-Object Text.StringBuilder
    $i = $from
    while ($i -lt $text.Length) {
        $c = $text[$i]
        if ($c -eq '/' -and $i + 1 -lt $text.Length -and $text[$i + 1] -eq '/') {
            while ($i -lt $text.Length -and $text[$i] -ne "`n") { $i++ }
            continue
        }
        if ($c -eq '/' -and $i + 1 -lt $text.Length -and $text[$i + 1] -eq '*') {
            $i += 2
            while ($i + 1 -lt $text.Length -and
                   -not ($text[$i] -eq '*' -and $text[$i + 1] -eq '/')) { $i++ }
            $i += 2
            continue
        }
        if ($c -eq $DQ) {
            $i++
            while ($i -lt $text.Length) {
                if ($text[$i] -eq $BS) {
                    switch ($text[$i + 1]) {
                        'n'  { [void] $s.Append("`n") }
                        't'  { [void] $s.Append("`t") }
                        default { [void] $s.Append($text[$i + 1]) }
                    }
                    $i += 2
                    continue
                }
                if ($text[$i] -eq $DQ) { $i++; break }
                [void] $s.Append($text[$i])
                $i++
            }
            continue
        }
        if ($c -eq $SQ) {                             # char literal, not a command
            $i++
            while ($i -lt $text.Length -and $text[$i] -ne $SQ) {
                if ($text[$i] -eq $BS) { $i++ }
                $i++
            }
            $i++
            continue
        }
        if ($c -eq ';') { break }
        if ($c -match '[A-Za-z_]') {
            $j = $i
            while ($j -lt $text.Length -and $text[$j] -match '[A-Za-z0-9_]') { $j++ }
            [void] $s.Append($text.Substring($i, $j - $i))
            $i = $j
            continue
        }
        $i++
    }
    return $s.ToString()
}

$defs = @{}
foreach ($m in [regex]::Matches($t, '(?m)^\#define\s+(\w+)((?:[^\r\n]*\\\r?\n)*)[^\r\n]*')) {
    $body = $m.Value -replace '^\#define\s+\w+\s*', '' -replace "\\\r?\n", ' '
    if ($body.IndexOf($DQ) -ge 0) { $defs[$m.Groups[1].Value] = Read-CDecl $body 0 }
}
function Expand-Defs([string]$s) {
    for ($pass = 0; $pass -lt 4; $pass++) {
        $before = $s
        foreach ($k in $defs.Keys) { $s = $s.Replace($k, $defs[$k]) }
        if ($s -eq $before) { break }
    }
    return $s
}
function Get-Cmd([string]$name) {
    $i = $t.IndexOf('const char ' + $name + '[]')
    if ($i -lt 0) { throw "$name not found in $src" }
    return ((Expand-Defs (Read-CDecl $t ($t.IndexOf('=', $i) + 1)))) -replace "`r", ''
}

# ---- the length half -------------------------------------------------------
$body = [ordered]@{}
foreach ($name in $WANTED.Keys) {
    $cmd = Get-Cmd $name
    $left = $CAP - $cmd.Length
    '{0,-14} {1,5} chars   headroom {2,4}' -f $name, $cmd.Length, $left
    if ($left -lt 0) { "{0}: over the {1}-character cap" -f $name, $CAP; $fail = 1 }
    if ($cmd -match '(SCAN|FAN)_[A-Z][A-Z0-9_]+') {
        '  ! not fully expanded: ' + (([regex]::Matches($cmd, '(SCAN|FAN)_[A-Z0-9_]+') |
            ForEach-Object { $_.Value } | Sort-Object -Unique) -join ' ')
        $fail = 1
    }
    if (-not $cmd.Contains('%')) { $body[$name] = $cmd }
}

# The patch verb is a template (stays out of the run list on its %s), and the
# thing it actually runs is a shipped file, not a C literal. So the file is
# measured here and sent in the shell half: sh -n on the scanner plus a
# read-only `status`, because `sh -n` on zero bytes passes (measured) and the
# count is what catches a truncated upload.
$tmpl = (Get-Cmd 'FANPATCH_CMD_TMPL').Replace('%s', 'patch-status')
'{0,-14} {1,5} chars   headroom {2,4}' -f 'FANPATCH_CMD', $tmpl.Length, ($CAP - $tmpl.Length)
if ($CAP - $tmpl.Length -lt 0) { "FANPATCH_CMD_TMPL: over the $CAP-character cap"; $fail = 1 }
$fpatch = ([IO.File]::ReadAllText((Join-Path $root 'tools\fan\fanpatch.sh'))) -replace "`r", ''
'fanpatch.sh    {0,5} bytes (local)' -f [Text.Encoding]::ASCII.GetByteCount($fpatch)

# ---- the card's ON question ------------------------------------------------
# The question is a literal formatted with six numbers (idle duty twice, the
# floor, the parity degree, the two steps) into a fixed buffer in scClick.
# swprintf truncates rather than refuses on some paths and fails on others, so
# a text that outgrows the buffer shows a sentence cut in half - which is how
# this was found: the last line ("Rollback: switch it off") had been dropped.
# Measured here, worst case for every specifier (three digits).
$onI = $t.IndexOf('static const wchar_t *const FAN_ON')
$onJ = $t.IndexOf('static const wchar_t *const FAN_OFF')
if ($onI -lt 0 -or $onJ -lt $onI) { 'FAN_ON not found in ' + $src; $fail = 1 }
else {
    $on = ''
    foreach ($m in [regex]::Matches($t.Substring($onI, $onJ - $onI),
                                     'L"((?:[^"\\]|\\.)*)"')) {
        $on += $m.Groups[1].Value
    }
    # compiled length: every escape is one character, %d is the widest duty
    $on = $on -replace '\\x[0-9A-Fa-f]{1,4}', 'X' -replace '\\u[0-9A-Fa-f]{4}', 'X'
    $on = $on -replace '\\.', 'X'
    $onFmt = $on.Replace('%%', '%').Replace('%d', '100')
    if ($on.Replace('%%', '').Replace('%d', '').Contains('%')) {
        'FAN_ON: a % specifier nobody passes an argument for'; $fail = 1
    }
    $bufM = [regex]::Match($t, 'wchar_t\s+onMsg\[(\d+)\]')
    if (-not $bufM.Success) { 'FAN_ON: no onMsg buffer found in scClick'; $fail = 1 }
    else {
        $cap2 = [int] $bufM.Groups[1].Value
        $left2 = $cap2 - $onFmt.Length - 1        # the terminator is one more
        'FAN_ON         {0,5} chars   buffer {1,5}   headroom {2,4}' -f `
            $onFmt.Length, $cap2, $left2
        if ($left2 -lt 0) { "FAN_ON: over onMsg[$cap2] - it would be cut"; $fail = 1 }
    }
}

if ($LocalOnly) {
    'LocalOnly: not connecting.'
    exit $fail
}

# ---- the shell half --------------------------------------------------------
if (-not (Get-Command ssh.exe -ErrorAction SilentlyContinue)) {
    throw "ssh.exe not found - install the optional Windows feature 'OpenSSH Client'."
}
$askPath = Join-Path $env:TEMP ("exsm_askpass_{0}.cmd" -f $PID)
$khPath  = Join-Path $env:TEMP  'exsm_known_hosts'

# one script, pushed as base64 over stdin, carrying every command in a quoted
# heredoc: no shell on the way in touches them, and the runner is LF because a
# trailing \r makes `fi` a different word to the shell.
$L = New-Object Collections.ArrayList
[void] $L.Add('mkdir -p /tmp/exstar.fand')
foreach ($name in $body.Keys) {
    $n = $name.ToLower()
    [void] $L.Add("cat > /tmp/exstar.fand/$n.sh <<'XEOF'")
    [void] $L.Add($body[$name])
    [void] $L.Add('XEOF')
    [void] $L.Add('echo "=== ' + $name + ' ==="')
    [void] $L.Add('sh /tmp/exstar.fand/' + $n + '.sh 2>&1; echo "' + $name + ' rc=$?"')
}
# the patch script itself, in the same runner: landed size, parse, read-only verb
[void] $L.Add("cat > /tmp/exstar.fand/fanpatch_chk.sh <<'XEOF2'")
[void] $L.Add($fpatch.TrimEnd("`n"))
[void] $L.Add('XEOF2')
[void] $L.Add('echo FANPATCH_SIZE=$(wc -c < /tmp/exstar.fand/fanpatch_chk.sh)')
[void] $L.Add('sh -n /tmp/exstar.fand/fanpatch_chk.sh; echo fanpatch_parse rc=$?')
[void] $L.Add('sh /tmp/exstar.fand/fanpatch_chk.sh status >/dev/null 2>&1; echo fanpatch_status rc=$?')
[void] $L.Add('rm -f /tmp/exstar.fand/fanpatch_chk.sh')
$runner = (($L -join "`n") -replace "`r", '') + "`n"
$b64 = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes($runner))
$inPath = Join-Path $env:TEMP ("exsm_cmds_{0}.b64" -f $PID)
[IO.File]::WriteAllText($inPath, $b64)

Set-Content -Path $askPath -Value "@echo off`r`necho $Password`r`n" -Encoding ascii
$env:SSH_ASKPASS = $askPath
$env:SSH_ASKPASS_REQUIRE = 'force'
$sshArgs = @('-o', 'StrictHostKeyChecking=accept-new',
             '-o', "UserKnownHostsFile=$khPath",
             '-o', 'ConnectTimeout=8', '-o', 'LogLevel=ERROR',
             "$User@$Ip",
             'mkdir -p /tmp/exstar.fand; base64 -d > /tmp/exstar.fand/c.sh; ' +
             'sh /tmp/exstar.fand/c.sh 2>&1')
$outPath = Join-Path $env:TEMP ("exsm_cmds_{0}.out" -f $PID)
$errPath = Join-Path $env:TEMP ("exsm_cmds_{0}.err" -f $PID)
try {
    $p = Start-Process -FilePath ssh.exe -ArgumentList $sshArgs `
          -RedirectStandardInput $inPath -RedirectStandardOutput $outPath `
          -RedirectStandardError $errPath -PassThru -NoNewWindow
    if (-not $p.WaitForExit(120000)) { $p.Kill(); throw 'ssh timed out' }
    $out = (Get-Content $outPath -ErrorAction SilentlyContinue) -join "`n"
} finally {
    Remove-Item $askPath, $inPath -ErrorAction SilentlyContinue
}
if (-not $out) {
    'no answer from ' + $Ip + ' - ' + ((Get-Content $errPath -ErrorAction SilentlyContinue) -join ' ')
    exit 1
}
$text = $out
$block = @{}
foreach ($m in [regex]::Matches($text, '(?ms)=== (\w+) ===\r?\n(.*?)(?=\r?\n=== |\z)')) {
    $block[$m.Groups[1].Value] = $m.Groups[2].Value
}
foreach ($name in $body.Keys) {
    if (-not $block.ContainsKey($name)) { "$name : no output block"; $fail = 1; continue }
    $b = $block[$name]
    $rc = [regex]::Match($b, ($name + ' rc=(\d+)'))
    if (-not $rc.Success) { "$name : no rc line"; $fail = 1; continue }
    if ([int]$rc.Groups[1].Value -ne 0) {
        "$name : rc=$($rc.Groups[1].Value)"; $fail = 1
    }
    if ($b -match 'syntax error|unexpected') {
        "$name : the shell rejected it"
        ($b -split "`n" | Select-Object -First 2) | ForEach-Object { '    ' + $_ }
        $fail = 1
    }
    $missing = @()
    foreach ($k in ($WANTED[$name] -split ' ')) {
        if ($k -and $b -notmatch ('(?m)^' + $k + '=')) { $missing += $k }
    }
    if ($missing.Count) { "$name : keys missing: " + ($missing -join ' '); $fail = 1 }
    else { "$name : ok, keys present" }
}
# the fanpatch.sh verdict: same bytes, parses, and `status` answers with rc 0
$fpWant = [Text.Encoding]::ASCII.GetByteCount($fpatch)
$m = [regex]::Match($text, 'FANPATCH_SIZE=(\d+)')
if (-not $m.Success) { 'fanpatch.sh : no SIZE line'; $fail = 1 }
elseif ([int]$m.Groups[1].Value -ne $fpWant) {
    "fanpatch.sh : landed $($m.Groups[1].Value) bytes, the file is $fpWant"; $fail = 1
}
$fpOk = $true
foreach ($ph in 'parse', 'status') {
    $rc = [regex]::Match($text, "fanpatch_$ph rc=(\d+)")
    if (-not $rc.Success -or [int]$rc.Groups[1].Value -ne 0) {
        "fanpatch.sh $ph failed (rc=$($rc.Groups[1].Value))"; $fail = 1; $fpOk = $false
    }
}
if ($fpOk) { 'fanpatch.sh : ok, byte-exact, parses on the scanner, status runs' }
'--- what the device answered ---'
$text
exit $fail
