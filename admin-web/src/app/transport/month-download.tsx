"use client";

import { useState } from "react";
import { Button, Input } from "@/components/ui";
import { API_BASE, getToken } from "@/lib/api";

/** Last month in India, as "2026-11": the usual month to download. */
function lastMonth(): string {
  const ist = new Date(Date.now() + 330 * 60_000);
  const d = new Date(Date.UTC(ist.getUTCFullYear(), ist.getUTCMonth() - 1, 1));
  return d.toISOString().slice(0, 7);
}

/**
 * One month in one file: the patient sheet plus every photo of that month's
 * trips, a folder per patient (owner, 2026-12-09), instead of opening each
 * sample to save its pictures.
 *
 * Fetched with the session token rather than opened as a link, because the
 * API needs the Authorization header and a link cannot carry it.
 */
export function MonthDownload() {
  const [month, setMonth] = useState(lastMonth);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function download() {
    setBusy(true);
    setError(null);
    try {
      const url = new URL(`${API_BASE}/transport/export/month`);
      url.searchParams.set("month", month);
      const token = getToken();
      const res = await fetch(url.toString(), {
        headers: token ? { Authorization: `Bearer ${token}` } : {},
      });
      if (!res.ok) {
        let message = `Download failed (${res.status})`;
        try {
          const data = (await res.json()) as { message?: string };
          if (data.message) message = data.message;
        } catch {
          /* not JSON */
        }
        throw new Error(message);
      }
      const blob = await res.blob();
      const a = document.createElement("a");
      a.href = URL.createObjectURL(blob);
      a.download = `MJK-samples-${month}.zip`;
      a.click();
      setTimeout(() => URL.revokeObjectURL(a.href), 60_000);
    } catch (e) {
      setError(
        e instanceof Error ? e.message : "Download failed — try again",
      );
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="flex flex-col items-end gap-1">
      <div className="flex items-center gap-2">
        <Input
          type="month"
          value={month}
          max={new Date().toISOString().slice(0, 7)}
          onChange={(e) => setMonth(e.target.value)}
          aria-label="Month to download"
          className="w-40"
        />
        <Button
          variant="secondary"
          loading={busy}
          disabled={!month}
          onClick={download}
        >
          {busy ? "Preparing…" : "Download month"}
        </Button>
      </div>
      {busy && (
        <p className="text-xs text-ink-soft">
          Every photo of the month — this can take a few minutes.
        </p>
      )}
      {error && <p className="text-xs text-danger">{error}</p>}
    </div>
  );
}
