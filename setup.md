# MidiMAT v0.1.0 — Setup

MidiMAT watches a Traktor MIDI controller and draws a real-time glow overlay
for OBS/Streamlabs Browser Source. This guide covers getting it installed and
running; see [README.md](README.md) for what it does and how to use it.

## Prerequisites

- Windows 10 1809+ or Windows 11, x64.
- No separate .NET or Python runtime needed — the shell is self-contained and
  the sidecar is bundled as a PyInstaller build.
- [loopMIDI](https://www.tobias-erichsen.de/) — a virtual MIDI port. The
  installer installs it automatically if it's missing; you don't need to get
  it yourself.
- Traktor (Pro 2/3) and OBS or Streamlabs are needed to actually *use*
  MidiMAT, but not to install it. You can run the installer first and set
  those up afterward.

## Install

Download and unzip the release, then from inside the extracted folder:

```powershell
.\install.ps1 -DryRun
```

Run this first. `-DryRun` previews all four install phases — exactly what it
would download, install, copy, or write — without changing anything on your
machine. Read through the output; if it looks right, run the real install:

```powershell
.\install.ps1
```

It installs per-user to `%LOCALAPPDATA%\Programs\MidiMAT` — no admin rights
needed for MidiMAT itself (only loopMIDI's own vendor installer elevates,
if loopMIDI isn't already present). It asks two questions (start at login,
desktop shortcut) and then hands off to MidiMAT's own in-app Setup Wizard for
the Traktor/OBS/server checks it can't safely do from outside the app.

For unattended/scripted installs:

```powershell
.\install.ps1 -Unattended -StartAtLogin -NoDesktopShortcut
```

### What each phase does

1. **Prerequisites** — read-only checks: Windows version/arch, WebView2,
   loopMIDI (present? which version?), MidiMAT (already installed? which
   version?), Traktor, OBS. Nothing is changed in this phase.
2. **Install** — installs loopMIDI if it's missing, offers to update it if a
   newer pinned version is available, and skips it if it's already current.
   Installs MidiMAT fresh, or upgrades it in place — your own settings in
   `%LOCALAPPDATA%\MidiMAT\config.json` are never touched, only the
   `Programs\MidiMAT` binaries are replaced.
3. **Config** — asks how MidiMAT should start (at login, or desktop icon
   only) and records the choice in `install-state.json`.
4. **Start** — creates or removes the corresponding shortcut and launches
   the app.

## Uninstall

```powershell
.\uninstall.ps1
```

Removes the app, the Startup shortcut, and the Desktop shortcut. It does
**not** remove loopMIDI (it's a shared system driver — other apps may depend
on it) and does **not** revert the Traktor `Settings.tsi` out-port edit it
made during setup.

## Troubleshooting

**"Windows protected your PC" / SmartScreen warning.** MidiMAT.exe and the
bundled sidecar executable are not code-signed yet in this release. When
SmartScreen flags the app, click **More info**, then **Run anyway**. This is
expected for an unsigned binary and does not mean the download is corrupt —
verify against `SHA256SUMS.txt` if you want to be sure.

**Antivirus flags the sidecar exe.** The sidecar
(`sidecar\midimat-server.exe`) is a PyInstaller-bundled Python executable.
PyInstaller bundles are commonly flagged as a false positive by some AV
engines because of how they self-extract at runtime — this is a known
PyInstaller quirk, not a sign of malware. If your AV quarantines or blocks
it, add an exclusion for `%LOCALAPPDATA%\Programs\MidiMAT\sidecar\` or for
the extracted `%LOCALAPPDATA%\MidiMAT\sidecar\` folder (MidiMAT copies the
sidecar there on first run).

**loopMIDI install fails.** The installer downloads and runs loopMIDI's own
vendor installer, which needs admin elevation — if you decline the UAC
prompt, or your environment blocks the download, this step fails and the
installer reports it. You can install loopMIDI yourself from
https://www.tobias-erichsen.de/ and re-run `.\install.ps1` — it detects an
existing loopMIDI install and skips reinstalling it.

**Where logs and install state live.** The installer doesn't write a
separate log file — everything is printed to the console as it runs. Its
persisted state (your start-mode choice, installed version) lives at
`%LOCALAPPDATA%\MidiMAT\install-state.json`.

**`-SourcePath` errors ("does not exist").** Only relevant if you're
installing from a local build folder instead of the release zip; point it at
a folder containing `MidiMAT.exe`, or omit it to install from the files
already in the extracted release.
