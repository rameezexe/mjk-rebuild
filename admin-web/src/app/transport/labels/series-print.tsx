"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import { toDataURL } from "qrcode";
import {
  Button,
  Card,
  ErrorNote,
  Field,
  Input,
  Select,
  Spinner,
} from "@/components/ui";
import { api } from "@/lib/api";
import type { LabelPool, LabelStock } from "@/lib/types";

/**
 * Prints scannable QR stickers for the NGO's pre-printed series.
 *
 * The NGO's own labels carry the code as text only, so there is nothing for a
 * rider's camera to read — without this sheet the whole series can only be
 * entered by hand, one 22-character code at a time, at the patient's side.
 *
 * Nothing here mints anything. Every code printed is rebuilt from a serial the
 * database already holds, so a sticker can only exist for a label the NGO
 * actually issued — which matters because ETBIC codes carry no checksum and
 * inventory membership is the only thing that makes one valid.
 *
 * Each sticker also carries a group band, because nine of them differing in one
 * character of a 22-character code is how a rider picks up the wrong tube. See
 * [GROUPS] for what the bands mean and why they are shapes and not colours.
 *
 * Under the QR each sticker names its patient by participant ID, in bold, so
 * a tube can be matched to the NGO's ID sheet without reading the full code.
 *
 * The sheet prints on A4 landscape, eight patients to a page: one row of nine
 * stickers per patient, each tube in its own column. The page size is set by
 * the sheet itself ([PRINT_CSS]), so a browser whose default paper is US Letter
 * still produces A4 pages — a Letter PDF printed on A4 was being cut off.
 */

/**
 * The nine tubes every patient's serial covers, in the order the NGO's own
 * sheet lists them, with its one stool label now four (CHG-1). The suffixes
 * are fixed and shared by all three cities, which is why the pool endpoint can
 * send serials alone and let the codes be rebuilt here — a ninth of the
 * payload.
 */
const TUBES = [
  { suffix: "ST-1", band: "STOOL 1", group: "stool" },
  { suffix: "ST-2", band: "STOOL 2", group: "stool" },
  { suffix: "ST-3", band: "STOOL 3", group: "stool" },
  { suffix: "ST-4", band: "STOOL 4", group: "stool" },
  { suffix: "TS1", band: "SWAB 1", group: "swab12" },
  { suffix: "TS2", band: "SWAB 2", group: "swab12" },
  { suffix: "TS3", band: "SWAB 3", group: "swab34" },
  { suffix: "TS4", band: "SWAB 4", group: "swab34" },
  { suffix: "SPUTUM-GA-GL", band: "SPUTUM", group: "sputum" },
] as const;

/**
 * The four handling groups, and the mark that separates them on paper.
 *
 * Nine stickers that differ in one character of a 22-character code get picked
 * wrong, in front of a family, by someone working one-handed. Colour would
 * separate them instantly but colour printing is not affordable at this
 * volume, so the mark is a *shape* — and a shape paired with a word, because a
 * smudged thermal label can lose either one on its own.
 *
 * Both swab pairs share a mark deliberately: the pair is the unit a rider
 * handles, and which of the two a tube is is the word beside the mark — each
 * sticker's band names its own tube ("SWAB 3", "STOOL 2"), so the tube is not
 * printed a second time underneath. The four stool tubes share one mark for
 * the same reason. `band` here is the group's word, for the legend only.
 *
 * Kept in step with `TubeGroup` in `transport-app/lib/core/qr_label.dart` — the
 * rider matches the shape on screen to the shape in their hand, so if these two
 * tables ever disagree the feature is worse than absent.
 */
const GROUPS = {
  stool: { shape: "circle", band: "STOOL", covers: "Stool 1 to 4" },
  swab12: { shape: "triangle", band: "SWAB 1-2", covers: "Tongue Swab 1 and 2" },
  swab34: { shape: "square", band: "SWAB 3-4", covers: "Tongue Swab 3 and 4" },
  sputum: { shape: "diamond", band: "SPUTUM", covers: "Sputum / GA / GL" },
} as const;

type GroupKey = keyof typeof GROUPS;

