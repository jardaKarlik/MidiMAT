#Requires -Version 5.1
<#
.SYNOPSIS
    MidiMAT installer — per-user install/upgrade, four phases, dry-run capable.

.DESCRIPTION
    Plain PowerShell, no MSI/EXE wrapper (deliberate — see installer/README.md).
    Runs as four phases, shown in the banner and the console title:
      1. Prerequisites — read-only environment checks (never mutates anything)
      2. Install       — install what's missing, update what's outdated
      3. Config        — decide + record the start preference
      4. Start         — create/remove the shortcut and launch the app

    Every phase has a -DryRun path: with -DryRun (alias -Simulate), the script still
    runs every check and prints exactly what it WOULD download, verify, copy, write,
    or shortcut — nothing is downloaded, installed, copied, or written.

.PARAMETER DryRun
    Simulate the whole run. No network calls, no file copies, no registry/shortcut/
    state-file writes. Every action that would mutate the system is printed instead
    with a "[DRY RUN] would ..." line.

.PARAMETER Unattended
    Skip interactive prompts. The loopMIDI/MidiMAT update prompts default to "yes";
    the start-mode choice defaults to "start at login" unless overridden below.

.PARAMETER StartAtLogin / NoStartAtLogin / DesktopShortcut / NoDesktopShortcut
    Explicit overrides for Phase 3's start-mode choice (kept working from the
    previous version of this script, for any automation already using them).

.PARAMETER SourcePath
    Install from this folder (must contain MidiMAT.exe) instead of auto-detecting a
    local ..\dist build or falling back to the latest GitHub release.

.EXAMPLE
    .\installer\install.ps1 -DryRun
.EXAMPLE
    .\installer\install.ps1 --dryrun
.EXAMPLE
    .\installer\install.ps1 -Unattended -StartAtLogin
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [Alias('Simulate')]
    [switch]$DryRun,
    [switch]$Unattended,
    [switch]$StartAtLogin,
    [switch]$NoStartAtLogin,
    [switch]$DesktopShortcut,
    [switch]$NoDesktopShortcut,
    [string]$SourcePath,
    # Catches anything PowerShell couldn't bind to a param above - most importantly
    # GNU-style "--dryrun"/"--simulate", which PowerShell does NOT recognize as the
    # switches above (only "-DryRun" is), and which would otherwise silently bind
    # positionally to -SourcePath (see Write-Usage below for the bug this fixes).
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArgs
)

$ErrorActionPreference = 'Stop'

function Write-Usage {
    Write-Host ''
    Write-Host 'Usage: install.ps1 [-DryRun | --dryrun | --simulate] [-Unattended]' -ForegroundColor Yellow
    Write-Host '                    [-StartAtLogin | -NoStartAtLogin]' -ForegroundColor Yellow
    Write-Host '                    [-DesktopShortcut | -NoDesktopShortcut]' -ForegroundColor Yellow
    Write-Host '                    [-SourcePath <existing folder containing MidiMAT.exe>]' -ForegroundColor Yellow
    Write-Host ''
    Write-Host '  Only -DryRun has GNU-style aliases (--dryrun, --simulate); every other' -ForegroundColor DarkGray
    Write-Host '  flag must be passed in its native PowerShell form, e.g. -Unattended.' -ForegroundColor DarkGray
}

# --- Reject or translate anything PowerShell could not bind, BEFORE any phase runs. ---
if ($ExtraArgs) {
    foreach ($extra in $ExtraArgs) {
        switch -Regex ($extra) {
            '^--dry-?run$'   { $DryRun = $true }
            '^--simulate$'   { $DryRun = $true }
            default {
                Write-Host "Unknown argument: '$extra'" -ForegroundColor Red
                Write-Usage
                exit 1
            }
        }
    }
}

# --- -SourcePath must point at something that exists, checked before any phase runs. ---
if ($SourcePath -and -not (Test-Path $SourcePath)) {
    Write-Host "Error: -SourcePath '$SourcePath' does not exist." -ForegroundColor Red
    Write-Usage
    exit 1
}

# --------------------------------------------------------------------------
# Constants
# --------------------------------------------------------------------------
$InstallRoot = Join-Path $env:LOCALAPPDATA 'Programs\MidiMAT'
$StateDir    = Join-Path $env:LOCALAPPDATA 'MidiMAT'
$StateFile   = Join-Path $StateDir 'install-state.json'
$SetupDir    = Join-Path $StateDir 'setup'
$GitHubRepo  = 'jardaKarlik/MidiMAT'

# Keep this URL+hash+version trio identical to app/Services/LoopMidiInstaller.cs
# (InstallerUrl / InstallerSha256) — both verify and pin the same vendor archive.
$LoopMidiUrl            = 'https://www.tobias-erichsen.de/wp-content/uploads/2020/01/loopMIDISetup_1_0_16_27.zip'
$LoopMidiSha256         = '975399EB76E2C5A1D553ECD8975AB361261CCAB8FD9412B8060B19877CB4E0D5'
$PinnedLoopMidiVersion  = '1.0.16.27'

