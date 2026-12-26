# MidiMAT — build/release task tracker

> Snapshot of open build/deploy/security work as of 2026-12-26, so parallel threads don't
> duplicate or lose track of each other's work. This is a tracking doc, not a committed
> promise of scope or timeline — update status lines as work lands. See `docs/BACKLOG.md`
> for the broader feature backlog; this file covers only build/packaging/security items.

| Task | Owner / status | Notes |
|---|---|---|
| Installer script (`install.ps1`, start-at-login shortcut, `uninstall.ps1`) | **In progress — separate thread** | Planned flow documented in `docs/INSTALL.md`. Not yet in the repo as of this writing. |
| Security fixes (wildcard CORS + stored-XSS chain on `sidecar/server.py`, WebSocket Origin check) | **In progress — separate thread** | Repo currently shows an uncommitted change to `sidecar/server.py` (`git status`, 2026-12-26), consistent with this being underway. Findings from the 2026-12-26 security audit: `server.py:140` wildcard CORS + unescaped `mapping/controls.csv` fields rendered via `innerHTML` in `overlay/edit.html:164`; `server.py:366-434` WebSocket has no Origin check. |
| LoopMidi SHA-256 pin fix | **Re-check needed, not confirmed broken** | A prior audit note claimed `app/Services/LoopMidiInstaller.cs`'s `InstallerSha256` constant was 65 hex characters (one too many, making the check always fail). Re-measured on 2026-12-26: the constant is actually 64 hex characters and matches (case-insensitively) the `$LoopMidiSha256` value in the newly-added `installer/install.ps1`. The length claim was wrong — **do not assume this is broken**. Not verified: whether that 64-char value is the *correct* SHA-256 for the real `loopMIDISetup_1_0_16_27.zip` vendor archive (would need a live download to confirm; not done here). If a silent install still fails in practice, re-measure before assuming the hash length is the cause. |
| Windows deploy skill | **Drafted, not saved** | A draft `midimat-windows-deploy` skill (Inno Setup + PyInstaller + `signtool` + silent loopMIDI install + startup registration) was written and handed to Jarda in a prior chat thread, but was never saved to disk/the skills system. Needs: retrieve/recreate it and decide whether it still matches the current direction — the repo now has a plain-PowerShell `installer/install.ps1`/`uninstall.ps1` (per their own header comments, deliberately not an MSI/EXE wrapper), which is a different approach than the draft's Inno Setup assumption. Reconcile before relying on either. |
| Code signing | **Unscheduled, unowned** | v0.1 ships unsigned (see `docs/DEPLOYMENT.md` "Signing status"). No certificate or `signtool` step exists yet. SmartScreen + AV false-positive risk on both the shell EXE and the PyInstaller sidecar EXE. |
| CI pipeline | **Unscheduled, unowned** | Carried over from `docs/BACKLOG.md` P1: no GitHub Actions; `.github/` has issue templates only. Needed eventually to run pytest/tsc/vite build/dotnet build on every PR, and could later run the clean-VM-style checks in `docs/DEPLOYMENT.md`. |
| Stale `dist/`/`build/` output | **Unverified** | `docs/BACKLOG.md` (last refreshed 2026-11-25) flagged `dist\MidiMAT.exe` as stale relative to the taskbar-icon fix. A `build/dist/midimat-server/` PyInstaller output exists in the repo dated 2026-12-26 (newer than the backlog note) — re-verify freshness before treating any checked-in `dist/`/`build/` artifact as a release candidate rather than rebuilding. |

## How to use this file

- When a task above moves from "in progress" to "done," update its status cell and link
  the PR/commit, rather than deleting the row — keep the history of what shipped.
- Add a row here for new build/packaging/signing/CI work; leave feature work in
  `docs/BACKLOG.md`.
