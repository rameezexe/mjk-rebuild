"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { Button, Card, ErrorNote, Spinner, cn } from "@/components/ui";
import { api } from "@/lib/api";
import type { LabelImportResult, LabelStock } from "@/lib/types";

/**
 * Loads the NGO's pre-printed label series and reports what is left.
 *
 * The series is finite — 1,850 serials across Mumbai, Delhi and Chennai, nine
 * tube labels each — and unlike the MJK codes on the other tab, these must be in
 * the database before a rider can use one: the format has no checksum, so being
 * in this inventory is the only thing that makes a code valid.
 *
 * Codes are pulled out of whatever is pasted or picked with a pattern match, so
 * the NGO's markdown tables, a CSV, a column copied straight out of Excel, or
 * the .xlsx workbook itself all work without asking anyone to reformat a
 * spreadsheet.
 */

/**
 * `0001-ETBIC-MUM/TS1/2026`, wherever it appears in the pasted text. The serial
 * number and city are captured rather than sliced out by offset — the segments
 * are fixed-width today, and counting characters is how that silently breaks if
 * the NGO ever widens one.
 *
 * The boundary guards are the important part. Without them a malformed code is
 * not skipped but *silently repaired*: `12345-ETBIC-MUM/ST/2026` yields
 * `2345-…` and `…/ST/20267` yields `…/2026`, both of which are shape-valid, so
 * the server accepts them. That would mint a label the NGO never printed, and
 * because these codes carry no checksum, being in the inventory is the only
 * thing that makes one valid — a rider would be handed a tube that validates
 * and does not exist. Dropping the line instead shows up as a count that
 * disagrees with the NGO's, which someone can actually notice.
 */
const CODE_RE =
  /(?<![0-9A-Za-z])(\d{4})-ETBIC-([A-Z]{3})\/(?:ST-[1-4]|ST|TS[1-4]|Sputum-GA-GL)\/(\d{4})(?![0-9A-Za-z])/gi;

/**
 * Matches the server's cap. The full series is 11,100 codes and sending them in
 * one request would be a multi-megabyte body parsed in memory on a 1.9 GB box;
 * batching also means a dropped connection costs one batch, not the import.
 */
const BATCH = 2000;

const CITY_NAMES: Record<string, string> = {
  MUM: "Mumbai",
  DEL: "Delhi",
  CHN: "Chennai",
};

const cityName = (code: string) => CITY_NAMES[code] ?? code;

interface FoundCode {
  code: string;
  city: string;
  serial: string;
}

function extractCodes(text: string): FoundCode[] {
  // Keyed by code so a duplicate collapses — pasting two overlapping files, or
  // the same file twice, is a normal mistake and not worth an error.
  const byCode = new Map<string, FoundCode>();
  for (const m of text.matchAll(CODE_RE)) {
    const [code, serialNo, city, year] = m;
    // Uppercased to match how the server stores them.
    byCode.set(code.toUpperCase(), {
      code: code.toUpperCase(),
      city: city.toUpperCase(),
      serial: `${serialNo}-ETBIC-${city.toUpperCase()}/${year}`,
    });
  }
  return [...byCode.values()];
}

/* ------------------------------------------------------------------ xlsx --
 *
 * The NGO sends the series as an .xlsx, and two things stop it being read the
 * way a CSV is.
 *
 * First, an .xlsx is a ZIP archive, so `File.text()` returns binary noise.
 *
 * Second — and this is the part that defeats every naive reader — the cells do
 * not contain the codes. They contain formulas:
 *
 *     =TEXT(ROW(E11),"0000")&"-ETBIC-MUM/TS4/2026"
 *
 * with only the *cached* result of the last recalculation stored alongside, in
 * the sheet's `<v>` element. That cached literal is exactly what we want, and
 * it sits in the XML as plain text, so the same pattern match used on a pasted
 * table finds it with no cell walking, no formula evaluation and no shared
 * string table to resolve. Running the identical `extractCodes` over the sheet
 * XML also means a workbook gets the same boundary-guarded validation a CSV
 * does — one code path, not two, so there is no second route by which a
 * malformed code could be silently repaired into a label the NGO never
 * printed.
 *
 * Unzipping is done against the browser's own `DecompressionStream` rather
 * than a spreadsheet library: the registry build of SheetJS is pinned at an
 * advisory-carrying 0.18.5, and reading a handful of ZIP headers is a smaller
 * thing to own than a spreadsheet engine we would use one percent of.
 */

const ZIP_EOCD = 0x06054b50;
const ZIP_CENTRAL = 0x02014b50;
const ZIP64_MARKER = 0xffffffff;

/** Sheet bodies and the shared string table — everything a code can hide in. */
const WANTED = /^xl\/(worksheets\/.+\.xml|sharedStrings\.xml)$/i;

async function inflateRaw(bytes: Uint8Array): Promise<string> {
  const stream = new Blob([bytes as BlobPart])
    .stream()
    .pipeThrough(new DecompressionStream("deflate-raw"));
  return new Response(stream).text();
}

