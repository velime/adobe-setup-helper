<#
Builds PhotoshopNoHands.cmd (single-file launcher) from PhotoshopNoHands.ps1.

The .cmd embeds the PowerShell script after a marker line. On start it extracts
the embedded script (from the LAST occurrence of the marker) to %TEMP% and runs
it. This keeps the download/installation to a single double-clickable file while
the .ps1 stays the readable source of truth.

Usage:  powershell -NoProfile -ExecutionPolicy Bypass -File tools\build-cmd.ps1
#>
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$ps1 = Join-Path $root 'PhotoshopNoHands.ps1'
$cmd = Join-Path $root 'PhotoshopNoHands.cmd'
if (-not (Test-Path -LiteralPath $ps1)) { throw "Missing $ps1" }

$script = [IO.File]::ReadAllText($ps1)
$marker = '###PSBEGIN###'

$bat = @'
@echo off
rem PhotoshopNoHands.cmd - one-file no-hands installer + patcher for Adobe Photoshop
rem Extracts the embedded PowerShell script to %TEMP% and runs it (the script self-elevates).
setlocal
set "SELF=%~f0"
set "TMP1=%TEMP%\PhotoshopNoHands_%RANDOM%.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$raw=[IO.File]::ReadAllText('%SELF%'); $i=$raw.LastIndexOf('###PSBEGIN###'); if($i -lt 0){exit 1}; [IO.File]::WriteAllText('%TMP1%',$raw.Substring($i+14),[Text.UTF8Encoding]::new($false))"
if not exist "%TMP1%" (echo failed to extract script & pause & exit /b 1)
powershell -NoProfile -ExecutionPolicy Bypass -File "%TMP1%" %*
exit /b
'@

$out = $bat + "`r`n" + $marker + "`r`n" + $script
[IO.File]::WriteAllText($cmd, $out, [Text.UTF8Encoding]::new($false))
Write-Host ("Built {0} ({1} bytes)" -f $cmd, (Get-Item -LiteralPath $cmd).Length)
