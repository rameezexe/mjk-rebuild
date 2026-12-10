"use client";

import { useEffect, useRef, useState } from "react";
import { Button, cn } from "@/components/ui";
import { API_BASE, getToken } from "@/lib/api";

/** The server's cap on one download; see MAX_MONTHS in the API. */
const MAX_MONTHS = 12;
/** No samples were recorded before this year. */
const MIN_YEAR = 2025;

const SHORT = [
  "Jan", "Feb", "Mar", "Apr", "May", "Jun",
  "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
];
const LONG = [
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December",
];

/** A month as a single number, so ranges compare and count simply. */
type Ym = number; // year * 12 + month index (0–11)
const ym = (year: number, month: number): Ym => year * 12 + month;
const yearOf = (v: Ym) => Math.floor(v / 12);
const monthOf = (v: Ym) => v % 12;
const iso = (v: Ym) =>
  `${yearOf(v)}-${String(monthOf(v) + 1).padStart(2, "0")}`;

/** This month in India: the box and the riders work in IST. */
function thisMonth(): Ym {
  const d = new Date(Date.now() + 330 * 60_000);
  return ym(d.getUTCFullYear(), d.getUTCMonth());
}

function rangeLabel(from: Ym, to: Ym): string {
  if (from === to) return `${LONG[monthOf(from)]} ${yearOf(from)}`;
  const sameYear = yearOf(from) === yearOf(to);
  return sameYear
    ? `${SHORT[monthOf(from)]} – ${SHORT[monthOf(to)]} ${yearOf(to)}`
    : `${SHORT[monthOf(from)]} ${yearOf(from)} – ${SHORT[monthOf(to)]} ${yearOf(to)}`;
}

const mb = (bytes: number) =>
  bytes >= 1e9
    ? `${(bytes / 1e9).toFixed(1)} GB`
    : `${Math.max(1, Math.round(bytes / 1e6))} MB`;

/** Chrome and Edge can write a download straight to disk as it arrives. */
type SavePicker = (opts: {
  suggestedName: string;
  types: { description: string; accept: Record<string, string[]> }[];
}) => Promise<{ createWritable: () => Promise<WritableStream<Uint8Array>> }>;

/**
 * One or more months in one file: the patient sheet plus one PDF per patient
 * holding their whole record for those months' trips, photos included (owner,
 * 2026-12-09 and 2026-12-10).
 *
 * The month picker opens as a small calendar: a year with its twelve months.
 * Tap one month, or tap a first and a last month for a range of up to twelve.
 *
 * Where the browser allows it (Chrome, Edge) the file is written to disk as
 * it arrives, so even a year of photos never sits in the browser's memory.
 * Elsewhere it is collected in memory and saved at the end.
 */
