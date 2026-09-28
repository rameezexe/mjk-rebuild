"use client";

import { useCallback, useEffect, useState } from "react";
import { toDataURL } from "qrcode";
import { AppShell, PageHeader } from "@/components/shell";
import {
  Button,
  Card,
  ErrorNote,
  Field,
  Input,
  Spinner,
  cn,
} from "@/components/ui";
import { api } from "@/lib/api";
import { SeriesImport } from "./series-import";

/**
 * Prints sheets of blank sample labels.
 *
 * A label is just an opaque code — `MJK-7QF3K9XB-M`. It is deliberately not
 * written to the database when printed: a sticker means nothing until a courier
 * scans it and fills in the patient, which is what lets a roll be used in any
 * order, by any courier, at any site. Print a hundred, stick them on boxes as
 * they come, and each becomes a sample at the moment it is scanned.
 *
 * The code carries no patient name, no Nikshay id and no link, so a stranger
 * scanning a discarded sticker learns nothing. That is the achievable half of
 * "only our app can read it" — every camera app can decode a QR, so the
 * protection is that there is nothing inside worth decoding.
 */
export default function LabelsPage() {
  // The NGO series is the default: it is what riders use now. MJK minting stays
  // reachable because samples collected under it are still in flight and old
  // APKs keep producing those codes until every rider has updated.
  const [tab, setTab] = useState<"series" | "mjk">("series");

  return (
    <AppShell>
      <PageHeader
        title="QR Labels"
        description="The NGO's pre-printed label series, and the legacy MJK stickers."
      />
      <div className="mb-4 flex gap-1 border-b border-line print:hidden">
        {(
          [
            ["series", "NGO series"],
            ["mjk", "MJK stickers (legacy)"],
          ] as const
        ).map(([key, label]) => (
          <button
            key={key}
            onClick={() => setTab(key)}
            className={cn(
              "-mb-px border-b-2 px-3 py-2 text-sm font-medium transition-colors",
              tab === key
                ? "border-accent text-accent"
                : "border-transparent text-ink-soft hover:text-ink",
            )}
          >
            {label}
          </button>
        ))}
      </div>
      {tab === "series" ? <SeriesImport /> : <LabelsContent />}
    </AppShell>
  );
}

type Label = { code: string; png: string };

function LabelsContent() {
  const [count, setCount] = useState("24");
  const [labels, setLabels] = useState<Label[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const generate = useCallback(async (n: number) => {
    setLoading(true);
    setError(null);
    try {
      const res = await api<{ labels: string[] }>("/transport/labels", {
        query: { count: n },
      });
      // Rendered here rather than on the server: the codes are the payload, and
      // a few dozen QR bitmaps would be a needlessly fat response.
      const rendered = await Promise.all(
        res.labels.map(async (code) => ({
          code,
          png: await toDataURL(code, { width: 320, margin: 1 }),
        })),
      );
      setLabels(rendered);
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not generate labels");
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void generate(24);
  }, [generate]);

  return (
    <>
      {error && <ErrorNote message={error} />}

      <Card className="mb-4 p-4 print:hidden">
        <div className="flex flex-wrap items-end gap-3">
          <Field label="How many">
            <Input
              type="number"
              min="1"
              max="500"
              value={count}
              onChange={(e) => setCount(e.target.value)}
              className="w-32"
            />
          </Field>
          <Button
            onClick={() => void generate(Number(count) || 24)}
            disabled={loading}
          >
            {loading ? "Generating…" : "Generate"}
          </Button>
          <Button
            variant="secondary"
            onClick={() => window.print()}
            disabled={!labels.length}
          >
            Print
          </Button>
          <p className="text-xs text-ink-soft">
            Every sheet is new — printing again never repeats a code.
          </p>
        </div>
      </Card>

      {loading && !labels.length ? (
        <div className="flex justify-center py-20">
          <Spinner className="size-6 text-accent" />
        </div>
      ) : (
        <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-4 print:grid-cols-4 print:gap-2">
          {labels.map((l) => (
            <div
              key={l.code}
              className="rounded-xl border border-line bg-surface p-3 text-center print:break-inside-avoid print:rounded-none"
            >
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img src={l.png} alt={l.code} className="w-full" />
              <p className="mt-1 font-mono text-[11px] break-all text-ink">
                {l.code}
              </p>
            </div>
          ))}
        </div>
      )}
    </>
  );
}
