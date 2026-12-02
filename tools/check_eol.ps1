<#
.SYNOPSIS
  Line endings: no CR CR LF, no stray CR, one style per file, LF where
  .gitattributes promises it.

.DESCRIPTION
  This found a real corruption, twice in one day. A script that reads a CRLF
  file, splits it on "\n" and joins it again with "\r\n" leaves every line
  ending with CR CR LF: the content is unchanged - git diff with -w even looks
  clean - but the file is now 13 KB heavier, its own tools read it differently
  (ripgrep counts the extra CR as a line break, so a line number reported by one
  tool is not the line another tool edits), and the next program to split it on
  "\r\n" sees an empty line after every real one. The same bug in a documentation
  splice rewrites every line of a file the commit was supposed to touch in three
  places, which turns a review into a diff nobody reads.

  The rule the repository already has, stated once and checked here:
  `* text=auto`, `tools/fan/* text eol=lf` (busybox ash treats a CR as part of
  the command, and build.ps1 embeds those scripts byte for byte into the exe),
  binaries untouched. On top of that: a file is one style, not both.

  A stray CR in a scanner-side shell script is the one entry on this list that
  can brick nothing but can definitely break a boot, which is why it is here and
  not only in .gitattributes.
#>
param(
    [string] $Root = (Join-Path $PSScriptRoot '..')
)
$ErrorActionPreference = 'Stop'

# the file types this gate reads; everything else in the tree is binary to it
$exts = @('.c', '.h', '.cc', '.cpp', '.hpp', '.md', '.py', '.ps1', '.psm1',
          '.sh', '.bat', '.cmd', '.txt', '.ini', '.html', '.json', '.xml',
          '.yml', '.yaml', '.toml', '.editorconfig', '.gitignore')

Push-Location $Root
try {
    $files = & git ls-files -z
    if ($LASTEXITCODE -ne 0) { throw 'git ls-files failed' }
    $names = ($files -split "`0") | Where-Object { $_ }
    $fail = 0
    $seen = 0
    foreach ($n in $names) {
        $ext = [IO.Path]::GetExtension($n).ToLower()
        if ($ext -notin $exts -and [IO.Path]::GetFileName($n) -ne '.gitignore') {
            continue
        }
        if (-not (Test-Path -LiteralPath $n)) { continue }     # deleted, staged
        $seen++
        $b = [IO.File]::ReadAllBytes($n)
        $crlf = 0; $lf = 0; $cr = 0; $crcr = 0
        for ($i = 0; $i -lt $b.Length; $i++) {
            if ($b[$i] -ne 0x0D) {
                if ($b[$i] -eq 0x0A -and ($i -eq 0 -or $b[$i - 1] -ne 0x0D)) { $lf++ }
                continue
            }
            if ($i + 1 -lt $b.Length -and $b[$i + 1] -eq 0x0A) {
                if ($i -gt 0 -and $b[$i - 1] -eq 0x0D) { $crcr++ } else { $crlf++ }
                $i++
            } else {
                $cr++                       # CR with no LF after it
            }
        }
        $why = @()
        if ($crcr) { $why += "CR CR LF x$crcr" }
        if ($cr)   { $why += "stray CR x$cr" }
        if ($crlf -and $lf) { $why += "mixed endings (CRLF $crlf, LF $lf)" }
        if ($n -like 'tools/fan/*') {
            # the payload that goes to busybox ash: LF only, .gitattributes says so
            if ($crlf) { $why += "CRLF in a scanner-side script ($crlf)" }
        }
        if ($why.Count) {
            '{0}: {1}' -f $n, ($why -join '; ')
            $fail = 1
        }
    }
    '{0} text file(s) checked, mismatches: {1}' -f $seen, $fail
    exit $fail
} finally {
    Pop-Location
}