# The WebView2 Evergreen bootstrapper is a tiny (~1.8 MB) Microsoft-signed stub
# that downloads and silently installs the latest WebView2 runtime. MidiMAT is a
# WebView2 host app — without this runtime it opens a blank window.
$WebView2BootstrapperUrl = 'https://go.microsoft.com/fwlink/p/?LinkId=2124703'

$script:Exe = $null
$script:WebView2Found = $false

# --------------------------------------------------------------------------
# Presentation helpers
# --------------------------------------------------------------------------
# NFO frame geometry — left border ends at col 12, content cols 13-78, right border starts col 79.
$script:FrameBorderL = '::::::::::::' # 12 chars
$script:FrameBorderR = '::::::::::::' # 12 chars
$script:FrameInner   = 66            # content area width (cols 13–78)
$script:FrameDivider = ':::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::'

function Write-Framed {
    param(
        [string]$Text = '',
        [ConsoleColor]$Color = [ConsoleColor]::Gray,
        [ConsoleColor]$BorderColor = [ConsoleColor]::DarkCyan
    )
    $w = $script:FrameInner
    if ($Text.Length -le $w) {
        $padded = $Text.PadRight($w)
        Write-Host $script:FrameBorderL -ForegroundColor $BorderColor -NoNewline
        Write-Host $padded -ForegroundColor $Color -NoNewline
        Write-Host $script:FrameBorderR -ForegroundColor $BorderColor
    } else {
        # Wrap long text across multiple framed lines.
        for ($i = 0; $i -lt $Text.Length; $i += $w) {
            $chunk = $Text.Substring($i, [Math]::Min($w, $Text.Length - $i))
            # Continuation lines get a small indent for readability.
            if ($i -gt 0) { $chunk = '    ' + $chunk.TrimStart() }
            $padded = $chunk.PadRight($w).Substring(0, $w)
            Write-Host $script:FrameBorderL -ForegroundColor $BorderColor -NoNewline
            Write-Host $padded -ForegroundColor $Color -NoNewline
            Write-Host $script:FrameBorderR -ForegroundColor $BorderColor
        }
    }
}

function Write-FrameDivider {
    param([ConsoleColor]$Color = [ConsoleColor]::DarkCyan)
    Write-Host $script:FrameDivider -ForegroundColor $Color
}

function Write-FrameBlank {
    Write-Framed '' -Color DarkCyan
}

function Close-Frame {
    Write-FrameDivider
    Write-Host ''
}

function Write-Banner {
    # NFO-style ASCII banner — 90 columns wide, scene aesthetic.
    try {
        if ($Host.UI.RawUI.BufferSize.Width -lt 92) {
            $sz = $Host.UI.RawUI.BufferSize; $sz.Width = 120; $Host.UI.RawUI.BufferSize = $sz
        }
        if ($Host.UI.RawUI.WindowSize.Width -lt 92) {
            $ws = $Host.UI.RawUI.WindowSize; $ws.Width = [Math]::Min(120, $Host.UI.RawUI.BufferSize.Width); $Host.UI.RawUI.WindowSize = $ws
        }
    } catch {}

    $version = 'v0.1.8'
    $date    = (Get-Date -Format 'dd.MM.yyyy')

    $top = @(
        "'##:::'##:'##:::::::'####:'##:::'##:'##::: ##:'####:::::::'#######::'########:::'######:::"
        " ##::'##:: ##:::::::. ##:: ##::'##:: ###:: ##:. ##:::::::'##.... ##: ##.... ##:'##... ##::"
        " ##:'##::: ##:::::::: ##:: ##:'##::: ####: ##:: ##::::::: ##:::: ##: ##:::: ##: ##:::..:::"
        " #####:::: ##:::::::: ##:: #####:::: ## ## ##:: ##::::::: ##:::: ##: ########:: ##::'####:"
        " ##. ##::: ##:::::::: ##:: ##. ##::: ##. ####:: ##::::::: ##:::: ##: ##.. ##::: ##::: ##::"
        " ##:. ##:: ##:::::::: ##:: ##:. ##:: ##:. ###:: ##::'###: ##:::: ##: ##::. ##:: ##::: ##::"
        " ##::. ##: ########:'####: ##::. ##: ##::. ##:'####: ###:. #######:: ##:::. ##:. ######:::"
        "..::::..::........::....::..::::..::..::::..::....::...:::.......:::..:::::..:::......::::"
    )

    Write-Host ''
    foreach ($line in $top) { Write-Host $line -ForegroundColor Cyan }
    Write-FrameDivider
    Write-Framed '       midiMAT - Traktor X1 MK3 / Z1 MK2 overlay for OBS         ' -Color DarkCyan
    Write-Framed "                         $version                                   " -Color DarkCyan
    Write-FrameDivider
    Write-FrameDivider
    Write-Framed '                       Release Date                               ' -Color DarkGray
    Write-Framed "                        $date                                " -Color DarkGray
    Write-FrameDivider
    if ($DryRun) {
        Write-FrameBlank
        Write-Framed '  DRY RUN - nothing will be downloaded, installed or written.   ' -Color Magenta
    }
}

