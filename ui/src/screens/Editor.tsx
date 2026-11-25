import { Crop, ExternalLink, MonitorPlay, SlidersHorizontal, WandSparkles } from "lucide-react";
import type { LucideIcon } from "lucide-react";
import { useEffect, useState } from "react";

import { Button } from "@/components/ui/button";
import { EDITOR_URL, HTTP_BASE } from "@/lib/constants";

interface GuideStep {
  icon: LucideIcon;
  title: string;
  body: string;
}

const GUIDE_STEPS: GuideStep[] = [
  {
    icon: Crop,
    title: "Load a controller photo",
    body: "Drop a top-down screenshot of your controller. The editor uses it as the canvas for every widget.",
  },
  {
    icon: WandSparkles,
    title: "Place widgets",
    body: "Draw boxes over each knob, fader and button. Use AI Suggest to auto-detect, then nudge by hand.",
  },
  {
    icon: SlidersHorizontal,
    title: "Bind to MIDI",
    body: "Each box is bound to a channel/CC pair so the overlay highlights exactly the control that moved.",
  },
];

/**
 * Is the sidecar up?
 *
 * The editor page itself is served BY the sidecar, so a failed probe means
 * the iframe would render the browser's own error page. Probe first and show
 * a useful message instead of a broken frame.
 */
async function sidecarReachable(signal: AbortSignal): Promise<boolean> {
  try {
    const response = await fetch(`${HTTP_BASE}/api/controls`, {
      cache: "no-store",
      signal,
    });
    return response.ok;
  } catch {
    return false;
  }
}

export function Editor() {
  const [url, setUrl] = useState(EDITOR_URL);
  const [reachable, setReachable] = useState<boolean | null>(null);

  // Probe on mount, and re-check whenever the URL changes.
  useEffect(() => {
    const controller = new AbortController();
    setReachable(null);
    sidecarReachable(controller.signal).then(setReachable);
    return () => controller.abort();
  }, [url]);

  return (
    <>
      <section className="rounded-lg border bg-card p-6 shadow-card">
        <h2 className="text-lg font-semibold">How the editor works</h2>
        <div className="mt-5 grid gap-6 sm:grid-cols-3">
          {GUIDE_STEPS.map(({ icon: Icon, title, body }) => (
            <div key={title} className="flex flex-col gap-3">
              <span className="flex size-10 items-center justify-center rounded-md border bg-raised">
                <Icon className="size-5 text-foreground" strokeWidth={1.75} />
              </span>
              <h3 className="text-base font-semibold">{title}</h3>
              <p className="text-sm text-muted-foreground">{body}</p>
            </div>
          ))}
        </div>
      </section>

      <section className="mt-10">
        <h2 className="mb-3 text-lg font-semibold">Visual editor</h2>
        <div className="overflow-hidden rounded-lg border bg-card shadow-card">
          <div className="flex flex-wrap items-center gap-2 border-b px-4 py-3">
            <input
              value={url}
              onChange={(event) => setUrl(event.target.value)}
              spellCheck={false}
              aria-label="Editor URL"
              className="min-w-0 flex-1 rounded-md border bg-background px-3 py-1.5 font-mono text-xs text-foreground outline-none placeholder:text-muted-foreground focus-visible:ring-1 focus-visible:ring-ring"
            />
            <Button
              variant="outline"
              size="sm"
              onClick={() => window.open(url, "_blank", "noopener,noreferrer")}
            >
              <ExternalLink /> Open in browser
            </Button>
          </div>

          {reachable === false ? (
            <div className="flex h-[460px] flex-col items-center justify-center gap-4 bg-inset px-6 text-center">
              <span className="flex size-12 items-center justify-center rounded-md border bg-raised">
                <MonitorPlay className="size-6 text-primary" strokeWidth={1.75} />
              </span>
              <p className="text-base font-semibold">The sidecar is not running</p>
              <p className="max-w-md text-sm text-muted-foreground">
                The editor is served by the Python sidecar on port 8080. Start it, then reload this
                screen — the editor will appear here.
              </p>
              <p className="font-mono text-xs text-muted-foreground">{EDITOR_URL}</p>
            </div>
          ) : (
            <iframe
              src={url}
              title="MidiMAT visual editor"
              className="h-[460px] w-full border-0 bg-inset"
            />
          )}
        </div>
      </section>
    </>
  );
}
