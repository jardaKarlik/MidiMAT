# MidiMAT — Windows x64 deployment

> Build + release notes for the current (v0.1.0-era) distribution shape: one bundled
> `MidiMAT.exe`. The planned script-based installer in `INSTALL.md` is a separate,
> in-progress effort and doesn't change the build steps below — it changes how the
> already-built artifact reaches the user's machine.

## Target platform

Windows 10 (1809+) / Windows 11, **x64 only**. No arm64, no x86. See
`app/MidiMAT.csproj`: `<Platforms>x64</Platforms>`, `<RuntimeIdentifier>win-x64</RuntimeIdentifier>`.

## Build order

The shell's `.csproj` conditionally bundles the sidecar only if
`build/dist/midimat-server` already exists (see the `Condition="Exists(...)"` item group
in `app/MidiMAT.csproj`), so the sidecar **must be built before** the shell is published.

### 1. UI (React + Tailwind, `ui/`)

```powershell
cd ui
npm install
npm run build      # tsc --noEmit && vite build
```

*(unverified: exact wiring of the Vite build output into the WinUI shell's
`Resources\ui\` placeholder directory — confirm the current repo state before assuming
the built UI replaces the placeholder automatically)*

### 2. Sidecar (Python, PyInstaller onedir)

```powershell
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe -m PyInstaller build\midimat-server.spec --noconfirm --clean
```

Produces `build/dist/midimat-server/` (onedir, ~138 MB per `DESIGN_APP.md`). This is the
artifact the shell's `.csproj` picks up and copies to `sidecar/` next to the published
EXE, and that `SidecarExtractor.cs` later unpacks to `%LOCALAPPDATA%\MidiMAT\sidecar\`
on first run.

A built copy already exists in the repo at `build/dist/midimat-server/` and
`build/midimat-server/` as of 2026-12-26 — **verify it's current** (rebuild) before
using it for a release; don't assume a checked-in `build/` output is fresh.

### 3. Shell (.NET 10 / WinUI 3, `app/`)

```powershell
cd app
dotnet publish -c Release -r win-x64 --self-contained -p:PublishSingleFile=true
```

*(unverified: exact `dotnet publish` flags in current use — confirm against whatever CI
or release script the other in-progress threads are adding; `WindowsAppSDKSelfContained`
is already `true` in the `.csproj`, and `EnableMsixTooling` is `false`, consistent with a
single unpackaged EXE rather than an MSIX)*

Output: `MidiMAT.exe` (~148 MB per `DESIGN_APP.md`'s target), self-contained (bundles the
.NET runtime and Windows App SDK runtime — "no machine-wide runtime required").

## Signing status

**Unsigned for v0.1.** No code-signing certificate is wired into the build as of
2026-12-26 — there is no `signtool` step in any build script found in this repo.

Implications:
- **SmartScreen** will show an "Unrecognized app" warning on first run of a freshly
  downloaded, unsigned EXE (and for the downloaded loopMIDI installer, though that one
  is vendor-signed, not ours). Users will need to click "More info → Run anyway."
  Reputation builds over time/downloads with Microsoft SmartScreen even without a
  certificate, but that's slow and not something to rely on for a first release.
- Windows Defender / other AV may flag the PyInstaller-bundled sidecar EXE as suspicious
  (PyInstaller onedir executables are a known false-positive magnet). `DESIGN_APP.md`
  already lists "sign the EXE" as the mitigation for this risk — tracked as open work in
  `BUILD_TASKS.md`.
- No timestamping/signing means the EXE's authenticity can't be verified by recipients
  beyond "I downloaded it from the GitHub repo/release I expected."

Getting a code-signing certificate (traditional EV/OV, or a cheaper
"signing-as-a-service" option) and adding a `signtool sign` step to the publish pipeline
is unscheduled work, not currently assigned to any thread — see `BUILD_TASKS.md`.

## Clean-VM test checklist

Before calling a build release-ready, test on a **clean Windows 10/11 x64 VM** with no
prior MidiMAT, loopMIDI, Traktor, or OBS install (a fresh snapshot you can revert).
*(unverified: no evidence this checklist has been run against the current build — treat
every box below as "needs doing," not "done")*

- [ ] Download the published `MidiMAT.exe` the way a real user would (browser download,
      not a repo copy) and confirm the SmartScreen warning appears and can be bypassed.
- [ ] Launch with no loopMIDI installed; confirm the setup wizard detects this and offers
      to install it.
- [ ] Launch with no Traktor installed; confirm the dependency checker reports it clearly
      instead of crashing.
- [ ] Launch with no OBS/Streamlabs installed; confirm the overlay/Browser Source
      guidance degrades gracefully.
- [ ] Complete the 6-step setup wizard end to end on the clean VM (loopMIDI install,
      Traktor `.tsi` injection, server start, OBS Browser Source wiring).
- [ ] Confirm the app writes only under `%LOCALAPPDATA%\MidiMAT` and the user's
      `Traktor Settings.tsi` — no other machine state.
- [ ] Confirm closing the window minimizes to tray (sidecar keeps serving) and Quit from
      the tray menu actually stops the sidecar process (no orphaned process left running).
- [ ] Antivirus/SmartScreen check: note which, if any, AV engines on the test VM flag the
      sidecar or shell EXE (informs the signing-priority decision above).
- [ ] If/when `install.ps1` exists: run it on the same clean VM and confirm the per-user
      install, optional start-at-login shortcut, and `uninstall.ps1` all behave as
      documented in `INSTALL.md`.

## Open deployment risks (see BUILD_TASKS.md for ownership)

- No code signing yet — SmartScreen/AV friction on first run.
- `dist\MidiMAT.exe` was called out in `docs/BACKLOG.md` as stale relative to the taskbar
  icon fix as of the 2026-11-25 backlog refresh — confirm the current `dist/` or `build/`
  output is actually rebuilt from `main` before treating it as a release candidate.
