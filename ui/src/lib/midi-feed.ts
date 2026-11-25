import { useCallback, useEffect, useRef, useState } from "react";

import { HTTP_BASE, WS_URL } from "@/lib/constants";

/* ===========================================================================
 * Live MIDI feed.
 *
 * The management UI lives on the https://midimat.local virtual origin and
 * the sidecar listens on ws://127.0.0.1:8787. That hop works — a WebSocket
 * is not subject to the CORS preflight that fetch() needs, and 127.0.0.1
 * counts as a potentially-trustworthy origin, so the https page may open a
 * ws:// socket to it. (The HTTP API does NOT work that way: those requests
 * are cross-origin and need CORS headers on the sidecar — see
 * QuietStaticHandler.end_headers in sidecar/server.py.)
 *
 * Event types arriving on the same socket:
 *   - "hello" → the current layout (widget ids, labels, decks, boxes)
 *   - "raw"   → EVERY incoming MIDI key, mapped or not (the "Map New Device"
 *               screen needs unmapped keys to learn them)
 *   - "midi"  → a resolved event (what the overlay glows on)
 * ======================================================================== */

/** A raw MIDI key as the sidecar reports it. */
export interface RawMidiEvent {
  /** MIDI port name ("MidiMAT", or the controller's own port). */
  port: string;
  /** 0-based channel, as in cc_map.json. */
  channel: number;
  /** 1-based channel, as Traktor shows it (Ch01..Ch16). */
  channel_display: number;
  /** "cc" (control change) or "note". */
  kind: "cc" | "note";
  /** CC number (0-127) or note number. */
  number: number;
  /** Current value (0-127). */
  value: number;
  /** Unix timestamp (seconds). */
  ts: number;
}

/** One row in the "live signal capture" list. */
export interface SignalRow {
  /** Stable key for React lists. */
  key: string;
  /** e.g. "ch1:cc:16" */
  identity: string;
  /** "cc" or "note" — the kind of MIDI key this row is. */
  kind: "cc" | "note";
  /** The key as Traktor shows it: "Ch01 · CC 16". */
  display: string;
  value: number;
  /** True once this key has been seen before (repeat of an earlier one). */
  repeat: boolean;
  ts: number;
}

export type FeedStatus = "connecting" | "live" | "offline";

export interface MidiFeedValue {
  status: FeedStatus;
  /** Newest first, bounded. */
  signals: SignalRow[];
  /** Total events seen since the socket opened. */
  eventCount: number;
  /** Keys seen so far (identity -> first seen). */
  seenKeys: Set<string>;
}

const MAX_ROWS = 60;

/** Stable identity of a MIDI key (ch + kind + number). */
export function keyIdentity(event: RawMidiEvent): string {
  return `ch${event.channel_display}:${event.kind}:${event.number}`;
}

/** "Ch01 · CC 16" — how Traktor labels a key. */
export function keyDisplay(event: RawMidiEvent): string {
  const kind = event.kind === "note" ? "Note" : "CC";
  return `Ch${String(event.channel_display).padStart(2, "0")} · ${kind} ${event.number}`;
}

/**
 * Subscribe to the sidecar's WebSocket and expose the live MIDI feed.
 *
 * Reconnects with a fixed delay while the sidecar is down (it may still be
 * starting), so the screen fills in as soon as it comes up.
 */
export function useMidiFeed(): MidiFeedValue {
  const [status, setStatus] = useState<FeedStatus>("connecting");
  const [signals, setSignals] = useState<SignalRow[]>([]);
  const [eventCount, setEventCount] = useState(0);
  const [seenKeys, setSeenKeys] = useState<Set<string>>(new Set());

  // Refs keep the socket callback stable (no re-subscribe on every render).
  const seenRef = useRef<Set<string>>(new Set());
  const rowsRef = useRef<SignalRow[]>([]);
  const closedRef = useRef(false);

  const handleRaw = useCallback((event: RawMidiEvent) => {
    const identity = keyIdentity(event);
    const repeat = seenRef.current.has(identity);
    seenRef.current.add(identity);

    const row: SignalRow = {
      key: `${identity}:${event.ts}`,
      identity,
      kind: event.kind,
      display: keyDisplay(event),
      value: event.value,
      repeat,
      ts: event.ts,
    };

    rowsRef.current = [row, ...rowsRef.current].slice(0, MAX_ROWS);
    setSignals(rowsRef.current);
    setSeenKeys(new Set(seenRef.current));
    setEventCount((n) => n + 1);
  }, []);

  useEffect(() => {
    closedRef.current = false;
    let retry: ReturnType<typeof setTimeout> | undefined;

    const connect = (): void => {
      if (closedRef.current) return;

      let socket: WebSocket;
      try {
        socket = new WebSocket(WS_URL);
      } catch {
        setStatus("offline");
        retry = setTimeout(connect, 1500);
        return;
      }

      socket.onopen = () => setStatus("live");

      socket.onmessage = (message) => {
        let payload: unknown;
        try {
          payload = JSON.parse(String(message.data));
        } catch {
          return;
        }
        if (!payload || typeof payload !== "object") return;
        if ((payload as { type?: string }).type === "raw") {
          handleRaw(payload as RawMidiEvent);
        }
      };

      socket.onclose = () => {
        if (closedRef.current) return;

        setStatus("offline");
        retry = setTimeout(connect, 1500);
      };

      socket.onerror = () => {
        // onclose follows; the retry is scheduled there.
      };
    };

    connect();

    return () => {
      closedRef.current = true;
      if (retry) clearTimeout(retry);
    };
  }, [handleRaw]);

  return { status, signals, eventCount, seenKeys };
}


/* ---- sidecar REST API (cross-origin; the sidecar sends CORS headers) ---- */

/** One row of the control list the sidecar serves (`/api/controls`). */
export interface ControlRow {
  id: string;
  physical?: string;
  traktor_out?: string;
  channel?: string;
  cc?: string;
  label?: string;
  deck?: string;
  shape?: string;
  x?: string;
  y?: string;
  w?: string;
  h?: string;
  verified?: string;
}

/** Load the control rows (the CSV behind the mapping) from the sidecar. */
export async function fetchControls(): Promise<ControlRow[]> {
  const response = await fetch(`${HTTP_BASE}/api/controls`, { cache: "no-store" });
  if (!response.ok) {
    throw new Error(`controls request failed (${response.status})`);
  }
  const body = (await response.json()) as { rows?: ControlRow[] };
  return body.rows ?? [];
}

/** A mapping row to save (a control's channel/CC + labels). */
export interface MappingPayload {
  id: string;
  physical?: string;
  traktor_out?: string;
  channel: string;
  cc: string;
  label?: string;
  deck?: string;
  shape?: string;
}

/**
 * Save one mapping row to the sidecar.
 *
 * The sidecar merges it into mapping/controls.csv, rebuilds cc_map.json and
 * layout.json, and pushes the new layout to every connected overlay — so the
 * mapping takes effect immediately, with no OBS refresh.
 */
export async function saveMapping(payload: MappingPayload): Promise<{ ok: boolean; id: string }> {
  const response = await fetch(`${HTTP_BASE}/api/mapping`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(payload),
  });
  const body = (await response.json()) as { ok?: boolean; id?: string; error?: string };
  if (!response.ok) {
    throw new Error(body.error ?? `mapping save failed (${response.status})`);
  }
  return { ok: body.ok === true, id: body.id ?? payload.id };
}