/**
 * One sticker's band: its group's shape and its own tube's name, drawn as SVG
 * rather than a styled `div`.
 *
 * A CSS background would not survive printing. Chrome leaves "Background
 * graphics" off unless the operator ticks it, so a black bar with white text
 * would reach the paper as white on white and the mark would simply disappear —
 * silently, and only on the printed copy nobody checks. An SVG `rect` is
 * content rather than background, so it prints either way.
 *
 * It also makes the shapes real geometry instead of `●▲■◆`, which would
 * otherwise depend on whichever font the print host happens to have.
 */
function GroupBand({ group, label }: { group: GroupKey; label?: string }) {
  const { shape, band: groupBand } = GROUPS[group];
  const band = label ?? groupBand;
  return (
    <svg
      viewBox="0 0 100 12"
      className="block w-full"
      role="img"
      aria-label={band}
    >
      <rect width="100" height="12" fill="#000" />
      {shape === "circle" && <circle cx="9" cy="6" r="4" fill="#fff" />}
      {shape === "triangle" && (
        <polygon points="9,1.6 13.6,10.2 4.4,10.2" fill="#fff" />
      )}
      {shape === "square" && (
        <rect x="5" y="2" width="8" height="8" fill="#fff" />
      )}
      {shape === "diamond" && (
        <polygon points="9,1 14,6 9,11 4,6" fill="#fff" />
      )}
      <text
        x="18"
        y="8.9"
        fill="#fff"
        fontSize="7.6"
        fontWeight="700"
        letterSpacing="0.4"
        fontFamily="Helvetica, Arial, sans-serif"
      >
        {band}
      </text>
    </svg>
  );
}

/**
 * The tube's full code on one line, as SVG so it can be made to fit.
 *
 * A sticker is ~28 mm wide inside. A 24-character stool or swab code fits at
 * ~5.5 pt, but `0004-ETBIC-MUM/SPUTUM-GA-GL/2026` is 32 and would need ~4 pt.
 * So the font size is set for 24 characters, and a longer code is squeezed
 * sideways (`textLength`) to the same width at the same height — narrower
 * letters stay more legible than smaller ones. Monospace, so the natural
 * width is known without measuring: 0.6 em per character.
 */
function CodeLine({ code }: { code: string }) {
  const size = 100 / (24 * 0.6);
  const fits = code.length * 0.6 * size <= 100;
  return (
    <svg
      viewBox="0 0 100 8"
      className="sticker-code mt-0.5 block w-full"
      role="img"
      aria-label={code}
    >
      <text
        x="50"
        y="6.4"
        textAnchor="middle"
        fontSize={size}
        fontFamily="ui-monospace, Menlo, Consolas, monospace"
        fill="#000"
        {...(fits ? {} : { textLength: 100, lengthAdjust: "spacingAndGlyphs" })}
      >
        {code}
      </text>
    </svg>
  );
}

/**
 * Patients per sheet. The NGO prints 500 at a time: 4,500 QR bitmaps, 63
 * pages. Drawing them is several seconds of main thread, so
 * [render] does it in chunks of [DRAW_CHUNK] and yields between them — the tab
 * stays responsive and shows how far it has got.
 */
const MAX_PATIENTS = 500;

/** Stickers drawn between yields: a few hundred ms of work at most. */
const DRAW_CHUNK = 100;

/** The NGO's ruling: eight patients, so 72 stickers, on each A4 page. */
const PATIENTS_PER_PAGE = 8;

/**
 * The printed page, fixed in millimetres so what leaves the printer does not
 * depend on the browser's paper default or the window size.
 *
 * A4 landscape is 297 x 210 mm. Each page box is a hair short of that (209 mm)
 * so rounding can never spill it onto a blank extra page, and it has a fixed
 * eight-row grid so a short last page keeps the same sticker size. That leaves
 * each sticker ~30 x 23 mm: room for the band (which names the tube), a
 * 13.5 mm QR, the participant ID, and under it the full code on one line
 * ([CodeLine]).
 *
 * Unlayered, so it wins over the Tailwind utilities on the same elements.
 */
