# MidiMAT installer scripts

MidiMAT is a Traktor Pro 4 → OBS/Streamlabs glow overlay driven by MIDI controllers.
This release targets the **Traktor Kontrol X1 MK3** (× 2) and **Z1 MK2** setup.

`install.ps1` / `uninstall.ps1` are plain PowerShell — no MSI, no Inno/WiX GUI wizard,
no compiler, no code-signing cert required to build. (Decided 2026-12-26: script over
Inno Setup.)

## Running it today, from a checkout

```powershell
cd MidiMAT
.\installer\install.ps1
```

It installs per-user to `%LOCALAPPDATA%\Programs\MidiMAT` (no admin needed for MidiMAT
itself — only loopMIDI's own vendor installer elevates), asks two questions (start at
login, desktop shortcut), and hands off to MidiMAT's own in-app Setup Wizard for the
Traktor/OBS/server checks it can't safely duplicate from outside the app.

Preview only — runs all four phases' checks and prints exactly what it would
download/install/copy/write, but changes nothing:

```powershell
.\installer\install.ps1 -DryRun
```

Unattended (CI / scripted):

```powershell
.\installer\install.ps1 -Unattended -StartAtLogin -NoDesktopShortcut
```

The script runs as four phases (also shown in the console title as it goes):
1. **Prerequisites** — read-only checks: Windows version/arch, WebView2, loopMIDI
   (present? which version?), MidiMAT (installed already? which version?), Traktor,
   OBS.
2. **Install** — installs loopMIDI if missing, offers to update it if the pinned
   version is newer, skips if current; installs MidiMAT fresh or upgrades it in
   place (your settings in `%LOCALAPPDATA%\MidiMAT\config.json` are never touched
   by this — only the `Programs\MidiMAT` binaries are replaced).
3. **Config** — asks how MidiMAT should start (login vs. desktop icon only) and
   records the choice in `install-state.json`.
4. **Start** — creates/removes the corresponding shortcut and launches the app. The
   login option creates a Startup `.lnk` straight to `MidiMAT.exe`. The desktop
   option instead copies `run.cmd` (see below) to the Desktop, not a `.lnk`.

### `run.cmd`

`run.cmd` ships beside `install.ps1` and gets copied into `%LOCALAPPDATA%\Programs\MidiMAT`
by every setup run. It's the launcher: double-clicking it starts MidiMAT if it's
installed, or re-runs `install.ps1` (setup) if it isn't — so the Desktop icon self-heals
if `MidiMAT.exe` goes missing, instead of launching a dangling shortcut. Setup keeps a
copy of itself in `%LOCALAPPDATA%\MidiMAT\setup` for this, outside the app folder. A
re-run from there has no local build beside it, so it downloads the latest GitHub release.

To remove it:

```powershell
.\installer\uninstall.ps1
```

`uninstall.ps1` removes the app, the Startup shortcut, and the Desktop `run.cmd` icon. It
does **not** uninstall loopMIDI (shared system driver, other apps may depend on it) and
does **not** revert the Traktor `Settings.tsi` out-port edit.

## Once this is hosted for a one-line install

**Do not** put a bare `irm <url> | iex` in the docs — that executes arbitrary code with
zero verification. Publish a SHA-256 of `install.ps1` next to wherever it's downloaded
from (a GitHub release asset, or a `install.ps1.sha256` file beside it on the site), and
give users a one-liner that checks it *before* running:

```powershell
$url      = "https://github.com/jardaKarlik/MidiMAT/releases/latest/download/install.ps1"
$shaUrl   = "https://github.com/jardaKarlik/MidiMAT/releases/latest/download/install.ps1.sha256"
$tmp      = New-TemporaryFile
Invoke-WebRequest $url -OutFile $tmp
$expected = (Invoke-RestMethod $shaUrl).Trim()
$actual   = (Get-FileHash $tmp -Algorithm SHA256).Hash
if ($actual -ne $expected) { throw "install.ps1 failed verification - aborting." }
& $tmp.FullName
```

Recompute and republish the checksum every time `install.ps1` changes:

```powershell
(Get-FileHash .\installer\install.ps1 -Algorithm SHA256).Hash |
    Out-File .\installer\install.ps1.sha256 -Encoding ascii -NoNewline
```

## Be upfront with users about this limit

Skipping an installer EXE avoids the SmartScreen "unknown publisher" warning that an
*app* gets — but Windows can still flag an unsigned script downloaded from the internet
(Mark-of-the-Web + Defender/AMSI scanning scripts), and a fresh machine's PowerShell
execution policy may refuse to run *any* local script until the user explicitly allows
it. Moving from an installer EXE to a script does not make the signing/trust question go
away; it just moves where it shows up. Revisit a code-signing certificate before a wider
release if these prompts turn out to be a support burden.

## Known gap today

No GitHub release has published checksums yet, and `dist\MidiMAT.exe` is pre-release
(the backlog flags it as stale). `install.ps1`'s `Resolve-Source` falls back to the
latest GitHub release automatically and *warns loudly and asks for confirmation* if that
release has no checksum file to verify the download against.