/** Every member of the archive we care about, concatenated as XML text. */
async function readXlsxXml(file: File): Promise<string> {
  const buf = new Uint8Array(await file.arrayBuffer());
  const view = new DataView(buf.buffer);
  const u32 = (at: number) => view.getUint32(at, true);
  const u16 = (at: number) => view.getUint16(at, true);

  // The end-of-central-directory record is last, but a trailing comment can
  // push it back by up to 64 KB, so scan backwards for its signature.
  let eocd = -1;
  for (let i = buf.length - 22; i >= 0 && i >= buf.length - 22 - 0xffff; i--) {
    if (u32(i) === ZIP_EOCD) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) throw new Error("That file is not a readable .xlsx workbook");

  const count = u16(eocd + 10);
  let at = u32(eocd + 16);
  const decoder = new TextDecoder();
  const parts: string[] = [];

  for (let i = 0; i < count && u32(at) === ZIP_CENTRAL; i++) {
    const method = u16(at + 10);
    const compressed = u32(at + 20);
    const nameLen = u16(at + 28);
    const extraLen = u16(at + 30);
    const commentLen = u16(at + 32);
    const localAt = u32(at + 42);
    const name = decoder.decode(buf.subarray(at + 46, at + 46 + nameLen));
    at += 46 + nameLen + extraLen + commentLen;

    if (!WANTED.test(name)) continue;
    if (compressed === ZIP64_MARKER || localAt === ZIP64_MARKER) {
      throw new Error("That workbook is too large to read here — export a CSV");
    }

    // The local header repeats the name and carries its own extra field, whose
    // length routinely differs from the central one — so read it, don't reuse.
    const dataAt = localAt + 30 + u16(localAt + 26) + u16(localAt + 28);
    const raw = buf.subarray(dataAt, dataAt + compressed);
    parts.push(method === 0 ? decoder.decode(raw) : await inflateRaw(raw));
  }

  if (!parts.length) throw new Error("No sheets found in that workbook");
  return parts.join("\n");
}

/**
 * The codes from a workbook, one per line. Deliberately not the raw XML: it is
 * megabytes, and it is the textarea's contents that the preview re-scans on
 * every keystroke.
 */
async function readXlsxCodes(file: File): Promise<string> {
  return extractCodes(await readXlsxXml(file))
    .map((f) => f.code)
    .join("\n");
}