const PRINT_CSS = `
@media print {
  @page { size: A4 landscape; }
  .sticker-page {
    box-sizing: border-box;
    width: 297mm;
    height: 209mm;
    padding: 6mm;
    display: grid;
    grid-template-rows: repeat(${PATIENTS_PER_PAGE}, minmax(0, 1fr));
    row-gap: 1mm;
    overflow: hidden;
    break-after: page;
    margin: 0;
    border: 0;
    border-radius: 0;
    background: #fff;
  }
  /* The screen's space-y margins would push a page past 210 mm. */
  .sticker-page > * { margin: 0; }
  .sticker-page:last-child { break-after: auto; }
  .sticker-row {
    display: grid;
    grid-template-columns: repeat(9, minmax(0, 1fr));
    column-gap: 1.2mm;
    min-height: 0;
  }
  .sticker {
    grid-column-start: var(--col);
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    min-height: 0;
    padding: 0.6mm;
    border: 0.2mm solid #bbb;
  }
  .sticker img { width: auto; height: 13.5mm; margin-top: 0.4mm; }
  .sticker .sticker-id { margin-top: 0.3mm; font-size: 7pt; }
  .sticker .sticker-code { margin-top: 0.2mm; }
}
`;

const CITY_NAMES: Record<string, string> = {
  MUM: "Mumbai",
  DEL: "Delhi",
  CHN: "Chennai",
};

const cityName = (code: string) => CITY_NAMES[code] ?? code;

/**
 * `0001-ETBIC-MUM/2026` + `TS1` -> `0001-ETBIC-MUM/TS1/2026`.
 *
 * Split on the last slash rather than an index: the year is the only segment
 * after it, while the city and serial widths are the NGO's to change.
 */
function codeFor(serial: string, suffix: string) {
  const cut = serial.lastIndexOf("/");
  return `${serial.slice(0, cut)}/${suffix}/${serial.slice(cut + 1)}`;
}

/**
 * `0001-ETBIC-MUM/2026` -> `0001-ETBIC-MUM`: the participant ID on the NGO's
 * "Test ID Sheet" is the serial without its year. Not the child's `projectId`,
 * which is a separate field filled in at collection.
 */
const participantId = (serial: string) =>
  serial.slice(0, serial.lastIndexOf("/"));

/**
 * The tubes to print for one serial. A patient whose single pre-CHG-1 `ST`
 * tube was collected has already given their first stool, so there is no
 * `ST-1` in the inventory for them and printing one would make a sticker for a
 * code that was never issued.
 */
const tubesFor = (s: { takenCodes?: string[] }) =>
  s.takenCodes?.some((c) => c.includes("/ST/"))
    ? TUBES.filter((t) => t.suffix !== "ST-1")
    : TUBES;

/** The leading serial number, for "start at" to mean what it looks like. */
const serialNumber = (serial: string) => parseInt(serial.slice(0, 4), 10);

interface Sticker {
  participant: string;
  band: string;
  code: string;
  png: string;
  group: GroupKey;
  /** 1-based column of this tube in [TUBES], so a missing ST-1 leaves a gap. */
  column: number;
}

/** One patient's row on the sheet. */
interface PatientRow {
  participant: string;
  /** Codes of this patient's tubes already collected. Per tube, not per
   *  serial: a patient who gave both swabs still has seven tubes to give. */
  taken: Set<string>;
  tubes: Sticker[];
}

/** Patient rows split into printed pages of [PATIENTS_PER_PAGE]. */
function pages(rows: PatientRow[]) {
  const out: PatientRow[][] = [];
  for (let i = 0; i < rows.length; i += PATIENTS_PER_PAGE) {
    out.push(rows.slice(i, i + PATIENTS_PER_PAGE));
  }
  return out;
}

