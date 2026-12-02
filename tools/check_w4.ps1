<#
.SYNOPSIS
  Compiles src/manager.c with /W4 and fails on any warning C.

.DESCRIPTION
  The manager is a single translation unit of ~12.5k lines, and at /W3 the
  compiler stays quiet about exactly the classes of mistake that pile up in a
  file that size: an unused parameter left behind by a signature that lost its
  use, a local computed and never read, a name shadowing an outer one, a
  printf-style call whose varargs were not annotated. /W4 reports all of them,
  and the tree is kept at zero, so the next warning is news rather than noise.

  Only the compile is checked: no link, no resources, nothing written outside
  build\obj. The flags are build.ps1's own compile line plus /W4 /TP, so the
  warning set matches the shipped binary's compilation.

.USAGE
  powershell -ExecutionPolicy Bypass -File tools\check_w4.ps1
#>
param(
    [string] $Source = 'src\manager.c'
)
$ErrorActionPreference = 'Stop'
$root = Join-Path $PSScriptRoot '..'

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
if (!(Test-Path $vswhere)) { throw 'vswhere.exe not found - install the VC++ tools' }
$vsPath = & $vswhere -latest -products * `
    -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 `
    -property installationPath
if (-not $vsPath) { throw 'No Visual Studio installation with C++ tools found.' }
$vcvars = Join-Path $vsPath 'VC\Auxiliary\Build\vcvars64.bat'
if (!(Test-Path $vcvars)) { throw "vcvars64.bat not found: $vcvars" }

if (-not (Test-Path -LiteralPath (Join-Path $root 'build\obj'))) {
    New-Item -ItemType Directory -Force -Path (Join-Path $root 'build\obj') | Out-Null
}
$log = Join-Path $env:TEMP 'exsm_w4.log'
$cl = 'cl /nologo /W4 /O2 /MT /GS- /utf-8 /D_CRT_SECURE_NO_WARNINGS /TP /c ' +
      ('"{0}" /Fobuild\obj\w4_check.obj' -f $Source)
$cmd = ('"{0}" >nul && cd /d "{1}" && {2}' -f $vcvars, $root, $cl)
cmd /c $cmd 2>&1 | Out-File -Encoding utf8 $log

$warns = @(Select-String -Path $log -Pattern 'warning C' | ForEach-Object { $_.Line.Trim() })
foreach ($w in $warns) { $w }
'{0}: {1} warning(s)' -f $Source, $warns.Count
if ($LASTEXITCODE -ne 0) {
    'compile failed - see ' + $log
    exit 1
}
exit [int][bool]$warns.Count
