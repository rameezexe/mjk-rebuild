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
 * The sheet prints landscape as one continuous grid, nine stickers across, so
 * a patient's nine tubes fill exactly one row.
 */

/**
 * The nine tubes every patient's serial covers, in the order the NGO's own
 * sheet lists them, with its one stool label now four (CHG-1). The suffixes
 * are fixed and shared by all three cities, which is why the pool endpoint can
 * send serials alone and let the codes be rebuilt here — a ninth of the
 * payload.
 */
const TUBES = [
  { suffix: "ST-1", name: "Stool 1", group: "stool" },
  { suffix: "ST-2", name: "Stool 2", group: "stool" },
  { suffix: "ST-3", name: "Stool 3", group: "stool" },
  { suffix: "ST-4", name: "Stool 4", group: "stool" },
  { suffix: "TS1", name: "Tongue Swab 1", group: "swab12" },
  { suffix: "TS2", name: "Tongue Swab 2", group: "swab12" },
  { suffix: "TS3", name: "Tongue Swab 3", group: "swab34" },
  { suffix: "TS4", name: "Tongue Swab 4", group: "swab34" },
  { suffix: "SPUTUM-GA-GL", name: "Sputum / GA / GL", group: "sputum" },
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
 * handles, and which of the two a tube is stays printed underneath in words.
 * The four stool tubes share one mark for the same reason.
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
 * One sticker's group band, drawn as SVG rather than a styled `div`.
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
function GroupBand({ group }: { group: GroupKey }) {
  const { shape, band } = GROUPS[group];
  return (
    <svg
      viewBox="0 0 100 16"
      className="block w-full"
      role="img"
      aria-label={band}
    >
      <rect width="100" height="16" fill="#000" />
      {shape === "circle" && <circle cx="9" cy="8" r="5" fill="#fff" />}
      {shape === "triangle" && (
        <polygon points="9,2.6 14.6,13 3.4,13" fill="#fff" />
      )}
      {shape === "square" && (
        <rect x="4" y="3" width="10" height="10" fill="#fff" />
      )}
      {shape === "diamond" && (
        <polygon points="9,1.8 15.2,8 9,14.2 2.8,8" fill="#fff" />
      )}
      <text
        x="20"
        y="11.9"
        fill="#fff"
        fontSize="8.5"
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
 * Patients per sheet. The NGO prints 500 at a time: 4,500 QR bitmaps, ~125
 * landscape pages. Drawing them is several seconds of main thread, so
 * [render] does it in chunks of [DRAW_CHUNK] and yields between them — the tab
 * stays responsive and shows how far it has got.
 */
const MAX_PATIENTS = 500;

/** Stickers drawn between yields: a few hundred ms of work at most. */
const DRAW_CHUNK = 100;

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
  used: boolean;
  name: string;
  code: string;
  png: string;
  group: GroupKey;
}

export function SeriesPrint() {
  const [stock, setStock] = useState<LabelStock[] | null>(null);
  const [city, setCity] = useState("");
  const [pool, setPool] = useState<LabelPool | null>(null);
  const [start, setStart] = useState("1");
  const [count, setCount] = useState("10");
  const [skipUsed, setSkipUsed] = useState(true);
  const [sheets, setSheets] = useState<Sticker[] | null>(null);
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
    const jobs = selection.flatMap((s) => tubesFor(s).map((t) => ({ s, t })));
    const drawn: Sticker[] = [];
    setProgress({ done: 0, total: jobs.length });
    try {
      for (let i = 0; i < jobs.length; i += DRAW_CHUNK) {
        drawn.push(
          ...(await Promise.all(
            jobs.slice(i, i + DRAW_CHUNK).map(async ({ s, t }) => {
              const code = codeFor(s.serial, t.suffix);
              return {
                participant: participantId(s.serial),
                used: s.used,
                name: t.name,
                code,
                group: t.group,
                // The payload is the code and nothing else — exactly what the
                // rider's scanner compares against its cached pool.
                png: await toDataURL(code, { width: 256, margin: 1 }),
              };
            }),
          )),
        );
        setProgress({ done: drawn.length, total: jobs.length });
        // Let the browser paint the counter before the next chunk.
        await new Promise((r) => setTimeout(r, 0));
      }
      setSheets(drawn);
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
      {/* Landscape for this sheet only. A <style> that exists while the page
          is mounted keeps every other printout portrait. */}
      <style>{"@media print { @page { size: landscape; } }"}</style>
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
          <div className="print-pad grid grid-cols-3 gap-2 rounded-xl border border-line bg-surface p-3 sm:grid-cols-6 xl:grid-cols-9 print:grid-cols-9 print:rounded-none print:border-0 print:bg-white">
            {sheets.map((t) => (
              <div
                key={t.code}
                className="rounded-lg border border-line bg-white p-2 text-center print:break-inside-avoid print:rounded-none"
              >
                <GroupBand group={t.group} />
                {/* eslint-disable-next-line @next/next/no-img-element */}
                <img src={t.png} alt={t.code} className="mt-1 w-full" />
                {/* One line: a printed sticker's text is ~24 mm (~90 px) wide,
                    and at 11 px the ID broke at its last hyphen. */}
                <p className="mt-1 font-mono text-[10px] leading-tight font-bold tracking-tight whitespace-nowrap text-black">
                  {t.participant}
                </p>
                <p className="mt-0.5 text-[10px] leading-tight text-neutral-600">
                  {t.name}
                </p>
                <p className="font-mono text-[9px] leading-tight break-all text-black">
                  {t.code}
                </p>
                {/* Screen only: a reprinted sticker must not carry "used"
                    onto the tube it is stuck to. */}
                {t.used && (
                  <p className="mt-0.5 text-[10px] font-medium text-red-600 print:hidden">
                    already used
                  </p>
                )}
              </div>
            ))}
          </div>
        )
      )}
    </div>
  );
}
