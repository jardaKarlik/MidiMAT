#Requires -Version 5.1
<#
.SYNOPSIS
    MidiMAT installer — per-user install, with optional login autostart and desktop shortcut.

.DESCRIPTION
    Plain PowerShell, no MSI/EXE wrapper (deliberate — see installer/README.md). Installs
    MidiMAT to %LOCALAPPDATA%\Programs\MidiMAT for the current user only (no admin needed
    for MidiMAT itself). loopMIDI is a separate vendor product: this script downloads the
    SAME pinned, SHA-256-verified archive that app/Services/LoopMidiInstaller.cs installs,
    for the one-time case where MidiMAT hasn't been run yet. Keep the two pins in sync.

.PARAMETER Unattended
    Skip interactive prompts. Use -StartAtLogin/-NoStartAtLogin and
    -DesktopShortcut/-NoDesktopShortcut to answer them non-interactively.

.PARAMETER SourcePath
    Install from this folder (must contain MidiMAT.exe) instead of auto-detecting a local
    ..\dist build or falling back to the latest GitHub release.

.EXAMPLE
    .\installer\install.ps1
.EXAMPLE
    .\installer\install.ps1 -Unattended -StartAtLogin -NoDesktopShortcut
#>
[CmdletBinding()]
param(
    [switch]$Unattended,
    [switch]$StartAtLogin,
    [switch]$NoStartAtLogin,
    [switch]$DesktopShortcut,
    [switch]$NoDesktopShortcut,
    [string]$SourcePath
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# --------------------------------------------------------------------------
# Constants
# --------------------------------------------------------------------------
$InstallRoot = Join-Path $env:LOCALAPPDATA 'Programs\MidiMAT'
$StateDir    = Join-Path $env:LOCALAPPDATA 'MidiMAT'
$StateFile   = Join-Path $StateDir 'install-state.json'
$GitHubRepo  = 'jardaKarlik/MidiMAT'

# Keep this URL+hash pair identical to app/Services/LoopMidiInstaller.cs
# (InstallerUrl / InstallerSha256) — both verify the same vendor archive.
$LoopMidiUrl    = 'https://www.tobias-erichsen.de/wp-content/uploads/2020/01/loopMIDISetup_1_0_16_27.zip'
$LoopMidiSha256 = '975399EB76E2C5A1D553ECD8975AB361261CCAB8FD9412B8060B19877CB4E0D5'

$TotalSteps = 5

# --------------------------------------------------------------------------
# Presentation helpers
# --------------------------------------------------------------------------
function Write-Banner {
    $art = @(
        '              _     ___ __  ______  ______',
        '   ____ ___  (_)___/ (_)  |/  /   |/_  __/',
        '  / __ `__ \/ / __  / / /|_/ / /| | / /   ',
        ' / / / / / / / /_/ / / /  / / ___ |/ /    ',
        '/_/ /_/ /_/_/\__,_/_/_/  /_/_/  |_/_/     '
    )
    try { $Host.UI.RawUI.WindowTitle = 'MidiMAT Setup' } catch { }
    Write-Host ''
    foreach ($line in $art) { Write-Host $line -ForegroundColor Cyan }
    Write-Host ''
    Write-Host '  Traktor -> OBS / Streamlabs glow overlay, driven by your MIDI controller.' -ForegroundColor DarkCyan
    Write-Host '  No extra camera or video processing - just MIDI in, glow out.' -ForegroundColor DarkCyan
    Write-Host ''
    Write-Host '  installer v1.0 - per-user install, no admin needed' -ForegroundColor DarkGray
    Write-Host ''
}

function Set-StepTitle {
    param([int]$Step, [string]$Label)
    $title = "MidiMAT Setup [$Step/$TotalSteps] $Label"
    try { $Host.UI.RawUI.WindowTitle = $title } catch { }
    Write-Host ''
    Write-Host "[$Step/$TotalSteps] $Label" -ForegroundColor Yellow
    Write-Host ('-' * ($Label.Length + 10)) -ForegroundColor DarkGray
}

function Write-Info  { param([string]$Msg) Write-Host "  $Msg" -ForegroundColor DarkCyan }
function Write-Ok    { param([string]$Msg) Write-Host "  $Msg" -ForegroundColor Green }
function Write-Warn2 { param([string]$Msg) Write-Host "  $Msg" -ForegroundColor Yellow }

function Ask-YesNo {
    param([string]$Question, [bool]$Default = $true)
    if ($Unattended) { return $Default }
    $suffix = if ($Default) { '[Y/n]' } else { '[y/N]' }
    while ($true) {
        $resp = Read-Host "  $Question $suffix"
        if ([string]::IsNullOrWhiteSpace($resp)) { return $Default }
        if ($resp -match '^(?i:y|yes)$') { return $true }
        if ($resp -match '^(?i:n|no)$') { return $false }
        Write-Host '  Please answer y or n.' -ForegroundColor Red
    }
}

# --------------------------------------------------------------------------
# loopMIDI (same checks as app/Services/DependencyChecker.cs CheckLoopMidi)
# --------------------------------------------------------------------------
function Test-LoopMidiInstalled {
    $keys = @(
        'HKCU:\SOFTWARE\Tobias Erichsen\loopMIDI',
        'HKLM:\SOFTWARE\Tobias Erichsen\loopMIDI',
        'HKLM:\SOFTWARE\Tobias Erichsen',
        'HKLM:\SOFTWARE\WOW6432Node\Tobias Erichsen'
    )
    foreach ($k in $keys) { if (Test-Path $k) { return $true } }

    $uninstallRoots = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($root in $uninstallRoots) {
        $hit = Get-ItemProperty -Path $root -ErrorAction SilentlyContinue |
               Where-Object { $_.DisplayName -eq 'loopMIDI' }
        if ($hit) { return $true }
    }
    return $false
}

function Install-LoopMidi {
    if (Test-LoopMidiInstalled) {
        Write-Ok 'loopMIDI is already installed - skipping.'
        return
    }

    $zipPath = Join-Path $env:TEMP "midimat-loopmidi-$([guid]::NewGuid()).zip"
    Write-Info 'Downloading loopMIDI from the vendor (tobias-erichsen.de)...'
    try {
        Invoke-WebRequest -Uri $LoopMidiUrl -OutFile $zipPath -UseBasicParsing
    } catch {
        Write-Warn2 "Download failed: $($_.Exception.Message)"
        Write-Warn2 'MidiMAT''s own Setup Wizard will retry this on first launch. Manual fallback:'
        Write-Warn2 'https://www.tobias-erichsen.de/software/loopmidi.html'
        return
    }

    $actualHash = (Get-FileHash -Path $zipPath -Algorithm SHA256).Hash
    if ($actualHash -ne $LoopMidiSha256) {
        Remove-Item $zipPath -ErrorAction SilentlyContinue
        Write-Warn2 "SHA-256 mismatch (got $actualHash) - refusing to run an unverified installer."
        Write-Warn2 'MidiMAT''s own Setup Wizard will retry this on first launch.'
        return
    }
    Write-Ok 'SHA-256 verified.'

    $extractDir = Join-Path $env:TEMP "midimat-loopmidi-$([guid]::NewGuid())"
    Expand-Archive -Path $zipPath -DestinationPath $extractDir -Force
    $setupExe = Get-ChildItem -Path $extractDir -Filter *.exe -Recurse | Select-Object -First 1
    Remove-Item $zipPath -ErrorAction SilentlyContinue

    if (-not $setupExe) {
        Write-Warn2 'Downloaded archive contained no .exe - skipping (MidiMAT will retry).'
        Remove-Item $extractDir -Recurse -Force -ErrorAction SilentlyContinue
        return
    }

    Write-Info 'Installing loopMIDI (you will see a UAC prompt)...'
    try {
        Start-Process -FilePath $setupExe.FullName `
            -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART' `
            -Verb RunAs -Wait
    } catch {
        Write-Warn2 'Elevation was declined or the installer failed to launch.'
        Write-Warn2 'MidiMAT''s own Setup Wizard will offer this step again.'
        Remove-Item $extractDir -Recurse -Force -ErrorAction SilentlyContinue
        return
    }
    Remove-Item $extractDir -Recurse -Force -ErrorAction SilentlyContinue

    Start-Sleep -Seconds 2
    if (Test-LoopMidiInstalled) {
        Write-Ok 'loopMIDI installed.'
    } else {
        Write-Warn2 'Could not confirm loopMIDI installed - MidiMAT''s Setup Wizard will retry.'
    }
}

# --------------------------------------------------------------------------
# Resolve what to install
# --------------------------------------------------------------------------
function Resolve-Source {
    if ($SourcePath) {
        $resolved = (Resolve-Path $SourcePath).Path
        if (-not (Test-Path (Join-Path $resolved 'MidiMAT.exe'))) {
            throw "No MidiMAT.exe found under -SourcePath '$resolved'."
        }
        return $resolved
    }

    $repoDist = Join-Path (Split-Path -Parent $PSScriptRoot) 'dist'
    if (Test-Path (Join-Path $repoDist 'MidiMAT.exe')) {
        Write-Info "Using local build: $repoDist"
        return $repoDist
    }

    Write-Info 'No local build found - fetching the latest GitHub release...'
    $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$GitHubRepo/releases/latest" -UseBasicParsing
    $asset = $release.assets | Where-Object { $_.name -like '*.zip' -or $_.name -eq 'MidiMAT.exe' } | Select-Object -First 1
    if (-not $asset) {
        throw "No usable release asset found for $GitHubRepo. Pass -SourcePath to install from a local build."
    }

    $downloadPath = Join-Path $env:TEMP $asset.name
    Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $downloadPath -UseBasicParsing

    $sumsAsset = $release.assets | Where-Object { $_.name -match '(?i)sha256' } | Select-Object -First 1
    if ($sumsAsset) {
        $sums = Invoke-RestMethod -Uri $sumsAsset.browser_download_url -UseBasicParsing
        $expected = ($sums -split "`n" | Where-Object { $_ -match [regex]::Escape($asset.name) } |
                     ForEach-Object { ($_ -split '\s+')[0] } | Select-Object -First 1)
        $actual = (Get-FileHash -Path $downloadPath -Algorithm SHA256).Hash
        if ($expected -and $actual -ne $expected) {
            throw 'Downloaded release asset failed checksum verification - aborting.'
        }
        Write-Ok 'Release asset checksum verified.'
    } else {
        Write-Warn2 'This release has no published checksum file yet - the download could not be verified.'
        if (-not (Ask-YesNo 'Continue anyway?' $false)) { throw 'Aborted: unverified release asset.' }
    }

    if ($asset.name -like '*.zip') {
        $dir = Join-Path $env:TEMP "midimat-release-$([guid]::NewGuid())"
        Expand-Archive -Path $downloadPath -DestinationPath $dir -Force
        return $dir
    }

    $dir = Join-Path $env:TEMP "midimat-release-$([guid]::NewGuid())"
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Copy-Item $downloadPath (Join-Path $dir 'MidiMAT.exe')
    return $dir
}

function Install-App {
    param([string]$Source)

    Get-Process -Name 'MidiMAT', 'midimat-server' -ErrorAction SilentlyContinue |
        Stop-Process -Force -ErrorAction SilentlyContinue

    if (Test-Path $InstallRoot) {
        Write-Info "Removing previous install at $InstallRoot..."
        Start-Sleep -Milliseconds 500
        Remove-Item $InstallRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    New-Item -ItemType Directory -Path $InstallRoot -Force | Out-Null
    Write-Info "Copying MidiMAT to $InstallRoot..."
    Copy-Item -Path (Join-Path $Source '*') -Destination $InstallRoot -Recurse -Force

    $exe = Join-Path $InstallRoot 'MidiMAT.exe'
    if (-not (Test-Path $exe)) { throw "MidiMAT.exe missing after copy - bad source layout at $Source" }
    return $exe
}

function New-AppShortcut {
    param([string]$TargetExe, [string]$LinkPath, [string]$Description)
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($LinkPath)
    $shortcut.TargetPath = $TargetExe
    $shortcut.WorkingDirectory = Split-Path -Parent $TargetExe
    $shortcut.Description = $Description
    $shortcut.Save()
}

# ============================================================================
# Main
# ============================================================================
Write-Banner

Set-StepTitle 1 'loopMIDI'
Install-LoopMidi

Set-StepTitle 2 'Installing MidiMAT'
$source = Resolve-Source
$exe = Install-App -Source $source
Write-Ok "Installed to $InstallRoot"

Set-StepTitle 3 'Preferences'
$wantStartup = if ($StartAtLogin) { $true } elseif ($NoStartAtLogin) { $false } `
    else { Ask-YesNo 'Start MidiMAT automatically when you log in to Windows?' $true }
$wantDesktop = if ($DesktopShortcut) { $true } elseif ($NoDesktopShortcut) { $false } `
    else { Ask-YesNo 'Create a desktop shortcut?' $true }

Set-StepTitle 4 'Shortcuts'
$startupLink = Join-Path ([Environment]::GetFolderPath('Startup')) 'MidiMAT.lnk'
$desktopLink = Join-Path ([Environment]::GetFolderPath('Desktop')) 'MidiMAT.lnk'

if ($wantStartup) {
    New-AppShortcut -TargetExe $exe -LinkPath $startupLink -Description 'Start MidiMAT at login'
    Write-Ok 'Added to Startup - MidiMAT launches after you log in, and exits automatically when you log off (it is a normal per-session app, not a service).'
} elseif (Test-Path $startupLink) {
    Remove-Item $startupLink -Force
    Write-Info 'Removed an existing Startup shortcut (you chose not to autostart).'
}

if ($wantDesktop) {
    New-AppShortcut -TargetExe $exe -LinkPath $desktopLink -Description 'MidiMAT'
    Write-Ok 'Desktop shortcut created.'
} elseif (Test-Path $desktopLink) {
    Remove-Item $desktopLink -Force
}

New-Item -ItemType Directory -Path $StateDir -Force | Out-Null
[ordered]@{
    InstallRoot     = $InstallRoot
    StartAtLogin    = $wantStartup
    DesktopShortcut = $wantDesktop
    StartupLink     = $startupLink
    DesktopLink     = $desktopLink
    InstalledAt     = (Get-Date).ToString('o')
} | ConvertTo-Json | Set-Content -Path $StateFile -Encoding UTF8

Set-StepTitle 5 'Done'
Write-Host ''
Write-Ok 'MidiMAT is installed.'
Write-Host "  Location:       $InstallRoot"
Write-Host "  Start at login: $wantStartup"
Write-Host "  Desktop icon:   $wantDesktop"
Write-Host ''
Write-Info 'Launching MidiMAT - its own Setup Wizard checks Traktor, OBS and the local'
Write-Info 'server, and walks you through anything this script could not safely do.'
Start-Process -FilePath $exe
try { $Host.UI.RawUI.WindowTitle = 'MidiMAT Setup - done' } catch { }