export function MonthDownload() {
  const latest = thisMonth();
  const [from, setFrom] = useState<Ym>(latest - 1);
  const [to, setTo] = useState<Ym>(latest - 1);
  /** Set after the first tap of a range, until the second. */
  const [anchor, setAnchor] = useState<Ym | null>(null);
  const [open, setOpen] = useState(false);
  const [year, setYear] = useState(yearOf(latest - 1));

  const [busy, setBusy] = useState(false);
  const [received, setReceived] = useState(0);
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState<string | null>(null);
  const cancel = useRef<AbortController | null>(null);
  const box = useRef<HTMLDivElement>(null);

  // Close the calendar on a click outside it, or on Escape.
  useEffect(() => {
    if (!open) return;
    const onDown = (e: MouseEvent) => {
      if (box.current && !box.current.contains(e.target as Node)) {
        setOpen(false);
        setAnchor(null);
      }
    };
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        setOpen(false);
        setAnchor(null);
      }
    };
    document.addEventListener("mousedown", onDown);
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("mousedown", onDown);
      document.removeEventListener("keydown", onKey);
    };
  }, [open]);

  const count = to - from + 1;

  function pick(v: Ym) {
    setError(null);
    setDone(null);
    if (anchor === null) {
      // First tap: this month alone, and the start of a range if another
      // month is tapped next.
      setFrom(v);
      setTo(v);
      setAnchor(v);
      return;
    }
    const [a, b] = v < anchor ? [v, anchor] : [anchor, v];
    if (b - a + 1 > MAX_MONTHS) {
      setError(`Choose at most ${MAX_MONTHS} months at a time.`);
      return;
    }
    setFrom(a);
    setTo(b);
    setAnchor(null);
    setOpen(false);
  }

  function preset(first: Ym, last: Ym) {
    setFrom(Math.max(first, ym(MIN_YEAR, 0)));
    setTo(last);
    setAnchor(null);
    setError(null);
    setDone(null);
    setOpen(false);
  }

  async function download() {
    setError(null);
    setDone(null);
    const label =
      from === to ? iso(from) : `${iso(from)}-to-${iso(to)}`;
    const name = `MJK-samples-${label}.zip`;

    // Ask where to save first: the browser only allows the dialog straight
    // after a click, not after the download has been waiting on the server.
    const picker = (window as unknown as { showSaveFilePicker?: SavePicker })
      .showSaveFilePicker;
    let file: WritableStream<Uint8Array> | null = null;
    if (picker) {
      try {
        const handle = await picker({
          suggestedName: name,
          types: [
            { description: "ZIP file", accept: { "application/zip": [".zip"] } },
          ],
        });
        file = await handle.createWritable();
      } catch (e) {
        if (e instanceof DOMException && e.name === "AbortError") return;
        file = null; // fall back to saving at the end
      }
    }

    const stop = new AbortController();
    cancel.current = stop;
    setBusy(true);
    setReceived(0);
    try {
      const url = new URL(`${API_BASE}/transport/export/month`);
      url.searchParams.set("from", iso(from));
      url.searchParams.set("to", iso(to));
      const token = getToken();
      const res = await fetch(url.toString(), {
        headers: token ? { Authorization: `Bearer ${token}` } : {},
        signal: stop.signal,
      });
      if (!res.ok || !res.body) {
        let message = `Download failed (${res.status})`;
        try {
          const data = (await res.json()) as { message?: string };
          if (data.message) message = data.message;
        } catch {
          /* not JSON */
        }
        throw new Error(message);
      }

      const reader = res.body.getReader();
      const writer = file?.getWriter();
      const chunks: Uint8Array[] = [];
      let total = 0;
      for (;;) {
        const { done: end, value } = await reader.read();
        if (end) break;
        total += value.byteLength;
        setReceived(total);
        if (writer) await writer.write(value);
        else chunks.push(value);
      }
      if (writer) {
        await writer.close();
      } else {
        const blob = new Blob(chunks as BlobPart[], { type: "application/zip" });
        const a = document.createElement("a");
        a.href = URL.createObjectURL(blob);
        a.download = name;
        a.click();
        setTimeout(() => URL.revokeObjectURL(a.href), 60_000);
      }
      setDone(`Saved ${name} (${mb(total)})`);
    } catch (e) {
      // Discard a half-written file rather than leave a broken ZIP behind.
      await file?.abort().catch(() => undefined);
      if (stop.signal.aborted) setError("Download cancelled.");
      else setError(e instanceof Error ? e.message : "Download failed — try again");
    } finally {
      cancel.current = null;
      setBusy(false);
    }
  }

  return (
    <div className="flex flex-col items-end gap-1">
      <div className="relative flex items-center gap-2" ref={box}>
        <button
          type="button"
          disabled={busy}
          onClick={() => {
            setYear(yearOf(to));
            setAnchor(null);
            setOpen((o) => !o);
          }}
          aria-haspopup="dialog"
          aria-expanded={open}
          className="inline-flex items-center gap-2 rounded-lg border border-line bg-surface px-3 py-2 text-sm text-ink hover:bg-muted disabled:opacity-50"
        >
          <svg
            viewBox="0 0 24 24"
            className="size-4 text-ink-soft"
            fill="none"
            stroke="currentColor"
            strokeWidth="2"
            aria-hidden
          >
            <rect x="3" y="5" width="18" height="16" rx="2" />
            <path d="M3 10h18M8 3v4M16 3v4" />
          </svg>
          {rangeLabel(from, to)}
          {count > 1 && (
            <span className="text-xs text-ink-faint">({count} months)</span>
          )}
        </button>

        {busy ? (
          <Button variant="secondary" onClick={() => cancel.current?.abort()}>
            Cancel
          </Button>
        ) : (
          <Button onClick={download}>Download</Button>
        )}

        {open && (
          <div
            role="dialog"
            aria-label="Choose months"
            className="absolute top-full right-0 z-30 mt-2 w-72 rounded-xl border border-line bg-surface p-3 shadow-lg"
          >
            <div className="mb-2 flex items-center justify-between">
              <button
                type="button"
                onClick={() => setYear((y) => y - 1)}
                disabled={year <= MIN_YEAR}
                aria-label="Previous year"
                className="rounded-md px-2 py-1 text-ink-soft hover:bg-muted disabled:opacity-30"
              >
                ‹
              </button>
              <span className="text-sm font-semibold text-ink">{year}</span>
              <button
                type="button"
                onClick={() => setYear((y) => y + 1)}
                disabled={year >= yearOf(latest)}
                aria-label="Next year"
                className="rounded-md px-2 py-1 text-ink-soft hover:bg-muted disabled:opacity-30"
              >
                ›
              </button>
            </div>

            <div className="grid grid-cols-3 gap-1.5">
              {SHORT.map((name, i) => {
                const v = ym(year, i);
                const future = v > latest;
                const ends = v === from || v === to;
                const inside = v > from && v < to;
                return (
                  <button
                    key={name}
                    type="button"
                    disabled={future}
                    onClick={() => pick(v)}
                    className={cn(
                      "rounded-lg py-2 text-sm transition-colors disabled:cursor-not-allowed disabled:opacity-30",
                      ends
                        ? "bg-accent font-semibold text-on-accent"
                        : inside
                          ? "bg-accent-soft text-ink"
                          : "text-ink hover:bg-muted",
                      v === latest && !ends && "ring-1 ring-line",
                    )}
                  >
                    {name}
                  </button>
                );
              })}
            </div>

            <p className="mt-2 text-xs text-ink-soft">
              {anchor === null
                ? "Tap a month. For several months, tap the first and then the last."
                : `From ${SHORT[monthOf(anchor)]} ${yearOf(anchor)} — now tap the last month, or Done for just this one.`}
            </p>

            <div className="mt-3 flex flex-wrap gap-1.5 border-t border-line pt-3">
              <Chip onClick={() => preset(latest - 1, latest - 1)}>
                Last month
              </Chip>
              <Chip onClick={() => preset(latest - 3, latest - 1)}>
                Last 3 months
              </Chip>
              <Chip onClick={() => preset(latest, latest)}>This month</Chip>
              <Chip
                onClick={() => {
                  setAnchor(null);
                  setOpen(false);
                }}
                className="ml-auto font-medium text-accent"
              >
                Done
              </Chip>
            </div>
          </div>
        )}
      </div>

      {busy && (
        <p className="text-xs text-ink-soft">
          {received > 0
            ? `Downloading… ${mb(received)} so far`
            : "Building each patient's record… a month can take a few minutes."}
        </p>
      )}
      {done && !busy && <p className="text-xs text-ok">{done}</p>}
      {error && !busy && <p className="text-xs text-danger">{error}</p>}
    </div>
  );
}

function Chip({
  children,
  onClick,
  className,
}: {
  children: React.ReactNode;
  onClick: () => void;
  className?: string;
}) {
  return (
    <button
      type="button"
      onClick={onClick}
      className={cn(
        "rounded-full border border-line px-2.5 py-1 text-xs text-ink-soft hover:bg-muted",
        className,
      )}
    >
      {children}
    </button>
  );
}
