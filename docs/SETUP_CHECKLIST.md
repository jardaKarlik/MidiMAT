# MidiMAT — setup checklist

End-to-end path from a clean Windows machine to a working glow overlay in OBS or
Streamlabs. Check items off in order. Anything not confirmed by reading the code is
marked **(to verify)** — treat those as "test before relying on."

## 0. Prerequisites

- [ ] Windows 10 (1809+) or Windows 11, **x64 only** (no arm64/x86) — `app/MidiMAT.csproj`
      targets `win-x64`.
- [ ] Microsoft Edge **WebView2 Evergreen Runtime** installed. Most Windows 10/11 machines
      already have it; the app checks for it (`DependencyChecker.CheckWebView2`) but does
      **not** install it itself **(to verify: no installer code found for WebView2 —
      if missing, install manually from Microsoft before first launch)**.
- [ ] **loopMIDI** — not required ahead of time; the installer and the app's own Setup
      Wizard can install it for you (see steps below). Get it yourself first only if you
      want to skip that: <https://www.tobias-erichsen.de/software/loopmidi.html>.
- [ ] **Traktor Pro 3 or 4** installed, launched at least once (so `Traktor Settings.tsi`
      exists), with the MIDI mapping for your controller already learned in Controller
      Manager (see §3 below if you still need to do this).
- [ ] **OBS Studio** or **Streamlabs Desktop** installed — either works, both ship a
      Browser Source.
- [ ] **Python 3.11+** — only needed if you're running from source as a developer
      (`scripts/run.ps1`, `scripts/setup_wizard.py`). Not needed to run the packaged
      `MidiMAT.exe`; its Python runtime is bundled.

## 1. Install MidiMAT

Pick ONE: the per-user script installer (recommended once published) or running from a
local build/source.

### 1a. Script installer

- [ ] Download `installer/install.ps1` (or get it from the product site once hosted —
      **(to verify: no public hosting/one-line `irm | iex` command exists yet per
      `installer/README.md`; for now run it from a checkout)**).
- [ ] Run it: `.\installer\install.ps1` (interactive) or
      `.\installer\install.ps1 -Unattended -StartAtLogin -NoDesktopShortcut` (scripted).
