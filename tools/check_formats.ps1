<#
.SYNOPSIS
  Checks every printf-style call in src\*.c: does the format string have as
  many specifiers as the call passes arguments?

.DESCRIPTION
  This found a real crash. The Silent Fan switch built its CLI chain with

      wsprintfA(args, "--scanner-fan stop --scanner-ip %s"
                " && --scanner-fan patch --scanner-ip %s"
                " && --scanner-fan arm --fan-duty %d --scanner-ip %s",
                ip, ip, pct);

  four specifiers, three arguments. wsprintfA lives in USER32.dll, does not
  count arguments and does not check them, so the fourth %s was read off the
  stack: the manager died inside USER32.dll with an access violation the first
  time the switch was clicked on, after the confirmation and before anything
  reached the scanner. Nothing on the device moved, which is the only reason
  this was a crash and not a broken command line.

  The fix is snprintf, which the compiler checks (C4473 for too few arguments),
  plus this gate for the calls the compiler cannot see: a format built from a
  variable, and any wsprintf that comes back. A mismatch here is either a crash
  waiting for a click or a command line carrying a pointer from somewhere else.

  Narrow on purpose: only calls whose format is a string literal in the same
  call are counted, `%.*s` is charged the extra int, `%%` nothing.
#>
param(
    [string] $Path = (Join-Path $PSScriptRoot '..\src')
)
$ErrorActionPreference = 'Stop'

# dest and format position per family: swprintf/snprintf take a count,
# wsprintf and sprintf do not
$families = @(
    @{ name = 'swprintf';  fmt = 2 },
    @{ name = '_snprintf'; fmt = 2 },
    @{ name = 'snprintf';  fmt = 2 },
    @{ name = 'wsprintfA'; fmt = 1 },
    @{ name = 'wsprintfW'; fmt = 1 },
    @{ name = 'sprintf';   fmt = 1 }
)

function Get-CallArgs([string] $text, [int] $open) {
    # split text[open] == '(' into top-level arguments
    $depth = 0; $cur = New-Object Text.StringBuilder; $out = @()
    for ($i = $open; $i -lt $text.Length; ) {
        $c = $text[$i]
        if ($c -eq '"') {
            $j = $i + 1
            while ($j -lt $text.Length) {
                if ($text[$j] -eq '\') { $j += 2; continue }
                if ($text[$j] -eq '"') { break }
                $j++
            }
            [void] $cur.Append($text.Substring($i, $j - $i + 1)); $i = $j + 1
            continue
        }
        if ($c -eq "'") {
            $j = $i + 1
            while ($j -lt $text.Length -and $text[$j] -ne "'") {
                if ($text[$j] -eq '\') { $j++ }
                $j++
            }
            [void] $cur.Append($text.Substring($i, $j - $i + 1)); $i = $j + 1
            continue
        }
        if ($c -in '(', '[', '{') { $depth++ }
        elseif ($c -in ')', ']', '}') {
            $depth--
            if ($depth -eq 0) { $out += $cur.ToString(); return ,$out }
        }
        if ($c -eq ',' -and $depth -eq 1) { $out += $cur.ToString(); $cur = New-Object Text.StringBuilder }
        else { [void] $cur.Append($c) }
        $i++
    }
    return $null
}

function Get-Format([string] $arg) {
    # the literal text of a format only when the argument is nothing but
    # (possibly concatenated) string literals; $null otherwise
    $strs = [regex]::Matches($arg, '"(?:[^"\\]|\\.)*"')
    $rest = [regex]::Replace($arg, '"(?:[^"\\]|\\.)*"', '').Trim()
    if ($strs.Count -eq 0 -or $rest.Length -gt 0) { return $null }
    return (($strs | ForEach-Object { $_.Value.Substring(1, $_.Value.Length - 2) }) -join '')
}

$fail = 0
$files = Get-ChildItem -Path $Path -Filter *.c -Recurse
foreach ($f in $files) {
    $text = [IO.File]::ReadAllText($f.FullName)
    foreach ($fam in $families) {
        foreach ($m in [regex]::Matches($text, "\b$($fam.name)\s*\(")) {
            $open = $text.IndexOf('(', $m.Index)
            $args = Get-CallArgs $text $open
            if (-not $args -or $args.Count -le $fam.fmt) { continue }
            $fmt = Get-Format $args[$fam.fmt]
            if ($null -eq $fmt) { continue }
            # `%%` is one literal percent and no argument: counting it as a
            # specifier, or leaving its second `%` next to a letter, is how
            # this gate would cry wolf on a shell script full of printf "%%"
            $fmt = $fmt.Replace('%%', '')
            $spec = [regex]::Matches($fmt, '%[-+ #0]*([\d*]*(?:\.[\d*]+)?)[hlL]*([diuoxXfFeEgGaAcsSpn])')
            $want = $spec.Count
            foreach ($s in $spec) {
                if ($s.Groups[1].Value.Contains('*')) { $want++ }   # the precision is an argument too
            }
            $got = $args.Count - $fam.fmt - 1
            if ($want -ne $got) {
                $line = $text.Substring(0, $m.Index).Split("`n").Count
                "{0}:{1}: {2}: {3} specifier(s), {4} argument(s)  |  {5}" -f `
                    $f.Name, $line, $fam.name, $want, $got, $fmt.Substring(0, [Math]::Min(70, $fmt.Length))
                $fail = 1
            }
        }
    }
}
'{0} file(s), mismatches: {1}' -f $files.Count, $fail
exit $fail
