"use client";

import { useState } from "react";
import { Badge, Button, Input } from "@/components/ui";
import { api } from "@/lib/api";
import type { TransportSample, TubeRepeat } from "@/lib/types";

/** STOOL_1 → "Stool 1", SPUTUM → "Sputum". A legacy plain STOOL is Stool 1. */
export function specimenName(kind: string): string {
  if (kind === "STOOL") return "Stool 1";
  const [word, n] = kind.split("_");
  const name = word.charAt(0) + word.slice(1).toLowerCase();
  return n ? `${name} ${n}` : name;
}

const when = (iso: string | null) =>
  iso
    ? new Date(iso).toLocaleString("en-IN", {
        day: "numeric",
        month: "short",
        hour: "numeric",
        minute: "2-digit",
      })
    : "—";

/**
 * The tubes this patient has given, trip by trip, and any repeats.
 *
 * An admin can ask for a tube to be collected again (the lab rejected it, it
 * leaked) with an optional note and nothing else (owner, 2026-12-09). A rider
 * then sees it in the app and collects it on a new trip, with no new sticker.
 * A request still waiting can be withdrawn; a collected one stays on record.
 */
export function TubesSection({
  sample,
  isAdmin,
  onChange,
}: {
  sample: TransportSample;
  isAdmin: boolean;
  onChange: (updated: TransportSample) => void;
}) {
  const [asking, setAsking] = useState<string | null>(null);
  const [note, setNote] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const repeats = sample.repeats ?? [];
  if (sample.labels.length === 0 && repeats.length === 0) return null;

  const pendingFor = (code: string) =>
    repeats.find((r) => r.labelCode === code && r.round == null);

  async function send(path: string, method: string, body?: unknown) {
    setBusy(true);
    setError(null);
    try {
      const updated = await api<TransportSample>(path, { method, body });
      onChange(updated);
      setAsking(null);
      setNote("");
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not save");
    } finally {
      setBusy(false);
    }
  }

  const request = (code: string) =>
    send(`/transport/samples/${sample.id}/repeats`, "POST", {
      labelCode: code,
      ...(note.trim() ? { note: note.trim() } : {}),
    });

  const cancel = (r: TubeRepeat) => {
    if (!window.confirm(`Withdraw the repeat for ${specimenName(r.label.specimenKind)}?`)) {
      return;
    }
    void send(`/transport/samples/${sample.id}/repeats/${r.id}`, "DELETE");
  };

  const collected = repeats.filter((r) => r.round != null);

  return (
    <section>
      <h3 className="mb-2 text-xs font-semibold tracking-wider text-ink-soft uppercase">
        Samples collected
      </h3>
      <ul className="divide-y divide-line rounded-lg border border-line text-sm">
        {sample.labels.map((t) => {
          const pending = pendingFor(t.code);
          return (
            <li key={t.code} className="px-3 py-2">
              <div className="flex flex-wrap items-center gap-2">
                <span className="font-medium text-ink">
                  {specimenName(t.specimenKind)}
                </span>
                <span className="text-xs text-ink-soft">
                  Trip {t.round ?? 1} · {t.claimedBy?.name ?? "—"} ·{" "}
                  {when(t.claimedAt)}
                </span>
                {pending ? (
                  <>
                    <Badge tone="warn" className="ml-auto">
                      Repeat needed
                    </Badge>
                    {isAdmin && (
                      <Button
                        size="sm"
                        variant="ghost"
                        disabled={busy}
                        onClick={() => cancel(pending)}
                      >
                        Withdraw
                      </Button>
                    )}
                  </>
                ) : (
                  isAdmin &&
                  asking !== t.code && (
                    <Button
                      size="sm"
                      variant="secondary"
                      className="ml-auto"
                      disabled={busy}
                      onClick={() => {
                        setAsking(t.code);
                        setNote("");
                        setError(null);
                      }}
                    >
                      Repeat needed
                    </Button>
                  )
                )}
              </div>
              <p className="font-mono text-[11px] text-ink-faint">{t.code}</p>
              {pending?.note && (
                <p className="mt-1 text-xs text-ink-soft">
                  Note: {pending.note}
                </p>
              )}
              {asking === t.code && (
                <div className="mt-2 flex flex-col gap-2 sm:flex-row">
                  <Input
                    autoFocus
                    value={note}
                    maxLength={500}
                    onChange={(e) => setNote(e.target.value)}
                    placeholder="Note (optional)"
                    aria-label="Note for the repeat"
                    className="flex-1"
                  />
                  <div className="flex gap-2">
                    <Button
                      size="sm"
                      loading={busy}
                      onClick={() => request(t.code)}
                    >
                      Ask for repeat
                    </Button>
                    <Button
                      size="sm"
                      variant="ghost"
                      disabled={busy}
                      onClick={() => setAsking(null)}
                    >
                      Cancel
                    </Button>
                  </div>
                </div>
              )}
            </li>
          );
        })}
        {collected.map((r) => (
          <li key={r.id} className="bg-muted/50 px-3 py-2">
            <div className="flex flex-wrap items-center gap-2">
              <span className="font-medium text-ink">
                {specimenName(r.label.specimenKind)}
              </span>
              <Badge tone="accent">Repeat</Badge>
              <span className="text-xs text-ink-soft">
                Trip {r.round} · {r.collectedBy?.name ?? "—"} ·{" "}
                {when(r.collectedAt)}
              </span>
            </div>
            <p className="text-xs text-ink-soft">
              Asked by {r.requestedBy?.name ?? "—"} on {when(r.requestedAt)}
              {r.note && ` · ${r.note}`}
            </p>
          </li>
        ))}
      </ul>
      {error && <p className="mt-2 text-sm text-danger">{error}</p>}
    </section>
  );
}
