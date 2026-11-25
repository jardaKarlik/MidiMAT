import { Crosshair, Radio, Save, Usb } from "lucide-react";
import type { LucideIcon } from "lucide-react";
import { useEffect, useMemo, useState } from "react";

import { StatusDot } from "@/components/midimat/status-dot";
import { Button } from "@/components/ui/button";
import {
  fetchControls,
  saveMapping,
  useMidiFeed,
  type ControlRow,
} from "@/lib/midi-feed";

interface Step {
  icon: LucideIcon;
  title: string;
  body: string;
}

const STEPS: Step[] = [
  {
    icon: Usb,
    title: "Connect the controller",
    body: "Plug in the NI controller and confirm it appears in the MIDI port list.",
  },
  {
    icon: Radio,
    title: "Arm signal capture",
    body: "Start listening on the MidiMAT loopMIDI port. Move one control at a time.",
  },
  {
    icon: Crosshair,
    title: "Match the control",
    body: "We show the incoming channel/CC. Pick the matching widget on your controller photo.",
  },
  {
    icon: Save,
    title: "Assign and save",
    body: "Write the mapping to controls.csv so the overlay knows what to highlight.",
  },
];

/** DECKS a control can belong to (the HUD colour key). */
const DECKS = ["A", "B", "C", "D", "FX", "AB"] as const;