function Write-PhaseHeader {
    param([int]$Phase, [string]$Name)
    $suffix = if ($DryRun) { ' (DRY RUN)' } else { '' }
    $title = "MidiMAT Setup [$Phase/4] $Name$suffix"
    try { $Host.UI.RawUI.WindowTitle = $title } catch { }
    Write-FrameBlank
    Write-Framed "  ----  PHASE $Phase/4 - $Name$suffix  " -Color Cyan -BorderColor DarkCyan
    Write-FrameBlank
}

function Write-Info  { param([string]$Msg) Write-Framed "  $Msg" -Color DarkCyan }
function Write-Ok    { param([string]$Msg) Write-Framed "  $Msg" -Color Green }
function Write-Warn2 { param([string]$Msg) Write-Framed "  $Msg" -Color Yellow }
function Write-Plan  { param([string]$Msg) Write-Framed "  [DRY RUN] would $Msg" -Color Magenta }

function Ask-YesNo {
    param([string]$Question, [bool]$Default = $true)
    if ($Unattended) { return $Default }
    $suffix = if ($Default) { '[Y/n]' } else { '[y/N]' }
    while ($true) {
        $resp = Read-Host "  $Question $suffix"
        if ([string]::IsNullOrWhiteSpace($resp)) { return $Default }
        if ($resp -match '^(?i:y|yes)$') { return $true }
        if ($resp -match '^(?i:n|no)$') { return $false }
        Write-Framed '  Please answer y or n.' -Color Red
    }
}

function Ask-Choice {
    param([string]$Question, [string[]]$Options, [int]$Default = 0)
    if ($Unattended) { return $Default }
    Write-Framed "  $Question" -Color Yellow
    for ($i = 0; $i -lt $Options.Count; $i++) {
        Write-Framed ("    {0}) {1}" -f ($i + 1), $Options[$i])
    }
    while ($true) {
        $resp = Read-Host "  Choice [1-$($Options.Count)] (default $($Default + 1))"
        if ([string]::IsNullOrWhiteSpace($resp)) { return $Default }
        if ($resp -match '^\d+$' -and [int]$resp -ge 1 -and [int]$resp -le $Options.Count) {
            return [int]$resp - 1
        }
        Write-Framed '  Please enter a number from the list.' -Color Red
    }
}

function Compare-VersionSafe {
    param($A, $B)
    try { return ([version]$A).CompareTo([version]$B) } catch { return $null }
}

# --------------------------------------------------------------------------
# Phase 1 — Prerequisites (read-only; same checks the exact same way whether
# -DryRun is set or not, since nothing here mutates anything)
# --------------------------------------------------------------------------
function Get-WindowsInfo {
    $os = Get-CimInstance Win32_OperatingSystem
    [pscustomobject]@{ Caption = $os.Caption; Build = $os.Version; Arch = $env:PROCESSOR_ARCHITECTURE }
}

function Test-WebView2Runtime {
    # 1. The Evergreen Runtime registers under its well-known product GUID.
    $guid = '{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
    foreach ($hive in 'HKLM:', 'HKCU:') {
        $path = "$hive\SOFTWARE\Microsoft\EdgeUpdate\Clients\$guid"
        if (Test-Path $path) {
            $pv = (Get-ItemProperty -Path $path -ErrorAction SilentlyContinue).pv
            return [pscustomobject]@{ Found = $true; Version = $pv; Source = 'Evergreen' }
        }
    }
    # 2. Edge itself can serve as the WebView2 runtime even when the standalone
    #    Evergreen runtime is not registered. Check for msedge.exe (or the
    #    dedicated msedgewebview2.exe) under the Edge install paths.
    foreach ($root in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if (-not $root) { continue }
        $edgeDir = Join-Path $root 'Microsoft\Edge\Application'
        if (-not (Test-Path $edgeDir)) { continue }
        foreach ($name in 'msedgewebview2.exe', 'msedge.exe') {
            $hit = Get-ChildItem -Path $edgeDir -Filter $name -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($hit) {
                $ver = $hit.VersionInfo.FileVersion
                return [pscustomobject]@{ Found = $true; Version = $ver; Source = 'Edge' }
            }
        }
    }
    # 3. Standalone WebView2 runtime at its own install path.
    $wv2Dir = Join-Path $env:ProgramFiles 'Microsoft\EdgeWebView'
    if (Test-Path $wv2Dir) {
        $hit = Get-ChildItem -Path $wv2Dir -Filter 'msedgewebview2.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($hit) {
            return [pscustomobject]@{ Found = $true; Version = $hit.VersionInfo.FileVersion; Source = 'EdgeWebView' }
        }
    }
    [pscustomobject]@{ Found = $false; Version = $null; Source = $null }
}

