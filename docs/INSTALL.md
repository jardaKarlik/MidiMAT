# MidiMAT — install route (planned)

> **Status: in progress, built by a separate parallel thread.** As of 2026-12-26, the shipped/published artifact is still a single-file `MidiMAT.exe` (see `DESIGN_APP.md` §"Target"), but `installer/install.ps1` and `installer/uninstall.ps1` now exist in the working tree (not yet committed as of this writing — check `git log`/`git status` for current state). This document was drafted from the planned design and a quick read of those scripts; it has not been run end-to-end. Everything below marked **unverified** has not been confirmed by actually running the install. Read `installer/install.ps1` itself for the authoritative current behavior — it is deliberately plain PowerShell, not an MSI/EXE wrapper (per its own header comment).

## Why a PowerShell installer

The current distribution is "download the EXE, run it" — fine for early testers, but it
has no uninstall path, no start-at-login option, and no way to pin/verify the loopMIDI
dependency download outside the app itself. The planned route moves distribution to a
one-line install command run from the product site (`irm <url> | iex`-style), matching
common Windows CLI-tool installers.

## Planned flow

1. **Per-user install.** No admin elevation required for MidiMAT itself. Installs to a
   per-user path (expected `%LOCALAPPDATA%\MidiMAT`, matching where the app already
   extracts the bundled sidecar today — see `app/Services/SidecarExtractor.cs` and
   `ConfigStore.AppDataDirectory`). *(unverified: exact target layout for the installer
   build, as opposed to the existing first-run extraction path)*
2. **Download + place the app.** The script fetches the published release asset
   (signed or unsigned — see `DEPLOYMENT.md` for signing status) and places it in the
   per-user install directory. *(unverified: release asset naming/URL scheme — no
   GitHub release has been published yet per `docs/BACKLOG.md` P0 "Ship v0.1.0")*
3. **Optional start-at-login shortcut.** User is prompted (or passes a flag) to add a
   Startup shortcut (`shell:startup` or a Run-key entry) that launches MidiMAT at login.
   The shortcut is expected to **stop tracking/launching at logoff** — i.e. a per-user
   Startup-folder shortcut (which Windows naturally ties to the logged-in session) rather
   than a machine-wide service or scheduled task that could run outside a user session.
   *(unverified: no shortcut-creation code exists yet; confirm the chosen mechanism
   actually respects "stops at logoff" before shipping)*
4. **Silent loopMIDI install with hash verification.** `installer/install.ps1` downloads the same pinned vendor archive (tobias-erichsen.de, loopMIDI 1.0.16.27) and SHA-256 value as `app/Services/LoopMidiInstaller.cs`'s `InstallerSha256` — its own comments say to keep the two pins in sync. Checked on 2026-12-26: both constants are a matching 64-character hex value (an earlier note in project memory claimed the C# constant was malformed at 65 characters; that was wrong — see `BUILD_TASKS.md`). Not independently verified here: whether that 64-char value is the *actual* correct SHA-256 of the real vendor archive (would require a live download).
   - **Discrepancy to resolve:** `SECURITY.md` currently states loopMIDI setup happens
     "with your explicit click and a UAC prompt — nothing is installed silently," while
     the installer script's stated goal (and the existing `SilentInstallArguments`) is a
     *silent* install. Reconcile the docs and the UX before shipping the script — decide
     whether the per-user installer keeps a confirmation prompt even though the
     underlying install call is silent.
5. **`uninstall.ps1`.** Removes the per-user install directory, the start-at-login
   shortcut if present, and (likely) leaves loopMIDI itself installed (it's a shared
   system dependency, not something MidiMAT should remove on behalf of other apps).
   *(unverified: no uninstall script exists yet in the repo; this is a design intent, not
   a confirmed behavior)*

## What's confirmed vs. not

| Piece | Status |
|---|---|
| Per-user `%LOCALAPPDATA%` app directory | Exists today (first-run sidecar extraction) |
| loopMIDI pinned download + SHA-256 verify | Exists in code; the pinned hash is a well-formed, verified 64-char SHA-256 (see above) |
| `install.ps1` entry point | **Exists** (`installer/install.ps1`), untested end-to-end here |
| Start-at-login shortcut creation | **Exists** in `installer/install.ps1` (per its synopsis: optional login autostart) — not verified to "stop at logoff" as intended |
| `uninstall.ps1` | **Exists** (`installer/uninstall.ps1`), untested end-to-end here |
| Product-site hosting of the install command | **Not started** — no release has been published yet |

## Owner

The installer script itself is being built in a separate, parallel thread (see
`BUILD_TASKS.md`). This document exists so the deployment doc and build-task list have a
stable place to point at; update it as that thread lands.
