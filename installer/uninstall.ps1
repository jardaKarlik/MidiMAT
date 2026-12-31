#Requires -Version 5.1
<#
.SYNOPSIS
    Removes a per-user MidiMAT install made by install.ps1.

.DESCRIPTION
    Stops any running MidiMAT/midimat-server processes, removes the Startup and
    Desktop shortcuts install.ps1 may have created, and deletes the installed app
    folder. Does NOT uninstall loopMIDI (a shared system driver other apps may use)
    and does NOT revert the Traktor Settings.tsi out-port edit - see
    docs/ARCHITECTURE.md for how to undo that by hand if needed.
#>
[CmdletBinding()]
param([switch]$Unattended)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$InstallRoot = Join-Path $env:LOCALAPPDATA 'Programs\MidiMAT'
$StateDir    = Join-Path $env:LOCALAPPDATA 'MidiMAT'
$StateFile   = Join-Path $StateDir 'install-state.json'

function Write-Banner {
    $lines = @(
        '============================================================',
        '||                                                        ||',
        '||              M I D I M A T  -  U N I N S T A L L       ||',
        '||                                                        ||',
        '============================================================'
    )
    Write-Host ''
    foreach ($line in $lines) { Write-Host $line -ForegroundColor Cyan }
    Write-Host ''
}

try { $Host.UI.RawUI.WindowTitle = 'MidiMAT - Uninstalling...' } catch { }
Write-Banner

Write-Host '  Stopping MidiMAT if it is running...' -ForegroundColor DarkCyan
Get-Process -Name 'MidiMAT', 'midimat-server' -ErrorAction SilentlyContinue |
    Stop-Process -Force -ErrorAction SilentlyContinue

$state = $null
if (Test-Path $StateFile) {
    try { $state = Get-Content $StateFile -Raw | ConvertFrom-Json } catch { $state = $null }
}

function Get-StateValue {
    param($State, [string]$Name)
    if ($State -and ($State.PSObject.Properties.Name -contains $Name)) { return $State.$Name }
    return $null
}

$startupLink = Get-StateValue $state 'StartupLink'
if (-not $startupLink) { $startupLink = Join-Path ([Environment]::GetFolderPath('Startup')) 'MidiMAT.lnk' }
$desktopLink = Get-StateValue $state 'DesktopLink'
if (-not $desktopLink) { $desktopLink = Join-Path ([Environment]::GetFolderPath('Desktop')) 'run.cmd' }
# Older installs created a Desktop .lnk instead of run.cmd - clean that up too if present.
$legacyDesktopLink = Join-Path ([Environment]::GetFolderPath('Desktop')) 'MidiMAT.lnk'

foreach ($link in @($startupLink, $desktopLink, $legacyDesktopLink)) {
    if (Test-Path $link) {
        Remove-Item $link -Force
        Write-Host "  Removed $link" -ForegroundColor Green
    }
}

if (Test-Path $InstallRoot) {
    Remove-Item $InstallRoot -Recurse -Force
    Write-Host "  Removed $InstallRoot" -ForegroundColor Green
} else {
    Write-Host "  $InstallRoot was already gone." -ForegroundColor DarkGray
}

if (Test-Path $StateFile) { Remove-Item $StateFile -Force }
$setupDir = Join-Path $StateDir 'setup'
if (Test-Path $setupDir) { Remove-Item $setupDir -Recurse -Force }
if ((Test-Path $StateDir) -and -not (Get-ChildItem $StateDir -ErrorAction SilentlyContinue)) {
    Remove-Item $StateDir -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host '  MidiMAT has been removed.' -ForegroundColor Green
Write-Host '  loopMIDI was left installed - it is a shared system driver other apps may use.' -ForegroundColor DarkGray
Write-Host '  Your Traktor Settings.tsi out-port mapping was not reverted.' -ForegroundColor DarkGray
try { $Host.UI.RawUI.WindowTitle = 'MidiMAT - Uninstalled' } catch { }