# Mirrors app/Services/DependencyChecker.cs CheckLoopMidi, but also returns the
# installed DisplayVersion (or $null if loopMIDI isn't installed at all, "" if
# installed but the version can't be read).
function Get-LoopMidiInstalledVersion {
    $keys = @(
        'HKCU:\SOFTWARE\Tobias Erichsen\loopMIDI',
        'HKLM:\SOFTWARE\Tobias Erichsen\loopMIDI',
        'HKLM:\SOFTWARE\Tobias Erichsen',
        'HKLM:\SOFTWARE\WOW6432Node\Tobias Erichsen'
    )
    $present = $false
    foreach ($k in $keys) { if (Test-Path $k) { $present = $true; break } }

    $uninstallRoots = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $version = $null
    foreach ($root in $uninstallRoots) {
        $hit = Get-ItemProperty -Path $root -ErrorAction SilentlyContinue |
               Where-Object { $_.PSObject.Properties.Name -contains 'DisplayName' -and $_.DisplayName -eq 'loopMIDI' } |
               Select-Object -First 1
        if ($hit) { $present = $true; $version = $hit.DisplayVersion; break }
    }

    if (-not $present) { return $null }
    if ($version) { return $version }
    return ''
}

function Test-MidiMatInstalled {
    $exe = Join-Path $InstallRoot 'MidiMAT.exe'
    if (-not (Test-Path $exe)) { return [pscustomobject]@{ Found = $false; Version = $null; Path = $exe } }
    $ver = (Get-Item $exe).VersionInfo.FileVersion
    [pscustomobject]@{ Found = $true; Version = $ver; Path = $exe }
}

