# ADR 0001: Wiring the React management UI to the Python sidecar

**Status:** Proposed
**Date:** 2026-12-27

## Context

MidiMAT's management UI (`ui/`, React 19 + Tailwind 4, hosted in a WinUI 3 `WebView2`)
needs two kinds of data: things only the native shell knows (dependency probes, the
sidecar process lifecycle, `midimat.config.json`, the server log stream) and things
only the Python sidecar knows (live MIDI/NHL events, the control mapping CSV, the
suggest/re-fit vision helpers).

This review compares three things:
1. The repo's current, already-partially-wired UI (`ui/src/screens/*.tsx`,
   `ui/src/lib/ipc.ts`, `ui/src/lib/midi-feed.ts`, `ui/src/lib/constants.ts`) and the
   sidecar's existing REST/WS surface (`sidecar/server.py`).
2. The Lovable workspace project `midiMAT` (id `126549c7-974b-4b9c-8132-c569cc171663`),
   a parallel exploration of the same screens on a different scaffold (TanStack Router +
   its own `server.ts`/`start.ts`, Vitest), using the same component names
   (`src/components/midimat/*`) but entirely mocked local state — no IPC, no sidecar
   calls, no `WebView2` awareness.
3. `docs/DESIGN_APP.md` (status: IMPLEMENTED), which already documents the shipped
   shell/UI/build pipeline this ADR builds on.

**Finding — most of this is already built.** The repo is further along than a
greenfield "wire the mockups" task implies:

- `ui/src/lib/ipc.ts` implements a typed `window.chrome.webview` bridge
  (`HostMessage`/`ClientMessage`, `DepsStatus`, `MidiMatConfig`, `ServerLogPayload`,
  `SetupProgressPayload`) that mirrors `app/Services/IpcBridge.cs` by hand, with an
  explicit comment warning both sides must change together.
- `ui/src/lib/status-context.tsx` + `App.tsx` own the live log buffer and last
  `config:loaded` snapshot at the app level (so screens that mount late don't miss
  early log lines), and `Status.tsx` / `SetupSummary.tsx` consume it — no hardcoded
  data remains there.
- `ui/src/lib/midi-feed.ts` opens `ws://127.0.0.1:8787` directly from the browser
  (bypassing the shell) for the high-frequency live MIDI feed, and calls the sidecar's
  REST API directly (`fetchControls`, `saveMapping`) for the mapping CSV. The sidecar
  already validates channel/CC collisions server-side (`do_POST` in `server.py`) and
  rebuilds `cc_map.json`/`layout.json` + re-broadcasts `{"type":"hello"}` on save.
- The sidecar's CORS policy is already an explicit allowlist (`ALLOWED_ORIGINS`), not a
  wildcard — the CORS item in the standing security backlog is already fixed in the
  current tree (verify against the in-flight security-fix branch before release).

**Remaining gaps:**

- `Status.tsx` hardcodes `uptime="\u2014"` and `eventCount={0}` with a comment that
  these are "pending a real source (the sidecar's `/api/health`)" — no such endpoint
  exists yet in `server.py`.
- `Editor.tsx` probes `/api/controls` for reachability, then iframes the legacy
  `overlay/edit.html` rather than hosting a native React box-placement editor.
  `edit.html` already calls `/api/suggest`, `/api/refit`, `/api/mapping` directly from
  vanilla JS with its own `innerHTML` rendering — the XSS issue already flagged in
  project backlog as a pre-release blocker.