- [ ] Step 1/5 — **loopMIDI**: script checks the registry; if missing, downloads the
      pinned vendor archive, verifies its SHA-256 against a hard-coded hash, and runs the
      silent installer (you'll see one UAC prompt for this step only).
- [ ] Step 2/5 — **Installing MidiMAT**: copies the app to
      `%LOCALAPPDATA%\Programs\MidiMAT` (per-user, no admin needed for this step). Source
      is auto-detected: a local `dist\MidiMAT.exe` next to the repo, else the latest
      GitHub release (checksum-verified if the release publishes one).
- [ ] Step 3/5 — **Preferences**: answer (or pass as flags) two yes/no prompts —
      start MidiMAT automatically at login, and create a desktop shortcut.
- [ ] Step 4/5 — **Shortcuts**: creates/removes the Startup-folder and Desktop shortcuts
      per your answers. The Startup shortcut is a normal per-session app launch — it
      starts at login and exits automatically at logoff, not a background service.
- [ ] Step 5/5 — **Done**: script launches `MidiMAT.exe` for you, which opens its own
      in-app Setup Wizard (§2 below).

### 1b. Local build / run from source (developer)

- [ ] `git clone https://github.com/jardaKarlik/MidiMAT.git && cd MidiMAT`
- [ ] `.\scripts\run.ps1` — creates the venv, installs Python deps, starts the sidecar.
- [ ] Open `http://127.0.0.1:8080/overlay/index.html?demo=1` to confirm the sidecar
      serves the overlay before wiring up the full app (see §5 "demo URL" below).

## 2. In-app Setup Wizard (first launch)

Launching `MidiMAT.exe` for the first time opens a 6-step wizard
(`app/Services/SetupService.cs`, `ui/src/components/setup/wizard-steps.ts`). Each step
can be re-run individually from **Setup Summary** later if something drifts.

- [ ] **Step 1 — loopMIDI.** Checks the registry (`SOFTWARE\Tobias Erichsen\...`) for an
      existing install. If missing, downloads + verifies + installs it (same pinned
      SHA-256 as the script installer). Then confirms a virtual port named **`MidiMAT`**
      is live — creates it if not.
- [ ] **Step 2 — Traktor.** Finds the newest `Traktor Settings.tsi` under
      `Documents\Native Instruments\Traktor*\`. **Fails if Traktor is currently
      running** — close Traktor first, since Traktor rewrites the file on exit and would
      clobber the edit. Makes a timestamped backup, then surgically points the Generic
      MIDI out-port at the `MidiMAT` loopMIDI port, leaving every other mapping untouched.
- [ ] **Step 3 — Runtime.** No action — the Python runtime is embedded in the bundled
      sidecar (~60 MB). Always reports done.
- [ ] **Step 4 — Server.** Starts the bundled sidecar process and waits up to 8 seconds
      for it to report Running.
- [ ] **Step 5 — OBS.** Detects OBS Studio (registry `HKLM\SOFTWARE\OBS Studio`, or common
      install paths) or Streamlabs Desktop. Fails if neither is found — install one and
      re-run this step.
- [ ] **Step 6 — Save.** Writes the loopMIDI port name, the resolved `.tsi` path, and the
      detected OBS/Streamlabs path to the app's config file, and marks setup completed.

## 3. Traktor MIDI mapping (per control)

The Setup Wizard wires the **out-port**, but Traktor's Controller Manager mapping for
each physical control (which CC each knob/button sends) is a separate, one-time step per
control, done either by hand in Traktor or with the guided CLI wizard:

- [ ] Virtual MIDI port name to use in Traktor's Generic MIDI device: **`MidiMAT`**
      (standardized; matches what the app creates/expects).
- [ ] Guided mapping (developer machines / anyone comfortable with a terminal):
      `.\.venv\Scripts\python.exe scripts\setup_wizard.py` (defaults to the `z1` mixer
      profile). Other profiles: `--profile z1cd|fx|decks|browser|all`. It walks you
      through each control in Controller Manager, listens on the MidiMAT port, and
      verifies the right message arrives before saving the row.
- [ ] After mapping, regenerate the generated lookup files:
      `.\.venv\Scripts\python.exe scripts\build_maps.py`.
- [ ] **(to verify)** Whether the packaged app exposes an equivalent in-UI guided mapping
      flow, or whether this CLI step is still required for non-developer users — the
      Editor/Map New Device screens are flagged as mockups in `docs/BACKLOG.md`.

## 4. OBS / Streamlabs Browser Source

- [ ] Add a **Window Capture** (or Display Capture) of Traktor, cropped to the Traktor
      window.
- [ ] Add a **Browser Source** on top:
  - [ ] URL: `http://127.0.0.1:8080/overlay/index.html`
  - [ ] Width / Height: match your canvas (default layout targets **1920×1080**)
  - [ ] ✅ *Refresh browser when scene becomes active*
  - [ ] ⬜ *Shutdown source when not visible* — leave this **off**
- [ ] Make the editor's screenshot/calibration region identical to the capture crop
      rectangle so glow boxes line up.
- [ ] Streamlabs Desktop: same two sources, same settings — *Add Source → Browser
      Source*, same "Shutdown source when not visible" toggle left off.

## 5. Optional: AI-assisted auto-placement (OpenRouter)

Only needed if you want the one-time vision-assisted auto-placement bootstrapper instead
of manually dragging every box in the Editor. Not required for normal use.

- [ ] Set environment variable `OPENROUTER_API_KEY` (no in-app settings field exists for
      this — it's read directly from the process environment by `sidecar/suggest.py`).
- [ ] Optional: `MIDIMAT_VLM_MODEL` to override the default vision model
      (`qwen/qwen2.5-vl-72b-instruct`).
- [ ] **(to verify)** Exact trigger/UI entry point for invoking this stage from the
      Editor screen — confirm against the current Editor UI, which is flagged as a
      mockup in `docs/BACKLOG.md`.

## 6. Login-start behavior

- [ ] Confirm whether you want MidiMAT to launch automatically when you log in. This is
      set during install (§1a Step 3) by creating/skipping a Startup-folder shortcut —
      it is **not** a Windows service or scheduled task, so it always stops at logoff and
      only runs for the logged-in session.
- [ ] To change your mind later: re-run `.\installer\install.ps1` (it recreates or
      removes the shortcut per your new answer), or manually add/remove
      `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\MidiMAT.lnk`.

## 7. Verify it works

- [ ] **Demo mode (no hardware needed):** with the sidecar running, open
      `http://127.0.0.1:8080/overlay/index.html?demo=1` in a browser — the overlay should
      animate on its own without any MIDI input. Confirms the sidecar + overlay path end
      to end.
- [ ] **Live MIDI test:** with Traktor open, the out-port pointed at `MidiMAT`, and the
      sidecar running, move one mapped physical control (e.g. a Z1 EQ knob) and confirm
      the glow appears over the matching widget in the Editor/overlay within ~50 ms.
- [ ] **In OBS/Streamlabs:** with the Browser Source added per §4, repeat the same MIDI
      move and confirm the glow composites live over your Traktor capture in the preview.
- [ ] **Login-start check (if enabled):** log off and back on, confirm MidiMAT launches
      automatically; log off again and confirm it does **not** keep running in the
      background after logoff.
- [ ] **(to verify)** Full clean-VM pass — see `docs/DEPLOYMENT.md`'s "Clean-VM test
      checklist" for the complete pre-release verification list (SmartScreen warning,
      missing-dependency handling, tray/quit behavior, AV flags). That checklist has not
      been run against the current build as of this writing.

---

Sources read for this checklist: `docs/INSTALL.md`, `docs/DEPLOYMENT.md`, `README.md`,
`installer/README.md`, `installer/install.ps1`, `app/Services/SetupService.cs`,
`app/Services/DependencyChecker.cs`, `ui/src/components/setup/wizard-steps.ts`,
`scripts/setup_wizard.py`, `sidecar/suggest.py`.