export function SeriesPrint() {
  const [stock, setStock] = useState<LabelStock[] | null>(null);
  const [city, setCity] = useState("");
  const [pool, setPool] = useState<LabelPool | null>(null);
  const [start, setStart] = useState("1");
  const [count, setCount] = useState("10");
  const [skipUsed, setSkipUsed] = useState(true);
  const [sheets, setSheets] = useState<PatientRow[] | null>(null);
  const [busy, setBusy] = useState(false);
  const [progress, setProgress] = useState<{
    done: number;
    total: number;
  } | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    void (async () => {
      try {
        const s = await api<LabelStock[]>("/transport/labels/stock");
        setStock(s);
        setCity((c) => c || s[0]?.cityCode || "");
      } catch (e) {
        setError(e instanceof Error ? e.message : "Could not load stock");
      }
    })();
  }, []);

  /** Switching city drops what is on screen: it belongs to the old city. */
  const pickCity = (next: string) => {
    setCity(next);
    setPool(null);
    setSheets(null);
  };

  // The pool is one city's whole serial list — 850 at most, and it carries the
  // used flags, so it is fetched per city rather than per sheet.
  useEffect(() => {
    if (!city) return;
    // Two quick city changes can settle out of order, and the loser would
    // overwrite the winner with another city's serials.
    let live = true;
    void (async () => {
      try {
        const next = await api<LabelPool>("/transport/labels/pool", {
          query: { city },
        });
        if (live) setPool(next);
      } catch (e) {
        if (live) {
          setError(e instanceof Error ? e.message : "Could not load that city");
        }
      }
    })();
    return () => {
      live = false;
    };
  }, [city]);

  /** Which serials a sheet would cover, before any QR is drawn. */
  const selection = useMemo(() => {
    if (!pool) return [];
    const from = parseInt(start, 10) || 1;
    const n = Math.min(Math.max(parseInt(count, 10) || 1, 1), MAX_PATIENTS);
    return pool.serials
      .filter((s) => (skipUsed ? !s.used : true))
      .filter((s) => serialNumber(s.serial) >= from)
      .slice(0, n);
  }, [pool, start, count, skipUsed]);

  const render = useCallback(async () => {
    setBusy(true);
    setError(null);
    setSheets(null);
    const rows: PatientRow[] = selection.map((s) => ({
      participant: participantId(s.serial),
      taken: new Set(s.takenCodes ?? []),
      tubes: [],
    }));
    const jobs = selection.flatMap((s, row) =>
      tubesFor(s).map((t) => ({ s, t, row })),
    );
    let drawn = 0;
    setProgress({ done: 0, total: jobs.length });
    try {
      for (let i = 0; i < jobs.length; i += DRAW_CHUNK) {
        await Promise.all(
          jobs.slice(i, i + DRAW_CHUNK).map(async ({ s, t, row }) => {
            const code = codeFor(s.serial, t.suffix);
            rows[row].tubes.push({
              participant: rows[row].participant,
              band: t.band,
              code,
              group: t.group,
              column: TUBES.findIndex((x) => x.suffix === t.suffix) + 1,
              // The payload is the code and nothing else — exactly what the
              // rider's scanner compares against its cached pool.
              png: await toDataURL(code, { width: 256, margin: 1 }),
            });
          }),
        );
        drawn = Math.min(i + DRAW_CHUNK, jobs.length);
        setProgress({ done: drawn, total: jobs.length });
        // Let the browser paint the counter before the next chunk.
        await new Promise((r) => setTimeout(r, 0));
      }
      // Promise.all can settle a row's tubes out of order; put them back.
      for (const r of rows) r.tubes.sort((a, b) => a.column - b.column);
      setSheets(rows);
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not draw those labels");
    } finally {
      setBusy(false);
      setProgress(null);
    }
  }, [selection]);

  const remaining = stock?.find((s) => s.cityCode === city)?.remaining ?? 0;

  return (
    <div className="space-y-4">
      {/* A4 landscape for this sheet only. A <style> that exists while the
          page is mounted keeps every other printout portrait. */}
      <style>{PRINT_CSS}</style>
      {error && <ErrorNote message={error} />}

      <Card className="p-4 print:hidden">
        <h2 className="text-sm font-semibold text-ink">Print QR stickers</h2>
        <p className="mt-0.5 mb-3 text-xs text-ink-soft">
          The NGO&apos;s printed labels carry the code as text only. These are
          the same codes as a QR, so a rider can scan the tube instead of typing
          22 characters at the patient&apos;s side. Each one carries a group
          band so the nine tubes can be told apart at a glance.
        </p>

        <div className="mb-3 flex flex-wrap items-center gap-x-5 gap-y-2">
          {(Object.keys(GROUPS) as GroupKey[]).map((g) => (
            <span key={g} className="flex items-center gap-2">
              <span className="w-[76px]">
                <GroupBand group={g} />
              </span>
              <span className="text-xs text-ink-soft">{GROUPS[g].covers}</span>
            </span>
          ))}
        </div>

        <div className="flex flex-wrap items-end gap-3">
          <Field label="City">
            <Select
              value={city}
              onChange={(e) => pickCity(e.target.value)}
              className="w-40"
              // A draw in flight belongs to this city; switching mid-draw
              // would land its stickers under the next one.
              disabled={!stock || busy}
            >
              {(stock ?? []).map((s) => (
                <option key={s.cityCode} value={s.cityCode}>
                  {cityName(s.cityCode)}
                </option>
              ))}
            </Select>
          </Field>
          <Field label="Start at serial">
            <Input
              type="number"
              min="1"
              value={start}
              onChange={(e) => setStart(e.target.value)}
              className="w-32"
            />
          </Field>
          <Field label="Patients">
            <Input
              type="number"
              min="1"
              max={MAX_PATIENTS}
              value={count}
              onChange={(e) => setCount(e.target.value)}
              className="w-28"
            />
          </Field>
          <label className="flex items-center gap-2 pb-2.5 text-sm text-ink-soft">
            <input
              type="checkbox"
              checked={skipUsed}
              onChange={(e) => setSkipUsed(e.target.checked)}
              className="size-4 accent-[var(--accent)]"
            />
            Skip used
          </label>
          <Button
            onClick={() => void render()}
            disabled={busy || !selection.length}
          >
            {busy
              ? `Drawing ${progress?.done ?? 0} / ${progress?.total ?? 0}…`
              : "Generate"}
          </Button>
          <Button
            variant="secondary"
            onClick={() => window.print()}
            disabled={!sheets?.length}
          >
            Print
          </Button>
        </div>

        <p className="mt-3 text-xs text-ink-soft">
          {!pool ? (
            "Loading serials…"
          ) : selection.length === 0 ? (
            <span className="text-red-600">
              No unused serials at or after that number
              {skipUsed ? " — untick “Skip used” to reprint" : ""}.
            </span>
          ) : (
            <>
              {selection.length} patients ·{" "}
              {selection.reduce((n, s) => n + tubesFor(s).length, 0)} stickers · from{" "}
              <span className="font-mono">{selection[0].serial}</span> to{" "}
              <span className="font-mono">
                {selection[selection.length - 1].serial}
              </span>{" "}
              · {remaining} unused left in {cityName(city)}
            </>
          )}
        </p>
      </Card>

      {busy && !sheets ? (
        <div className="flex flex-col items-center gap-2 py-20">
          <Spinner className="size-6 text-accent" />
          {progress && (
            <p className="text-xs text-ink-soft">
              Drawing {progress.done.toLocaleString()} of{" "}
              {progress.total.toLocaleString()} stickers…
            </p>
          )}
        </div>
      ) : (
        sheets && (
          <div className="space-y-3">
            {pages(sheets).map((page, n) => (
              <div
                key={page[0].participant}
                className="sticker-page space-y-2 rounded-xl border border-line bg-surface p-3"
              >
                <p className="text-xs text-ink-soft print:hidden">
                  Page {n + 1}
                </p>
                {page.map((row) => (
                  <div
                    key={row.participant}
                    className="sticker-row grid grid-cols-3 gap-2 sm:grid-cols-6 xl:grid-cols-9"
                  >
                    {row.tubes.map((t) => (
                      <div
                        key={t.code}
                        style={{ "--col": t.column } as React.CSSProperties}
                        className="sticker rounded-lg border border-line bg-white p-2 text-center xl:[grid-column-start:var(--col)] print:rounded-none"
                      >
                        <GroupBand group={t.group} label={t.band} />
                        {/* eslint-disable-next-line @next/next/no-img-element */}
                        <img src={t.png} alt={t.code} className="mt-1 w-full" />
                        {/* One line: a printed sticker is ~30 mm wide, and at
                            11 px the ID broke at its last hyphen. */}
                        <p className="sticker-id mt-1 font-mono text-[10px] leading-tight font-bold tracking-tight whitespace-nowrap text-black">
                          {t.participant}
                        </p>
                        <CodeLine code={t.code} />
                        {/* Screen only: a reprinted sticker must not carry
                            "used" onto the tube it is stuck to. */}
                        {row.taken.has(t.code) && (
                          <p className="mt-0.5 text-[10px] font-medium text-red-600 print:hidden">
                            already used
                          </p>
                        )}
                      </div>
                    ))}
                  </div>
                ))}
              </div>
            ))}
          </div>
        )
      )}
    </div>
  );
}