- The Lovable project's design tokens (`DESIGN_TOKENS.md`) are already ported verbatim
  into `ui/src/styles/globals.css` (that file's own header says so); a side-by-side
  check in this review found no color/radius/spacing/typography mismatches. The two
  codebases have **not** drifted on tokens.

## Decision

Keep the existing two-transport split and close the two concrete gaps (sidecar health
endpoint, Editor port) rather than replatforming anything. Treat the Lovable project as
a design reference only, never a runtime dependency.

### 1. Transport: WebView2 IPC vs. direct HTTP/WebSocket to the sidecar

Already resolved in the shipped code, and the split is intentional, not accidental:

| Owned by **WebView2 IPC** (shell is source of truth) | Owned by **direct HTTP/WS to 127.0.0.1** (sidecar is source of truth) |
|---|---|
| Dependency probes (loopMIDI/Traktor/OBS/Python) | Live MIDI/NHL event stream (high frequency) |
| `midimat.config.json` read/write | Control mapping CSV read/write |
| Sidecar process lifecycle (start/stop/restart) | Suggest / re-fit vision helpers |
| Server log stream | |

Rationale: only the C# shell can see the filesystem/registry/subprocess and persist
config, so IPC is the only option for that half. Routing every MIDI tick through the
shell would add a hop and make the shell a bottleneck/relay for something the browser
can already reach directly and reconnect on its own (`midi-feed.ts` already has its own
1.5 s reconnect loop). **Recommended: keep the split as-is.**

Action item: add a small `/api/health` GET route to `sidecar/server.py` (uptime since
process start, total MIDI/NHL events emitted — `_stats["sent"]`/`_stats["midi_events"]`
already exist internally) so `Status.tsx` can stop hardcoding placeholders. This follows
the same ownership rule: the sidecar already tracks these counters for its own
30-second status log line, so it's the natural owner.

### 2. Status model: shared types for component state

Current approach: hand-mirrored TypeScript/C# types (`ipc.ts` comment: "Do not rename
them on one side only — the C# switch and the TypeScript switch must stay in lockstep").

Options:
- **(a) Status quo** — zero tooling change, relies on code review discipline. Workable
  today (~6 message types).
- **(b) Codegen** from one schema (JSON Schema/YAML) shared by C# and TS — correct but
  adds a build step for a surface this small.
- **(c) A lightweight IPC contract test** — a script that constructs every
  `HostMessage`/`ClientMessage` payload shape and asserts the C# switch (or a stub)
  handles it, without full codegen.

**Recommended: (c) now; revisit (b) only if the message surface keeps growing** (e.g.
once the Editor port adds new message types for suggest/re-fit progress).

### 3. Editor's data flow (read/write mapping via sidecar, validated server-side)

`MapDevice.tsx` is already the model to follow: direct REST calls, server-side
validation, WS-pushed layout updates. `Editor.tsx` is the outlier (iframe to legacy
`edit.html`).

Options:
- **(a) Keep the iframe** — zero cost, but ships a second, non-Tailwind UI inside the
  "real" app and keeps the XSS-flagged rendering path alive past the point the fix
  lands.
- **(b) Port the box-placement editor into `ui/src/screens/Editor.tsx`** as real React
  (canvas + control list, reusing `fetchControls`/`saveMapping` and adding
  `suggest`/`refit` client calls in `lib/midi-feed.ts` or a new `lib/editor-api.ts`),
  retiring `edit.html` once parity is reached.
- **(c) Incremental port** — wrap the existing canvas/list logic in a thin React shell
  first, decide rendering (no `innerHTML`) as part of the XSS fix, ship before a full
  rewrite.

**Recommended: (b), sequenced after the sidecar security fixes** (CORS/XSS) land, per
the standing project decision that security fixes come before any release. The
suggest/refit/mapping protocol is already proven in `edit.html` — porting is UI work,
not protocol design.

### 4. Where the Lovable code fits

Lovable's `midiMAT` project is a design exploration on an unrelated scaffold (TanStack
Router, its own `server.ts`/`start.ts`, Vitest) with fully mocked data and no
`WebView2`/sidecar awareness. It is not something the shipped WinUI/WebView2 app can or
should depend on at runtime.

**Recommended:** treat it as a design reference only.
- Diff `src/components/midimat/*.tsx` in Lovable against the repo's identically-named
  files for pure-presentation refinements worth pulling forward by hand (props,
  markup, copy) — none were found to be materially different in this pass beyond the
  wiring the repo has already added (e.g. `ServerStatusCard` gained
  `onRestart`/`onStop`/`onOpenOverlay` props; `SetupSummaryScreen` gained live
  `DepsStatus`-driven state).
- Do not add Lovable, TanStack Router, or its `server.ts` as a dependency of the
  `ui/` build.
- No design-token changes needed — tokens are already in sync (see Context).

## Consequences

- No architectural change to the IPC/HTTP split; low risk, matches what's shipped.
- Two small, independent follow-ups: a sidecar `/api/health` route, and an Editor React
  port (after the security fixes).
- The IPC contract-test option is a small addition now rather than a bigger codegen
  investment later, with an explicit revisit trigger (message surface growth).

## Open questions for Jarda

1. Port `Editor.tsx`'s box-placement UI into React now, or hold it until the sidecar
   CORS/XSS security fixes land first (current standing decision says security first)?
2. Add `/api/health` to the sidecar for uptime/event counts, or should the C# shell
   report that instead, since it already supervises the sidecar process and could read
   its own process start time plus forward the WS pump's counters over IPC?
3. Adopt the lightweight IPC contract test now, or leave the hand-mirrored
   `ipc.ts`/`IpcBridge.cs` types as-is until the message surface grows?
4. Once the Editor is ported, should `overlay/edit.html` be deleted, kept as a
   deprecated fallback, or kept permanently as a no-React alternate path (e.g. for
   headless/CLI use)?