export function MapDevice() {
  const feed = useMidiFeed();
  const [controls, setControls] = useState<ControlRow[]>([]);
  const [controlsError, setControlsError] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  // The control list comes from the sidecar (the CSV behind the mapping).
  useEffect(() => {
    let cancelled = false;
    fetchControls()
      .then((rows) => {
        if (!cancelled) {
          setControls(rows);
          setControlsError(null);
        }
      })
      .catch((e: unknown) => {
        if (!cancelled) setControlsError(e instanceof Error ? e.message : String(e));
      });
    return () => {
      cancelled = true;
    };
  }, []);

  // "ch1:cc:16" -> the control row already using that key, if any.
  const mappedByKey = useMemo(() => {
    const map = new Map<string, ControlRow>();
    for (const row of controls) {
      if (!row.cc) continue;
      map.set(`ch${row.channel}:cc:${row.cc}`, row);
    }
    return map;
  }, [controls]);

  // The newest signal the user has not already handled.
  const candidate = useMemo(
    () => feed.signals.find((signal) => !signal.repeat) ?? null,
    [feed.signals],
  );

  async function handleSave(): Promise<void> {
    if (!candidate) return;
    const signal = candidate;
    const existing = mappedByKey.get(signal.identity);
    const parts = signal.identity.split(":");
    const channel = parts[0].replace("ch", "");
    const cc = parts[2] ?? "";
    const id = existing?.id ?? `ch${channel}_${signal.kind}_${cc}`;

    setSaving(true);
    setError(null);
    setNotice(null);
    try {
      await saveMapping({
        id,
        physical: existing?.physical ?? "",
        traktor_out: existing?.traktor_out ?? "",
        channel,
        cc,
        label: existing?.label ?? id,
        deck: existing?.deck ?? "A",
        shape: existing?.shape ?? "circle",
      });
      setNotice(`Saved ${id} — the overlay now knows what to highlight.`);
      setControls(await fetchControls());
    } catch (e: unknown) {
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      setSaving(false);
    }
  }

  const tone =
    feed.status === "live" ? "success" : feed.status === "connecting" ? "warning" : "error";
  const statusText =
    feed.status === "live"
      ? "Live"
      : feed.status === "connecting"
        ? "Connecting…"
        : "Sidecar offline";

  return (
    <>
      <ol className="grid gap-5 md:grid-cols-2">
        {STEPS.map(({ icon: Icon, title, body }, index) => (
          <li key={title} className="rounded-lg border bg-card p-6 shadow-card">
            <div className="flex items-center justify-between gap-3">
              <span className="flex size-10 items-center justify-center rounded-md border bg-raised">
                <Icon className="size-5 text-foreground" strokeWidth={1.75} />
              </span>
              <span className="font-mono text-xs text-muted-foreground">Step {index + 1}</span>
            </div>
            <h2 className="mt-5 text-base font-semibold">{title}</h2>
            <p className="mt-2 text-sm leading-relaxed text-muted-foreground">{body}</p>
          </li>
        ))}
      </ol>

      <section className="mt-10">
        <h2 className="mb-3 text-lg font-semibold">Live signal capture</h2>
        <div className="rounded-lg border bg-card p-6 shadow-card">
          <div className="flex flex-wrap items-center justify-between gap-4">
            <p className="flex items-center gap-2.5 text-sm">
              <StatusDot tone={tone} pulsing={feed.status === "live"} />
              <span>{statusText}</span>
              <span className="text-muted-foreground">·</span>
              <span className="text-muted-foreground">
                {feed.eventCount} event{feed.eventCount === 1 ? "" : "s"} seen
              </span>
            </p>
            <span className="font-mono text-xs text-muted-foreground">ws://127.0.0.1:8787</span>
          </div>

          <div className="mm-scroll mt-5 h-52 overflow-y-auto rounded-md border bg-inset p-5 font-mono text-xs leading-6 text-muted-foreground">
            {feed.signals.length === 0 ? (
              <p>
                {feed.status === "live"
                  ? "Listening. Move a control on the controller to see live MIDI here."
                  : "Waiting for the sidecar… is it running?"}
              </p>
            ) : (
              feed.signals.map((signal) => (
                <p key={signal.key} className="flex gap-4 whitespace-pre-wrap">
                  <span>{new Date(signal.ts * 1000).toLocaleTimeString([], { hour12: false })}</span>
                  <span className="min-w-0 break-all">{signal.display}</span>
                  <span>val={String(signal.value).padStart(3, "0")}</span>
                  {signal.repeat ? <span className="text-muted-foreground">· repeat</span> : null}
                </p>
              ))
            )}
          </div>

          {controlsError ? (
            <p className="mt-3 text-sm text-destructive">
              Could not load the control list: {controlsError}
            </p>
          ) : null}
        </div>
      </section>

      {candidate ? (
        <section className="mt-10">
          <h2 className="mb-3 text-lg font-semibold">Assign this control</h2>
          <div className="rounded-lg border bg-card p-6 shadow-card">
            <p className="text-sm leading-relaxed text-muted-foreground">
              The last movement was{" "}
              <span className="font-mono text-foreground">{candidate.display}</span> (value{" "}
              {candidate.value}). It is{" "}
              {mappedByKey.has(candidate.identity) ? (
                <>
                  already mapped to{" "}
                  <span className="font-mono text-foreground">
                    {mappedByKey.get(candidate.identity)?.id}
                  </span>
                </>
              ) : (
                "not mapped yet"
              )}
              .
            </p>

            <div className="mt-5 grid gap-4 sm:grid-cols-2">
              <label className="flex flex-col gap-1.5">
                <span className="text-xs font-medium text-muted-foreground">Control id</span>
                <input
                  readOnly
                  value={
                    mappedByKey.get(candidate.identity)?.id ??
                    `ch${candidate.identity.split(":")[0].replace("ch", "")}_${candidate.identity.split(":")[1]}_${candidate.identity.split(":")[2]}`
                  }
                  className="min-w-0 rounded-md border bg-background px-3 py-1.5 font-mono text-xs text-foreground outline-none focus-visible:ring-1 focus-visible:ring-ring"
                />
              </label>
              <label className="flex flex-col gap-1.5">
                <span className="text-xs font-medium text-muted-foreground">Deck</span>
                <select
                  defaultValue={mappedByKey.get(candidate.identity)?.deck ?? "A"}
                  className="min-w-0 rounded-md border bg-background px-3 py-1.5 font-mono text-xs text-foreground outline-none focus-visible:ring-1 focus-visible:ring-ring"
                >
                  {DECKS.map((deck) => (
                    <option key={deck} value={deck}>
                      {deck}
                    </option>
                  ))}
                </select>
              </label>
            </div>

            <div className="mt-5 flex flex-wrap items-center gap-3">
              <Button onClick={handleSave} disabled={saving}>
                <Save /> {saving ? "Saving…" : "Save mapping"}
              </Button>
              {notice ? <span className="text-sm text-success">{notice}</span> : null}
              {error ? <span className="text-sm text-destructive">{error}</span> : null}
            </div>
          </div>
        </section>
      ) : null}
    </>
  );
}