# Mirrors app/Services/TraktorConfig.cs FindSettingsFile (newest Traktor*\Traktor
# Settings.tsi across the known Documents roots, OneDrive included).
function Test-TraktorSettings {
    $roots = @(
        (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Native Instruments'),
        (Join-Path $env:USERPROFILE 'Documents\Native Instruments'),
        (Join-Path $env:USERPROFILE 'OneDrive\Documents\Native Instruments')
    ) | Select-Object -Unique

    $best = $null
    $bestTime = [datetime]::MinValue
    foreach ($root in $roots) {
        if (-not (Test-Path $root)) { continue }
        Get-ChildItem -Path $root -Directory -Filter 'Traktor*' -ErrorAction SilentlyContinue | ForEach-Object {
            $tsi = Join-Path $_.FullName 'Traktor Settings.tsi'
            if (Test-Path $tsi) {
                $t = (Get-Item $tsi).LastWriteTimeUtc
                if ($t -gt $bestTime) { $bestTime = $t; $best = $tsi }
            }
        }
    }
    if ($best) { [pscustomobject]@{ Found = $true; Path = $best } } else { [pscustomobject]@{ Found = $false; Path = $null } }
}

function Test-ObsStudio {
    if (Test-Path 'HKLM:\SOFTWARE\OBS Studio') {
        $v = (Get-ItemProperty 'HKLM:\SOFTWARE\OBS Studio' -ErrorAction SilentlyContinue).Version
        return [pscustomobject]@{ Found = $true; Detail = if ($v) { "registry, v$v" } else { 'registry key present' } }
    }
    foreach ($root in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if (-not $root) { continue }
        foreach ($rel in 'obs-studio\bin\64bit\obs64.exe', 'obs-studio\bin\32bit\obs32.exe') {
            $p = Join-Path $root $rel
            if (Test-Path $p) { return [pscustomobject]@{ Found = $true; Detail = $p } }
        }
    }
    [pscustomobject]@{ Found = $false; Detail = $null }
}

function Invoke-Phase1-Prerequisites {
    Write-PhaseHeader 1 'Prerequisites'

    $win = Get-WindowsInfo
    Write-Framed "  Windows:   $($win.Caption) (build $($win.Build), $($win.Arch))"

    $wv2 = Test-WebView2Runtime
    $script:WebView2Found = $wv2.Found
    $wv2Line = if ($wv2.Found) {
        $detail = if ($wv2.Version) { "v$($wv2.Version)" } else { 'present' }
        if ($wv2.Source -and $wv2.Source -ne 'Evergreen') { "$detail (via $($wv2.Source))" } else { $detail }
    } else { 'NOT FOUND' }
    Write-Framed "  WebView2:  $wv2Line"

    $script:LoopMidiInstalledVersion = Get-LoopMidiInstalledVersion
    $loopMidiLine = if ($null -eq $script:LoopMidiInstalledVersion) { 'not installed' }
                    elseif ($script:LoopMidiInstalledVersion) { "installed, v$($script:LoopMidiInstalledVersion)" }
                    else { 'installed (version unknown)' }
    Write-Framed "  loopMIDI:  $loopMidiLine"

    $script:MidiMatInstalled = Test-MidiMatInstalled
    $midimatLine = if ($script:MidiMatInstalled.Found) { "installed, v$($script:MidiMatInstalled.Version) at $InstallRoot" } else { 'not installed' }
    Write-Framed "  MidiMAT:   $midimatLine"

    $traktor = Test-TraktorSettings
    Write-Framed "  Traktor:   $(if ($traktor.Found) { "settings found" } else { 'not found' })"

    $obs = Test-ObsStudio
    Write-Framed "  OBS:       $(if ($obs.Found) { $obs.Detail } else { 'not found' })"
}

# --------------------------------------------------------------------------
# Phase 2 — Install (install what's missing, update what's outdated)
# --------------------------------------------------------------------------

# --- WebView2 Evergreen Runtime -------------------------------------------
function Install-WebView2 {
    $bootstrapper = Join-Path $env:TEMP "midimat-wv2-$([guid]::NewGuid()).exe"
    Write-Info 'Downloading the WebView2 Evergreen bootstrapper from Microsoft...'
    try {
        Invoke-WebRequest -Uri $WebView2BootstrapperUrl -OutFile $bootstrapper -UseBasicParsing
    } catch {
        Write-Warn2 "Download failed: $($_.Exception.Message)"
        Write-Warn2 'MidiMAT needs the WebView2 runtime. Install it manually:'
        Write-Warn2 'https://developer.microsoft.com/en-us/microsoft-edge/webview2/'
        return
    }

    Write-Info 'Installing WebView2 runtime (this may take a moment)...'
    try {
        # The bootstrapper supports per-user (/install) or per-machine (/silent /install).
        # Per-user needs no UAC; per-machine does. Try per-user first. The /silent flag
        # hides the progress UI; /install means "install, don't just download".
        $proc = Start-Process -FilePath $bootstrapper -ArgumentList '/silent', '/install' `
            -PassThru -Wait
        if ($proc.ExitCode -ne 0) {
            Write-Warn2 "WebView2 bootstrapper exited with code $($proc.ExitCode)."
            Write-Warn2 'MidiMAT needs the WebView2 runtime. Install it manually:'
            Write-Warn2 'https://developer.microsoft.com/en-us/microsoft-edge/webview2/'
            return
        }
    } catch {
        Write-Warn2 "WebView2 install failed: $($_.Exception.Message)"
        Write-Warn2 'MidiMAT needs the WebView2 runtime. Install it manually:'
        Write-Warn2 'https://developer.microsoft.com/en-us/microsoft-edge/webview2/'
        return
    } finally {
        Remove-Item $bootstrapper -ErrorAction SilentlyContinue
    }

    # Re-check
    $wv2 = Test-WebView2Runtime
    if ($wv2.Found) {
        Write-Ok "WebView2 runtime installed (v$($wv2.Version))."
        $script:WebView2Found = $true
    } else {
        Write-Warn2 'Could not confirm WebView2 installed. MidiMAT may show a blank window.'
        Write-Warn2 'Install it manually: https://developer.microsoft.com/en-us/microsoft-edge/webview2/'
    }
}

# --- loopMIDI -------------------------------------------------------------
function Install-LoopMidi {
    param([switch]$Force)

    if (-not $Force -and $null -ne $script:LoopMidiInstalledVersion) {
        Write-Ok 'loopMIDI is already installed - skipping.'
        return
    }

    $zipPath = Join-Path $env:TEMP "midimat-loopmidi-$([guid]::NewGuid()).zip"
    Write-Info 'Downloading loopMIDI from the vendor (tobias-erichsen.de)...'
    try {
        Invoke-WebRequest -Uri $LoopMidiUrl -OutFile $zipPath -UseBasicParsing
    } catch {
        Write-Warn2 "Download failed: $($_.Exception.Message)"
        Write-Warn2 "MidiMAT's own Setup Wizard will retry this on first launch. Manual fallback:"
        Write-Warn2 'https://www.tobias-erichsen.de/software/loopmidi.html'
        return
    }

    $actualHash = (Get-FileHash -Path $zipPath -Algorithm SHA256).Hash
    if ($actualHash -ne $LoopMidiSha256) {
        Remove-Item $zipPath -ErrorAction SilentlyContinue
        Write-Warn2 "SHA-256 mismatch (got $actualHash) - refusing to run an unverified installer."
        Write-Warn2 "MidiMAT's own Setup Wizard will retry this on first launch."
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
        Write-Warn2 "MidiMAT's own Setup Wizard will offer this step again."
        Remove-Item $extractDir -Recurse -Force -ErrorAction SilentlyContinue
        return
    }
    Remove-Item $extractDir -Recurse -Force -ErrorAction SilentlyContinue

    Start-Sleep -Seconds 2
    $script:LoopMidiInstalledVersion = Get-LoopMidiInstalledVersion
    if ($null -ne $script:LoopMidiInstalledVersion) {
        Write-Ok "loopMIDI installed (v$($script:LoopMidiInstalledVersion))."
    } else {
        Write-Warn2 "Could not confirm loopMIDI installed - MidiMAT's Setup Wizard will retry."
    }
}

# Local-only source lookup, no network — used by both the dry-run preview and
# the real resolver below, so they can never disagree about what a local build is.
function Find-LocalDist {
    if ($SourcePath) {
        $resolved = (Resolve-Path $SourcePath -ErrorAction SilentlyContinue).Path
        if ($resolved -and (Test-Path (Join-Path $resolved 'MidiMAT.exe'))) { return $resolved }
        return $null
    }
    $repoDist = Join-Path (Split-Path -Parent $PSScriptRoot) 'dist'
    if (Test-Path (Join-Path $repoDist 'MidiMAT.exe')) { return $repoDist }
    return $null
}

function Resolve-Source {
    $local = Find-LocalDist
    if ($local) {
        Write-Info "Using local build: $local"
        return $local
    }
    if ($SourcePath) { throw "No MidiMAT.exe found under -SourcePath '$SourcePath'." }

    Write-Info "No local build found - fetching the latest GitHub release for $GitHubRepo..."
    $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$GitHubRepo/releases/latest" -UseBasicParsing
    $asset = $release.assets | Where-Object { $_.name -like '*.zip' -or $_.name -eq 'MidiMAT.exe' } | Select-Object -First 1
    if (-not $asset) { throw "No usable release asset found for $GitHubRepo. Pass -SourcePath to install from a local build." }

    $downloadPath = Join-Path $env:TEMP $asset.name
    Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $downloadPath -UseBasicParsing

    $sumsAsset = $release.assets | Where-Object { $_.name -match '(?i)sha256' } | Select-Object -First 1
    if ($sumsAsset) {
        $sums = Invoke-RestMethod -Uri $sumsAsset.browser_download_url -UseBasicParsing
        $expected = ($sums -split "`n" | Where-Object { $_ -match [regex]::Escape($asset.name) } |
                     ForEach-Object { ($_ -split '\s+')[0] } | Select-Object -First 1)
        $actual = (Get-FileHash -Path $downloadPath -Algorithm SHA256).Hash
        if ($expected -and $actual -ne $expected) { throw 'Downloaded release asset failed checksum verification - aborting.' }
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

# Puts the launcher in $InstallRoot, and keeps a copy of setup in $SetupDir so the
# Desktop run.cmd can re-run it even after $InstallRoot has been deleted. Neither
# file is part of $Source (a dotnet publish folder or GitHub release layout).
function Save-SetupFiles {
    $runCmd = Join-Path $PSScriptRoot 'run.cmd'
    if (-not (Test-Path $runCmd)) {
        Write-Warn2 'run.cmd not found next to install.ps1 - the Desktop icon (if chosen) will not be created.'
        return
    }
    Copy-Item -Path $runCmd -Destination (Join-Path $InstallRoot 'run.cmd') -Force

    # When setup is re-run from $SetupDir, the files are already where they belong.
    if ($PSScriptRoot -eq $SetupDir) { return }
    New-Item -ItemType Directory -Path $SetupDir -Force | Out-Null
    Copy-Item -Path $PSCommandPath -Destination (Join-Path $SetupDir 'install.ps1') -Force
    Copy-Item -Path $runCmd -Destination (Join-Path $SetupDir 'run.cmd') -Force
}

function Invoke-Phase2-Install {
    Write-PhaseHeader 2 'Install'

    # --- WebView2: install if missing (the app is a WebView2 host — blank window without it) ---
    if (-not $script:WebView2Found) {
        if ($DryRun) {
            Write-Plan "download the WebView2 Evergreen bootstrapper from $WebView2BootstrapperUrl"
            Write-Plan 'run it silently (/silent /install) - no UAC needed for per-user install'
        } else {
            Install-WebView2
        }
    } else {
        Write-Ok 'WebView2 runtime is present - skipping.'
    }

    # --- loopMIDI: install if missing, offer an update if outdated, skip if current ---
    if ($null -eq $script:LoopMidiInstalledVersion) {
        if ($DryRun) {
            Write-Plan "download loopMIDI from $LoopMidiUrl"
            Write-Plan "verify its SHA-256 against $LoopMidiSha256"
            Write-Plan 'run the extracted installer silently (/VERYSILENT /SUPPRESSMSGBOXES /NORESTART) - this needs a UAC prompt'
        } else {
            Install-LoopMidi
        }
    } else {
        $cmp = Compare-VersionSafe $script:LoopMidiInstalledVersion $PinnedLoopMidiVersion
        if ($null -eq $cmp) {
            Write-Info 'loopMIDI is installed (version unreadable) - leaving it as-is.'
        } elseif ($cmp -ge 0) {
            Write-Ok "loopMIDI v$($script:LoopMidiInstalledVersion) is current (pinned v$PinnedLoopMidiVersion) - skipping."
        } else {
            if ($DryRun) {
                Write-Plan "offer to update loopMIDI v$($script:LoopMidiInstalledVersion) -> v$PinnedLoopMidiVersion (same download+verify+silent-install as a fresh install)"
            } else {
                $doUpdate = Ask-YesNo "loopMIDI v$($script:LoopMidiInstalledVersion) is older than the pinned v$PinnedLoopMidiVersion. Update it?" $true
                if ($doUpdate) { Install-LoopMidi -Force } else { Write-Info 'Keeping the existing loopMIDI version.' }
            }
        }
    }

    # --- MidiMAT: fresh install, in-place upgrade, or skip if current ---
    $local = Find-LocalDist
    if ($DryRun) {
        if ($local) {
            $srcVer = (Get-Item (Join-Path $local 'MidiMAT.exe')).VersionInfo.FileVersion
            if (-not $script:MidiMatInstalled.Found) {
                Write-Plan "copy $local (v$srcVer) -> $InstallRoot (fresh install)"
            } else {
                $cmp = Compare-VersionSafe $script:MidiMatInstalled.Version $srcVer
                if ($null -ne $cmp -and $cmp -ge 0) {
                    Write-Plan "skip - MidiMAT v$($script:MidiMatInstalled.Version) at $InstallRoot is already current"
                } else {
                    Write-Plan "upgrade MidiMAT v$($script:MidiMatInstalled.Version) -> v$srcVer in place at $InstallRoot"
                    Write-Plan "keep your settings untouched (they live in $StateDir\config.json, not under $InstallRoot)"
                }
            }
        } elseif ($SourcePath) {
            throw "No MidiMAT.exe found under -SourcePath '$SourcePath'."
        } else {
            Write-Plan "fetch the latest GitHub release for $GitHubRepo, verify its checksum if one is published, and install it the same way"
        }
        Write-Plan "save run.cmd to $InstallRoot, and a copy of setup to $SetupDir"
        return
    }

    $source = Resolve-Source
    $sourceExe = Join-Path $source 'MidiMAT.exe'
    $sourceVersion = (Get-Item $sourceExe).VersionInfo.FileVersion

    if (-not $script:MidiMatInstalled.Found) {
        $script:Exe = Install-App -Source $source
        Write-Ok "Installed MidiMAT v$sourceVersion to $InstallRoot"
    } else {
        $cmp = Compare-VersionSafe $script:MidiMatInstalled.Version $sourceVersion
        if ($null -ne $cmp -and $cmp -ge 0) {
            Write-Ok "MidiMAT v$($script:MidiMatInstalled.Version) is already current - skipping."
            $script:Exe = $script:MidiMatInstalled.Path
        } else {
            $script:Exe = Install-App -Source $source
            Write-Ok "Upgraded MidiMAT v$($script:MidiMatInstalled.Version) -> v$sourceVersion. Your settings were kept (they live in $StateDir\config.json, not under $InstallRoot)."
        }
    }

    # Also when the app was already current, so older installs get the launcher too.
    Save-SetupFiles
}

# --------------------------------------------------------------------------
# Phase 3 — Config (decide + record the start preference)
# --------------------------------------------------------------------------
function New-AppShortcut {
    param([string]$TargetExe, [string]$LinkPath, [string]$Description)
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($LinkPath)
    $shortcut.TargetPath = $TargetExe
    $shortcut.WorkingDirectory = Split-Path -Parent $TargetExe
    $shortcut.Description = $Description
    $shortcut.Save()
}

function Invoke-Phase3-Config {
    Write-PhaseHeader 3 'Config'

    if ($StartAtLogin -or $NoStartAtLogin -or $DesktopShortcut -or $NoDesktopShortcut) {
        # Explicit flags from the previous version of this script — kept working.
        $wantStartup = [bool]$StartAtLogin -and -not $NoStartAtLogin
        $wantDesktop = [bool]$DesktopShortcut -and -not $NoDesktopShortcut
    } else {
        $choice = Ask-Choice -Question 'How should MidiMAT start?' -Options @(
            'Automatically at login (Startup shortcut - stops when you log off)',
            'Desktop icon only (you start it yourself when you want it)'
        ) -Default 0
        $wantStartup = ($choice -eq 0)
        $wantDesktop = ($choice -eq 1)
    }

    $state = [ordered]@{
        InstallRoot     = $InstallRoot
        StartAtLogin    = $wantStartup
        DesktopShortcut = $wantDesktop
        StartupLink     = (Join-Path ([Environment]::GetFolderPath('Startup')) 'MidiMAT.lnk')
        DesktopLink     = (Join-Path ([Environment]::GetFolderPath('Desktop')) 'run.cmd')
        InstalledAt     = (Get-Date).ToString('o')
    }

    if ($DryRun) {
        Write-Plan "write $StateFile with:"
        ($state | ConvertTo-Json) -split "`r?`n" | ForEach-Object { Write-Framed "      $_" -Color DarkGray }
    } else {
        New-Item -ItemType Directory -Path $StateDir -Force | Out-Null
        $state | ConvertTo-Json | Set-Content -Path $StateFile -Encoding UTF8
        Write-Ok "Wrote $StateFile"
    }

    return $state
}

# --------------------------------------------------------------------------
# Phase 4 — Start (act on Phase 3's choice: shortcut + launch)
# --------------------------------------------------------------------------
function Invoke-Phase4-Start {
    param($State)
    Write-PhaseHeader 4 'Start'

    if ($State.StartAtLogin) {
        if ($DryRun) {
            Write-Plan "create a Startup shortcut at $($State.StartupLink) -> MidiMAT.exe"
        } else {
            New-AppShortcut -TargetExe $script:Exe -LinkPath $State.StartupLink -Description 'Start MidiMAT at login'
            Write-Ok 'Added to Startup - launches at login, exits automatically when you log off.'
        }
    } elseif (Test-Path $State.StartupLink) {
        if ($DryRun) { Write-Plan "remove the existing Startup shortcut at $($State.StartupLink)" }
        else { Remove-Item $State.StartupLink -Force; Write-Info 'Removed an existing Startup shortcut.' }
    }

    if ($State.DesktopShortcut) {
        if ($DryRun) {
            Write-Plan "copy run.cmd to $($State.DesktopLink) (starts MidiMAT, or re-runs setup if it's ever missing)"
        } else {
            $runCmd = Join-Path $InstallRoot 'run.cmd'
            if (Test-Path $runCmd) {
                Copy-Item -Path $runCmd -Destination $State.DesktopLink -Force
                Write-Ok 'Desktop icon (run.cmd) created.'
            } else {
                Write-Warn2 "run.cmd missing from $InstallRoot - skipping the Desktop icon."
            }
        }
    } elseif (Test-Path $State.DesktopLink) {
        if ($DryRun) { Write-Plan "remove the existing Desktop icon at $($State.DesktopLink)" }
        else { Remove-Item $State.DesktopLink -Force }
    }

    # Ensure loopMIDI is running before MidiMAT starts (the sidecar needs it for MIDI ports).
    $loopProc = Get-Process -Name 'loopMIDI','loopMIDI64' -ErrorAction SilentlyContinue
    if (-not $loopProc) {
        $loopExe = $null
        foreach ($root in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
            if (-not $root) { continue }
            $candidate = Join-Path $root 'Tobias Erichsen\loopMIDI\loopMIDI.exe'
            if (Test-Path $candidate) { $loopExe = $candidate; break }
            $candidate = Join-Path $root 'Tobias Erichsen\loopMIDI\loopMIDI64.exe'
            if (Test-Path $candidate) { $loopExe = $candidate; break }
        }
        if ($loopExe) {
            if ($DryRun) {
                Write-Plan "start loopMIDI (minimized to tray) from $loopExe"
            } else {
                Start-Process -FilePath $loopExe -WindowStyle Minimized
                Write-Ok 'Started loopMIDI (minimized to tray, virtual MIDI ports are now available).'
            }
        } else {
            Write-Warn2 'loopMIDI executable not found - start it manually from the Start menu.'
        }
    } else {
        Write-Ok 'loopMIDI is already running.'
    }

    if ($DryRun) {
        Write-Plan "launch MidiMAT.exe from $InstallRoot (its Setup Wizard checks Traktor/OBS/server)"
    } else {
        Write-Info "Launching MidiMAT - its own Setup Wizard checks Traktor, OBS and the local server."
        Start-Process -FilePath $script:Exe
    }
}

# ============================================================================
# Main
# ============================================================================
Write-Banner

# --- Early gate: if MidiMAT is already installed, let the user choose. -------
# Runs before the heavyweight Phase 1 checks so a "just launch it" is instant.
# Skipped when -DryRun (dry run always simulates the full flow) or -Unattended
# (scripted installs never pause on this).
$earlyExe = Join-Path $InstallRoot 'MidiMAT.exe'
if (-not $DryRun -and -not $Unattended -and (Test-Path $earlyExe)) {
    $earlyVer = (Get-Item $earlyExe).VersionInfo.FileVersion
    Write-FrameBlank
    Write-Framed "  MidiMAT v$earlyVer is already installed at:" -Color Yellow
    Write-Framed "  $InstallRoot" -Color Yellow
    Write-FrameBlank
    $earlyChoice = Ask-Choice -Question 'What would you like to do?' -Options @(
        'Run MidiMAT (just launch the app)',
        'Reinstall / upgrade (run the full setup again)'
    ) -Default 0
    if ($earlyChoice -eq 0) {
        Write-Info 'Launching MidiMAT...'
        Start-Process -FilePath $earlyExe
        try { $Host.UI.RawUI.WindowTitle = 'MidiMAT' } catch { }
        exit 0
    }
    Write-FrameBlank
    Write-Info 'Continuing with a full reinstall...'
}

Invoke-Phase1-Prerequisites
Invoke-Phase2-Install
$finalState = Invoke-Phase3-Config
Invoke-Phase4-Start -State $finalState

Write-FrameBlank
if ($DryRun) {
    Write-Ok 'Dry run complete - nothing on this machine was changed.'
    try { $Host.UI.RawUI.WindowTitle = 'MidiMAT Setup - dry run complete' } catch { }
} else {
    Write-Ok 'MidiMAT setup complete.'
    Write-Framed "  Location:       $InstallRoot"
    Write-Framed "  Start at login: $($finalState.StartAtLogin)"
    Write-Framed "  Desktop icon:   $($finalState.DesktopShortcut)"
    try { $Host.UI.RawUI.WindowTitle = 'MidiMAT Setup - done' } catch { }
}
Close-Frame
