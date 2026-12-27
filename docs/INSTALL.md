# MidiMAT — install route

**Status: built, tested end-to-end on a dev machine, not yet committed/pushed as a
release.** The shipped/published artifact is still a single-file `MidiMAT.exe` (see
`DESIGN_APP.md` "Target"); `installer/install.ps1` and `installer/uninstall.ps1` are a
separate, additional per-user installer path. Read `installer/install.ps1` itself for
the authoritative current behavior — it is deliberately plain PowerShell, not an
MSI/EXE wrapper (decided 2026-12-26, see `installer/README.md`).

## Why a PowerShell installer

The original distribution was "download the EXE, run it" — fine for early testers, but
it had no uninstall path, no start-at-login option, and no way to pin/verify the
loopMIDI dependency download outside the app itself. Distribution is moving to a
one-line install command run from the product site (`irm <url> | iex`-style, but
checksum-verified first — see `installer/README.md`'s "Known gap" section for why a bare
`iex` is explicitly avoided).

## How it actually works (verified by running it)

`install.ps1` runs as four phases, shown in the banner and the console title as it goes:

1. **Prerequisites** (read-only, never mutates anything) — Windows version/arch,
   WebView2 presence, whether loopMIDI is installed and its version, whether MidiMAT is
   already installed and its version, whether Traktor settings and OBS are found.
2. **Install** — installs loopMIDI if missing (download + SHA-256 verify + silent
   `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART` run, same pinned archive as
   `app/Services/LoopMidiInstaller.cs`'s `InstallerSha256`); offers to update it if the
   pinned version (`1.0.16.27`) is newer than what's installed, skips if current.
   Installs MidiMAT fresh to `%LOCALAPPDATA%\Programs\MidiMAT`, or upgrades it in place
   if a newer local build/release is available — your settings in
   `%LOCALAPPDATA%\MidiMAT\config.json` are never touched by this step.
3. **Config** — asks "How should MidiMAT start?" (login vs. desktop-icon-only, unless
   `-StartAtLogin`/`-DesktopShortcut` flags are passed, or `-Unattended`), and records
   the choice in `%LOCALAPPDATA%\MidiMAT\install-state.json`.
4. **Start** — creates (or removes) the Startup/Desktop shortcut per that choice, then
   launches MidiMAT so its own in-app Setup Wizard handles Traktor/OBS/server checks.

`-DryRun` (alias `-Simulate`) runs every phase's checks and prints exactly what it
would download/install/copy/write, with no actual network calls, file copies, or writes.

**Confirmed by running both scripts on a real dev machine, 2026-12-26/27:**
- Fresh install → correct files, Startup shortcut created, state file correct, app
  launched.
- Interactive Phase 3 prompt → choosing "desktop icon only" created the Desktop
  shortcut (not Startup) and recorded that choice.
- Re-running install on an already-current install → correctly detected "already
  current" and skipped the copy (the upgrade path only fires when the source version is
  newer).
- `uninstall.ps1` → removed the install directory and whichever shortcut existed,
  cleanly, both times.
- The pinned loopMIDI SHA-256 was checked against a live download of the vendor archive
  and matches exactly (64 hex chars, correct). An earlier note that this constant was a
  malformed 65-char value was wrong.

**Start-at-login does stop at logoff**, as required: it's a per-user Startup-folder
shortcut, not a service or scheduled task, so Windows tears down the process along with
the rest of the user's session at logoff — no extra code needed for that.

## Known discrepancy with SECURITY.md

`SECURITY.md` says loopMIDI setup happens "with your explicit click and a UAC prompt —
nothing is installed silently." The installer's loopMIDI step does pass
`/VERYSILENT /SUPPRESSMSGBOXES` to the *vendor's own* installer, but the user still sees
and must approve the Windows UAC elevation prompt before anything runs — there is no
install that happens with zero user-visible step. Read `SECURITY.md`'s wording as "no
extra installer dialogs beyond the UAC consent," not "fully invisible"; worth tightening
that doc's phrasing if it causes confusion, but there is no behavior change needed.

## What's confirmed vs. not

| Piece | Status |
|---|---|
| Per-user `%LOCALAPPDATA%` app directory | Confirmed — both for the installer's binaries (`Programs\MidiMAT`) and the app's own settings (`MidiMAT\config.json`) |
| loopMIDI pinned download + SHA-256 verify | Confirmed against a live vendor download |
| `install.ps1` four-phase flow + `-DryRun` | Confirmed, ran end-to-end incl. the interactive prompt |
| Start-at-login shortcut, stops at logoff | Confirmed (Startup-folder shortcut; no service involved) |
| In-place upgrade keeping user settings | Confirmed (settings live outside the install directory) |
| `uninstall.ps1` | Confirmed, both shortcut types |
| Product-site hosting of the install command | **Not started** — no release has been published yet; `Resolve-Source` falls back to the latest GitHub release automatically but warns loudly if it has no published checksum |

## Owner

Built and tested in the installer-planning thread; update this doc if the phase
structure or flags change again.