export function SeriesImport() {
  const [text, setText] = useState("");
  const [stock, setStock] = useState<LabelStock[] | null>(null);
  const [busy, setBusy] = useState(false);
  const [progress, setProgress] = useState<string | null>(null);
  const [result, setResult] = useState<LabelImportResult | null>(null);
  const [error, setError] = useState<string | null>(null);
  const fileInput = useRef<HTMLInputElement>(null);

  const loadStock = useCallback(async () => {
    try {
      setStock(await api<LabelStock[]>("/transport/labels/stock"));
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not load stock");
    }
  }, []);

  useEffect(() => {
    void loadStock();
  }, [loadStock]);

  /** What the pasted text contains, worked out before anything is sent. */
  const preview = useMemo(() => {
    const found = extractCodes(text);
    const byCity = new Map<string, Set<string>>();
    for (const f of found) {
      const serials = byCity.get(f.city) ?? new Set<string>();
      serials.add(f.serial);
      byCity.set(f.city, serials);
    }
    return {
      codes: found.map((f) => f.code),
      cities: [...byCity.entries()]
        .map(([city, serials]) => ({ city, serials: serials.size }))
        .sort((a, b) => a.city.localeCompare(b.city)),
    };
  }, [text]);

  const pickFiles = async (files: FileList | null) => {
    if (!files?.length) return;
    setError(null);
    try {
      const parts = await Promise.all(
        [...files].map(async (f) => {
          try {
            return f.name.toLowerCase().endsWith(".xlsx")
              ? await readXlsxCodes(f)
              : await f.text();
          } catch (e) {
            const why = e instanceof Error ? e.message : "could not be read";
            throw new Error(`${f.name}: ${why}`);
          }
        }),
      );
      // Appended, not replaced: the series arrives as one file per city and
      // they are meant to be loaded together.
      setText((prev) => [prev, ...parts].filter(Boolean).join("\n"));
      setResult(null);
    } catch (e) {
      // Naming the file matters when several were picked at once and only one
      // of them is the unreadable one.
      setError(e instanceof Error ? e.message : "Could not read those files");
    }
  };

  const runImport = async () => {
    const { codes } = preview;
    if (!codes.length) return;

    setBusy(true);
    setError(null);
    setResult(null);
    const total = { seen: 0, added: 0, alreadyPresent: 0 };
    const batches = Math.ceil(codes.length / BATCH);

    try {
      for (let i = 0; i < batches; i++) {
        setProgress(`Batch ${i + 1} of ${batches}…`);
        const res = await api<LabelImportResult>("/transport/labels/import", {
          method: "POST",
          body: { codes: codes.slice(i * BATCH, (i + 1) * BATCH) },
        });
        total.seen += res.seen;
        total.added += res.added;
        total.alreadyPresent += res.alreadyPresent;
      }
      setResult(total);
      await loadStock();
    } catch (e) {
      setError(e instanceof Error ? e.message : "Import failed");
    } finally {
      setBusy(false);
      setProgress(null);
    }
  };

  return (
    <div className="space-y-4">
      {error && <ErrorNote message={error} />}

      <Card className="p-4">
        <h2 className="text-sm font-semibold text-ink">Stock</h2>
        <p className="mt-0.5 mb-3 text-xs text-ink-soft">
          Counted in serials — one serial is one patient, whichever of its nine
          tube labels get used.
        </p>
        {!stock ? (
          <div className="flex justify-center py-6">
            <Spinner className="size-5 text-accent" />
          </div>
        ) : stock.length === 0 ? (
          <p className="py-4 text-sm text-ink-soft">
            No labels imported yet. Paste the NGO&apos;s files below.
          </p>
        ) : (
          <table className="w-full text-sm">
            <thead>
              <tr className="text-left text-xs text-ink-soft">
                <th className="pb-1 font-medium">City</th>
                <th className="pb-1 text-right font-medium">Serials</th>
                <th className="pb-1 text-right font-medium">Used</th>
                <th className="pb-1 text-right font-medium">Left</th>
              </tr>
            </thead>
            <tbody>
              {stock.map((s) => (
                <tr key={s.cityCode} className="border-t border-line">
                  <td className="py-1.5 text-ink">{cityName(s.cityCode)}</td>
                  <td className="py-1.5 text-right tabular-nums text-ink-soft">
                    {s.serials}
                  </td>
                  <td className="py-1.5 text-right tabular-nums text-ink-soft">
                    {s.used}
                  </td>
                  <td
                    className={cn(
                      "py-1.5 text-right font-medium tabular-nums",
                      // Running out means riders cannot register patients, and
                      // a new block has to come from the NGO -- not something to
                      // discover on the day.
                      s.remaining < 50 ? "text-red-600" : "text-ink",
                    )}
                  >
                    {s.remaining}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </Card>

      <Card className="p-4">
        <h2 className="text-sm font-semibold text-ink">Import</h2>
        <p className="mt-0.5 mb-3 text-xs text-ink-soft">
          Pick the NGO&apos;s Excel workbook, or a CSV, or paste the codes in.
          Re-importing a series already loaded is safe — it adds nothing and
          reports what it found.
        </p>

        <div className="mb-3 flex flex-wrap items-center gap-2">
          <input
            ref={fileInput}
            type="file"
            multiple
            accept=".xlsx,.md,.csv,.txt,.tsv"
            className="hidden"
            onChange={(e) => void pickFiles(e.target.files)}
          />
          <Button
            variant="secondary"
            onClick={() => fileInput.current?.click()}
            disabled={busy}
          >
            Choose files
          </Button>
          {text && (
            <Button
              variant="secondary"
              onClick={() => {
                setText("");
                setResult(null);
              }}
              disabled={busy}
            >
              Clear
            </Button>
          )}
        </div>

        <textarea
          value={text}
          onChange={(e) => {
            setText(e.target.value);
            setResult(null);
          }}
          rows={6}
          spellCheck={false}
          placeholder="0001-ETBIC-MUM/ST/2026 …"
          className="w-full rounded-lg border border-line bg-surface p-2 font-mono text-xs text-ink placeholder:text-ink-soft focus:border-accent focus:outline-none"
        />

        {text && (
          <div className="mt-3 rounded-lg bg-muted p-3 text-sm">
            {preview.codes.length === 0 ? (
              <p className="text-ink-soft">
                No ETBIC labels found in that text.
              </p>
            ) : (
              <>
                <p className="text-ink">
                  <span className="font-semibold">{preview.codes.length}</span>{" "}
                  labels found
                </p>
                <ul className="mt-1 space-y-0.5 text-xs text-ink-soft">
                  {preview.cities.map((c) => (
                    <li key={c.city}>
                      {cityName(c.city)} — {c.serials} serials
                    </li>
                  ))}
                </ul>
              </>
            )}
          </div>
        )}

        <div className="mt-3 flex flex-wrap items-center gap-3">
          <Button
            onClick={() => void runImport()}
            disabled={busy || !preview.codes.length}
          >
            {busy ? (progress ?? "Importing…") : "Import"}
          </Button>
          {result && (
            <p className="text-sm text-ink-soft">
              {result.seen} seen ·{" "}
              <span className="text-ink">{result.added} added</span>
              {result.alreadyPresent > 0 &&
                ` · ${result.alreadyPresent} already present`}
            </p>
          )}
        </div>
      </Card>
    </div>
  );
}
