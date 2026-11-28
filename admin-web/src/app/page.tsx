"use client";

import { useCallback, useEffect, useState, type ReactNode } from "react";
import { AppShell, PageHeader } from "@/components/shell";
import { Button, Card, ErrorNote, Field, Input, Modal, Spinner } from "@/components/ui";
import { CityBar, SpecimenStacked, TrendBars } from "@/components/dashboard-charts";
import { api } from "@/lib/api";
import { mapsLink } from "@/lib/coords";
import type { DashboardReport, PatientRow } from "@/lib/types";

/* ----------------------------------------------------------------- CSV */

type Cell = string | number;

/** Wraps a CSV cell only when it needs it (commas, quotes, newlines). */
function csvCell(value: Cell): string {
  const s = String(value ?? "");
  return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
}

function downloadCsv(matrix: Cell[][], base: string, suffix: string) {
  // The BOM tells Excel the file is UTF-8; without it "—" and "–" open as
  // "â€”". CRLF is what Excel itself writes.
  const csv =
    "\uFEFF" + matrix.map((row) => row.map(csvCell).join(",")).join("\r\n");
  const url = URL.createObjectURL(
    new Blob([csv], { type: "text/csv;charset=utf-8;" }),
  );
  const a = document.createElement("a");
  a.href = url;
  a.download = `${base}-${suffix}.csv`;
  a.click();
  URL.revokeObjectURL(url);
}

/**
 * Timestamps in the sheet are Indian time, always.
 *
 * The API sends UTC. Showing a date alone hid that, but the NGO asked for the
 * time too, and a cold-chain handover logged 5.5 hours early is worse than no
 * time at all. Written as YYYY-MM-DD HH:MM so it sorts as text in Excel.
 */
function istStamp(iso: string | null): string {
  if (!iso) return "";
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "";
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone: "Asia/Kolkata",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    hour12: false,
  }).formatToParts(d);
  const get = (t: string) => parts.find((p) => p.type === t)?.value ?? "";
  return `${get("year")}-${get("month")}-${get("day")} ${get("hour")}:${get("minute")}`;
}

/* -------------------------------------------------- per-sheet CSV builders */

function cityCsv(r: DashboardReport): Cell[][] {
  const head = ["City", "Collected", "New participants", "Follow ups", "Submitted", ...r.specimens.map((s) => s.label)];
  const body = r.cityRows.map((row) => [
    row.city,
    row.collected,
    row.newParticipants,
    row.followUps,
    row.submitted,
    ...r.specimens.map((s) => row.specimens[s.key] ?? 0),
  ]);
  const total: Cell[] = [
    "Total",
    r.cityRows.reduce((n, x) => n + x.collected, 0),
    r.cityRows.reduce((n, x) => n + x.newParticipants, 0),
    r.cityRows.reduce((n, x) => n + x.followUps, 0),
    r.cityRows.reduce((n, x) => n + x.submitted, 0),
    ...r.specimens.map((s) => r.cityRows.reduce((n, x) => n + (x.specimens[s.key] ?? 0), 0)),
  ];
  return [head, ...body, total];
}

function districtCsv(r: DashboardReport): Cell[][] {
  const head = ["City", "District", "Collected", "New participants", "Follow ups", "Submitted", ...r.specimens.map((s) => s.label)];
  const body = r.districtRows.map((row) => [
    row.city,
    row.district,
    row.collected,
    row.newParticipants,
    row.followUps,
    row.submitted,
    ...r.specimens.map((s) => row.specimens[s.key] ?? 0),
  ]);
  return [head, ...body];
}

function labCsv(r: DashboardReport): Cell[][] {
  const head = ["IRL lab", "City", "Collected", "New participants", "Follow ups", "Submitted"];
  const body = r.labRows.map((row) => [row.lab, row.city, row.collected, row.newParticipants, row.followUps, row.submitted]);
  return [head, ...body];
}

const anyOtherSex = (d: DashboardReport["demographics"]) =>
  d.ageSex.some((a) => a.other > 0);

function demographicsCsv(r: DashboardReport): Cell[][] {
  const d = r.demographics;
  return [
    // "Other" only when someone is recorded as it, so no real data is hidden.
    ["Age band", "Male", "Female", ...(anyOtherSex(d) ? ["Other"] : [])],
    ...d.ageSex.map((a) => [a.band, a.male, a.female, ...(anyOtherSex(d) ? [a.other] : [])]),
    [],
    ["Patient type", "Count"],
    ["Public", d.patientType.PUBLIC],
    ["Private", d.patientType.PRIVATE],
    ["Unknown", d.patientType.unknown],
    [],
    ["Test for", "Count"],
    ["Diagnosis", d.testFor.DIAGNOSIS],
    ["Treatment", d.testFor.TREATMENT],
    ["Unknown", d.testFor.unknown],
  ];
}

const hoursCell = (h: number | null): Cell => h ?? "";

function transportCsv(r: DashboardReport): Cell[][] {
  const t = r.transport;
  return [
    ["City", "Trips timed", "Avg hours", "Median hours", "Temp readings", "Avg temp (°C)"],
    ...t.cities.map((c) => [c.city, c.trips, hoursCell(c.avgHours), hoursCell(c.medianHours), c.readings, c.avgTempC ?? ""]),
    ["All cities", t.overall.trips, hoursCell(t.overall.avgHours), hoursCell(t.overall.medianHours), t.overall.readings, t.overall.avgTempC ?? ""],
    [],
    ["City", "Pickup site", "Trips timed", "Avg hours", "Median hours"],
    ...t.sites.map((s) => [s.city, s.site, s.trips, hoursCell(s.avgHours), hoursCell(s.medianHours)]),
  ];
}

/** "4.5 h", or a dash when nothing was timed. */
const hours = (h: number | null) => (h == null ? "—" : `${h} h`);
const celsius = (c: number | null) => (c == null ? "—" : `${c} °C`);

function ageLabel(y: number | null, m: number | null): string {
  const parts: string[] = [];
  if (y != null && y > 0) parts.push(`${y}y`);
  if (m != null && m > 0) parts.push(`${m}m`);
  if (parts.length === 0 && (y === 0 || m === 0)) return "0m";
  return parts.join(" ");
}

/** Trip 1 is the first visit; every later trip is a follow up. */
function visitLabel(trip: number): string {
  return trip === 1 ? "First visit" : `Follow up ${trip - 1}`;
}

function statusLabel(s: string): string {
  return s === "COLLECTED" ? "Collected" : "Submitted to lab";
}

/**
 * Where the sample was picked up.
 *
 * A hospital has a name. A patient's house has none — it is not in the facility
 * list and no address is captured anywhere — so these rows used to export blank.
 * The rider's collection fix is the only record of the place, so house pickups
 * become a map link instead.
 */
function pickupLabel(p: PatientRow): string {
  if (p.pickupKind === "HOUSE") {
    const { collectLatitude: lat, collectLongitude: lng } = p;
    if (lat != null && lng != null) {
      return `Patient's house — ${mapsLink(lat, lng)}`;
    }
    return "Patient's house";
  }
  return p.pickup ?? "";
}

function patientsCsv(r: DashboardReport): Cell[][] {
  const specLabel = new Map(r.specimens.map((s) => [s.key, s.label]));
  // Same host the admin is already signed in to, so the link works in dev too.
  const origin = typeof window === "undefined" ? "" : window.location.origin;
  const head = [
    "Sr No",
    "QR code",
    "Sample code",
    "Specimen",
    "Visit",
    "Participant name",
    "Nikshay ID",
    "Project ID",
    "City",
    "District",
    "Sex",
    "Age",
    "Type",
    // No "Test for": the NGO does not fill it in, so every cell was empty.
    // The field still feeds the dashboard's Test for breakdown.
    "Status",
    "Collected on",
    "Submitted to IRL date & time",
    "MJK Staff",
    "IRL lab",
    "Pickup",
    "Collection temp (°C)",
    "Lab temp (°C)",
    "All the documents",
  ];
  const body = r.patients.map((p, i) => {
    const spec =
      p.specimen === "OTHER" && p.specimenOther
        ? `Other (${p.specimenOther})`
        : (specLabel.get(p.specimen) ?? p.specimen);
    return [
      i + 1,
      p.qrCode,
      p.tube ?? "",
      spec,
      visitLabel(p.trip),
      p.patientName ?? "",
      p.nikshayId ?? "",
      p.projectId ?? "",
      p.city ?? "",
      p.district ?? "",
      p.sex ?? "",
      ageLabel(p.ageYears, p.ageMonths),
      p.patientType ?? "",
      statusLabel(p.status),
      istStamp(p.collectedOn),
      istStamp(p.submittedOn),
      p.courier ?? "",
      p.lab ?? "",
      pickupLabel(p),
      p.collectTempC ?? "",
      p.labTempC ?? "",
      `${origin}/transport?q=${encodeURIComponent(p.qrCode)}`,
    ];
  });
  return [head, ...body];
}

/* --------------------------------------------------------------- layout */

/** A report sheet: a titled card with its own Export button. */
function Section({
  title,
  subtitle,
  onExport,
  children,
}: {
  title: string;
  subtitle?: string;
  onExport: () => void;
  children: ReactNode;
}) {
  return (
    <Card className="overflow-hidden p-0">
      <div className="flex items-center justify-between gap-2 border-b border-line px-4 py-3">
        <div>
          <h2 className="font-medium text-ink">{title}</h2>
          {subtitle && <p className="text-xs text-ink-soft">{subtitle}</p>}
        </div>
        <Button variant="secondary" size="sm" onClick={onExport}>
          Export CSV
        </Button>
      </div>
      {children}
    </Card>
  );
}

const TH = "px-4 py-2.5 text-right text-xs font-semibold uppercase tracking-wide text-ink-soft";
const TD = "px-4 py-2.5 text-right tabular-nums text-ink";

function DashboardContent() {
  const [data, setData] = useState<DashboardReport | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [from, setFrom] = useState("");
  const [to, setTo] = useState("");
  const [pending, setPending] = useState<{
    base: string;
    build: (r: DashboardReport) => Cell[][];
  } | null>(null);
  const [exporting, setExporting] = useState(false);

  const dateFiltered = from !== "" || to !== "";

  const load = useCallback(() => {
    api<DashboardReport>("/transport/dashboard", { query: { from, to } })
      .then((d) => {
        setData(d);
        setError(null);
      })
      .catch((err) => setError(err instanceof Error ? err.message : "Could not load"))
      .finally(() => setLoading(false));
  }, [from, to]);

  useEffect(load, [load]);

  const rangeSuffix = () => {
    if (from && to) return from === to ? from : `${from}_to_${to}`;
    if (from) return `from-${from}`;
    if (to) return `until-${to}`;
    return new Date().toISOString().slice(0, 10);
  };

  // Export one sheet. With a date filter on, ask range-vs-everything first.
  function requestExport(base: string, build: (r: DashboardReport) => Cell[][]) {
    if (!data) return;
    if (dateFiltered) setPending({ base, build });
    else downloadCsv(build(data), base, rangeSuffix());
  }

  function exportRange() {
    if (data && pending) downloadCsv(pending.build(data), pending.base, rangeSuffix());
    setPending(null);
  }

  async function exportAll() {
    if (!pending) return;
    setExporting(true);
    try {
      const all = await api<DashboardReport>("/transport/dashboard");
      downloadCsv(pending.build(all), pending.base, new Date().toISOString().slice(0, 10));
      setPending(null);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not export");
    } finally {
      setExporting(false);
    }
  }

  const specimens = data?.specimens ?? [];

  return (
    <>
      <PageHeader
        title="Sample and Specimen Analytical Dashboard"
        description="Sample collection data has been analysed across four dimensions — City, District, Lab and Patient — with charts for each. Collected counts every visit: a participant's first visit plus each follow up. Note: one person can give multiple samples with different specimens, hence specimen columns overlap and do not sum to Total Collected."
      />

      {error && <ErrorNote message={error} />}

      <Card className="mb-4 p-3">
        <div className="flex flex-wrap items-end gap-3">
          <Field label="From">
            <Input type="date" value={from} max={to || undefined} onChange={(e) => setFrom(e.target.value)} />
          </Field>
          <Field label="To">
            <Input type="date" value={to} min={from || undefined} onChange={(e) => setTo(e.target.value)} />
          </Field>
          {dateFiltered && (
            <Button variant="ghost" onClick={() => { setFrom(""); setTo(""); }}>
              Clear
            </Button>
          )}
          <p className="ml-auto self-center text-xs text-ink-soft">
            {dateFiltered
              ? "All sheets scoped to the selected collection-date range."
              : "Showing all samples. Pick a date range to scope every sheet."}
          </p>
        </div>
      </Card>

      {loading || !data ? (
        <div className="flex justify-center py-20">
          <Spinner className="size-6 text-accent" />
        </div>
      ) : (
        <div className="space-y-4">
          {/* -------------------------------------------- today's status */}
          <Card className="p-4">
            <h2 className="font-medium text-ink">Today&apos;s status: samples collected and submitted</h2>
            <p className="mb-3 text-xs text-ink-soft">
              Status of samples collected and submitted today ({data.today.date}) is presented below. Not affected by the date range.
            </p>
            <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
              {data.today.rows.map((c) => (
                <div key={c.city} className="rounded-lg border border-line bg-surface-soft p-3">
                  <p className="text-xs font-semibold uppercase tracking-wide text-ink-soft">{c.city}</p>
                  <div className="mt-2 flex gap-6">
                    <div>
                      <p className="text-2xl font-semibold tabular-nums text-ink">{c.collected}</p>
                      <p className="text-xs text-ink-soft">Collected</p>
                    </div>
                    <div>
                      <p className="text-2xl font-semibold tabular-nums text-ink">{c.submitted}</p>
                      <p className="text-xs text-ink-soft">Submitted</p>
                    </div>
                  </div>
                </div>
              ))}
            </div>
          </Card>

          {/* ---------------------------------------------------- charts */}
          <div className="grid gap-4 lg:grid-cols-2">
            <Card className="p-4">
              <h2 className="mb-3 font-medium text-ink">Number of participants and follow ups</h2>
              <CityBar rows={data.cityRows} />
            </Card>
            <Card className="p-4">
              <h2 className="mb-3 font-medium text-ink">Specimen count citywise</h2>
              <SpecimenStacked rows={data.cityRows} specimens={specimens} />
            </Card>
            <Card className="p-4 lg:col-span-2">
              <h2 className="mb-3 font-medium text-ink">Daily trend</h2>
              <TrendBars points={data.trend} />
            </Card>
          </div>

          {/* --------------------------------------------- sheet: city */}
          <Section
            title="City-wise"
            subtitle="Trips collected (new participants + follow ups), submitted to lab, and tubes per specimen."
            onExport={() => requestExport("samples-by-city", cityCsv)}
          >
            <div className="overflow-x-auto">
              <table className="w-full border-collapse text-sm">
                <thead>
                  <tr className="border-b border-line bg-surface-soft">
                    <th className={`${TH} text-left`}>City</th>
                    <th className={TH}>Collected</th>
                    <th className={TH}>New participants</th>
                    <th className={TH}>Follow ups</th>
                    <th className={TH}>Submitted</th>
                    {specimens.map((s) => (
                      <th key={s.key} className={TH}>{s.label}</th>
                    ))}
                  </tr>
                </thead>
                <tbody>
                  {data.cityRows.map((r) => (
                    <tr key={r.city} className="border-b border-line/60 last:border-0">
                      <th className="px-4 py-2.5 text-left font-medium text-ink">{r.city}</th>
                      <td className={TD}>{r.collected}</td>
                      <td className={`${TD} text-ink-soft`}>{r.newParticipants}</td>
                      <td className={`${TD} text-ink-soft`}>{r.followUps}</td>
                      <td className={TD}>{r.submitted}</td>
                      {specimens.map((s) => (
                        <td key={s.key} className={`${TD} text-ink-soft`}>{r.specimens[s.key] ?? 0}</td>
                      ))}
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </Section>

          {/* ----------------------------------- sheet: city + district */}
          <Section
            title="City & district-wise"
            subtitle="Each district broken out under its city."
            onExport={() => requestExport("samples-by-district", districtCsv)}
          >
            <div className="overflow-x-auto">
              <table className="w-full border-collapse text-sm">
                <thead>
                  <tr className="border-b border-line bg-surface-soft">
                    <th className={`${TH} text-left`}>City</th>
                    <th className={`${TH} text-left`}>District</th>
                    <th className={TH}>Collected</th>
                    <th className={TH}>New participants</th>
                    <th className={TH}>Follow ups</th>
                    <th className={TH}>Submitted</th>
                    {specimens.map((s) => (
                      <th key={s.key} className={TH}>{s.label}</th>
                    ))}
                  </tr>
                </thead>
                <tbody>
                  {data.districtRows.length === 0 ? (
                    <tr>
                      <td colSpan={6 + specimens.length} className="px-4 py-6 text-center text-ink-soft">
                        No samples in range.
                      </td>
                    </tr>
                  ) : (
                    data.districtRows.map((r) => (
                      <tr key={`${r.city}/${r.district}`} className="border-b border-line/60 last:border-0">
                        <td className="px-4 py-2.5 text-left text-ink">{r.city}</td>
                        <td className="px-4 py-2.5 text-left font-medium text-ink">{r.district}</td>
                        <td className={TD}>{r.collected}</td>
                        <td className={`${TD} text-ink-soft`}>{r.newParticipants}</td>
                        <td className={`${TD} text-ink-soft`}>{r.followUps}</td>
                        <td className={TD}>{r.submitted}</td>
                        {specimens.map((s) => (
                          <td key={s.key} className={`${TD} text-ink-soft`}>{r.specimens[s.key] ?? 0}</td>
                        ))}
                      </tr>
                    ))
                  )}
                </tbody>
              </table>
            </div>
          </Section>

          {/* -------------------------------------------- sheet: IRL lab */}
          <Section
            title="IRL lab-wise"
            subtitle="Samples routed to each IRL lab."
            onExport={() => requestExport("samples-by-lab", labCsv)}
          >
            <div className="overflow-x-auto">
              <table className="w-full border-collapse text-sm">
                <thead>
                  <tr className="border-b border-line bg-surface-soft">
                    <th className={`${TH} text-left`}>IRL lab</th>
                    <th className={`${TH} text-left`}>City</th>
                    <th className={TH}>Collected</th>
                    <th className={TH}>New participants</th>
                    <th className={TH}>Follow ups</th>
                    <th className={TH}>Submitted</th>
                  </tr>
                </thead>
                <tbody>
                  {data.labRows.length === 0 ? (
                    <tr>
                      <td colSpan={6} className="px-4 py-6 text-center text-ink-soft">
                        No samples routed to a lab yet.
                      </td>
                    </tr>
                  ) : (
                    data.labRows.map((r) => (
                      <tr key={r.lab} className="border-b border-line/60 last:border-0">
                        <td className="px-4 py-2.5 text-left font-medium text-ink">{r.lab}</td>
                        <td className="px-4 py-2.5 text-left text-ink-soft">{r.city}</td>
                        <td className={TD}>{r.collected}</td>
                        <td className={`${TD} text-ink-soft`}>{r.newParticipants}</td>
                        <td className={`${TD} text-ink-soft`}>{r.followUps}</td>
                        <td className={TD}>{r.submitted}</td>
                      </tr>
                    ))
                  )}
                </tbody>
              </table>
            </div>
          </Section>

          {/* ------------------------------------------- sheet: transport */}
          <Section
            title="Collection to lab: time and temperature"
            subtitle={`Hours from collection to lab submission, for trips with both recorded, and the average box temperature logged at pickup and at the lab.${
              data.transport.excluded
                ? ` ${data.transport.excluded} trip(s) left out: lab time before collection or more than a week after.`
                : ""
            }`}
            onExport={() => requestExport("collection-to-lab", transportCsv)}
          >
            <div className="overflow-x-auto">
              <table className="w-full border-collapse text-sm">
                <thead>
                  <tr className="border-b border-line bg-surface-soft">
                    <th className={`${TH} text-left`}>City</th>
                    <th className={TH}>Trips timed</th>
                    <th className={TH}>Avg time</th>
                    <th className={TH}>Median time</th>
                    <th className={TH}>Avg temp</th>
                    <th className={TH}>Readings</th>
                  </tr>
                </thead>
                <tbody>
                  {[...data.transport.cities, { city: "All cities", ...data.transport.overall }].map((c) => (
                    <tr key={c.city} className="border-b border-line/60 last:border-0">
                      <th className="px-4 py-2.5 text-left font-medium text-ink">{c.city}</th>
                      <td className={`${TD} text-ink-soft`}>{c.trips}</td>
                      <td className={TD}>{hours(c.avgHours)}</td>
                      <td className={`${TD} text-ink-soft`}>{hours(c.medianHours)}</td>
                      <td className={TD}>{celsius(c.avgTempC)}</td>
                      <td className={`${TD} text-ink-soft`}>{c.readings}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            <div className="overflow-x-auto border-t border-line">
              <p className="px-4 pt-3 text-xs font-semibold uppercase tracking-wide text-ink-soft">Site-wise</p>
              <table className="w-full border-collapse text-sm">
                <thead>
                  <tr className="border-b border-line">
                    <th className={`${TH} text-left`}>City</th>
                    <th className={`${TH} text-left`}>Pickup site</th>
                    <th className={TH}>Trips timed</th>
                    <th className={TH}>Avg time</th>
                    <th className={TH}>Median time</th>
                  </tr>
                </thead>
                <tbody>
                  {data.transport.sites.length === 0 ? (
                    <tr>
                      <td colSpan={5} className="px-4 py-6 text-center text-ink-soft">
                        No trips in range have reached the lab yet.
                      </td>
                    </tr>
                  ) : (
                    data.transport.sites.map((s) => (
                      <tr key={`${s.city}/${s.site}`} className="border-b border-line/60 last:border-0">
                        <td className="px-4 py-2.5 text-left text-ink-soft">{s.city}</td>
                        <td className="px-4 py-2.5 text-left font-medium text-ink">{s.site}</td>
                        <td className={`${TD} text-ink-soft`}>{s.trips}</td>
                        <td className={TD}>{hours(s.avgHours)}</td>
                        <td className={`${TD} text-ink-soft`}>{hours(s.medianHours)}</td>
                      </tr>
                    ))
                  )}
                </tbody>
              </table>
            </div>
          </Section>

          {/* ---------------------------------------- sheet: demographics */}
          <Section
            title="Demographics"
            subtitle="Age × sex, and public/private & diagnosis/treatment splits."
            onExport={() => requestExport("demographics", demographicsCsv)}
          >
            <div className="grid gap-4 p-4 md:grid-cols-2">
              <div>
                <p className="mb-2 text-xs font-semibold uppercase tracking-wide text-ink-soft">Age × sex</p>
                <table className="w-full border-collapse text-sm">
                  <thead>
                    <tr className="border-b border-line text-xs text-ink-soft">
                      <th className="py-1.5 text-left font-medium">Age band</th>
                      <th className="py-1.5 text-right font-medium">Male</th>
                      <th className="py-1.5 text-right font-medium">Female</th>
                      {anyOtherSex(data.demographics) && (
                        <th className="py-1.5 text-right font-medium">Other</th>
                      )}
                    </tr>
                  </thead>
                  <tbody>
                    {data.demographics.ageSex.length === 0 ? (
                      <tr><td colSpan={4} className="py-3 text-center text-ink-soft">No data.</td></tr>
                    ) : (
                      data.demographics.ageSex.map((a) => (
                        <tr key={a.band} className="border-b border-line/50 last:border-0">
                          <td className="py-1.5 text-left text-ink">{a.band}</td>
                          <td className="py-1.5 text-right tabular-nums text-ink">{a.male}</td>
                          <td className="py-1.5 text-right tabular-nums text-ink">{a.female}</td>
                          {anyOtherSex(data.demographics) && (
                            <td className="py-1.5 text-right tabular-nums text-ink">{a.other}</td>
                          )}
                        </tr>
                      ))
                    )}
                  </tbody>
                </table>
              </div>
              <div className="space-y-4">
                <div>
                  <p className="mb-2 text-xs font-semibold uppercase tracking-wide text-ink-soft">Patient type</p>
                  <div className="flex gap-4 text-sm text-ink">
                    <span>Public <b className="tabular-nums">{data.demographics.patientType.PUBLIC}</b></span>
                    <span>Private <b className="tabular-nums">{data.demographics.patientType.PRIVATE}</b></span>
                    <span className="text-ink-soft">Unknown <b className="tabular-nums">{data.demographics.patientType.unknown}</b></span>
                  </div>
                </div>
                <div>
                  <p className="mb-2 text-xs font-semibold uppercase tracking-wide text-ink-soft">Test for</p>
                  <div className="flex gap-4 text-sm text-ink">
                    <span>Diagnosis <b className="tabular-nums">{data.demographics.testFor.DIAGNOSIS}</b></span>
                    <span>Treatment <b className="tabular-nums">{data.demographics.testFor.TREATMENT}</b></span>
                    <span className="text-ink-soft">Unknown <b className="tabular-nums">{data.demographics.testFor.unknown}</b></span>
                  </div>
                </div>
              </div>
            </div>
          </Section>

          {/* --------------------------------------------- sheet: patients */}
          <Section
            title={`Patientwise data (${data.patients.length} samples)`}
            subtitle="Note: data is shown as one row per scanned sample. A patient with 6 samples scanned will appear in 6 rows. Please use Export for the full detail."
            onExport={() => requestExport("patients", patientsCsv)}
          >
            <div className="max-h-[28rem] overflow-auto">
              <table className="w-full border-collapse text-sm">
                <thead className="sticky top-0 bg-surface-soft">
                  <tr className="border-b border-line text-xs text-ink-soft">
                    <th className="px-3 py-2 text-left font-semibold">Sample QR Code</th>
                    <th className="px-3 py-2 text-left font-semibold">Visit</th>
                    <th className="px-3 py-2 text-left font-semibold">Participant name</th>
                    <th className="px-3 py-2 text-left font-semibold">City</th>
                    <th className="px-3 py-2 text-left font-semibold">District</th>
                    <th className="px-3 py-2 text-left font-semibold">Age/Sex</th>
                    <th className="px-3 py-2 text-left font-semibold">Sample code</th>
                    <th className="px-3 py-2 text-left font-semibold">Specimen</th>
                    <th className="px-3 py-2 text-left font-semibold">Status</th>
                    <th className="px-3 py-2 text-left font-semibold">Collected</th>
                    <th className="px-3 py-2 text-left font-semibold">Lab</th>
                  </tr>
                </thead>
                <tbody>
                  {data.patients.length === 0 ? (
                    <tr><td colSpan={11} className="px-3 py-6 text-center text-ink-soft">No samples in range.</td></tr>
                  ) : (
                    data.patients.map((p) => (
                      <tr key={`${p.qrCode}#${p.trip}#${p.tube ?? p.specimen}`} className="border-b border-line/50 last:border-0">
                        <td className="px-3 py-2 font-mono text-xs text-ink-soft">{p.qrCode}</td>
                        <td className="whitespace-nowrap px-3 py-2 text-ink-soft">{visitLabel(p.trip)}</td>
                        <td className="px-3 py-2 text-ink">{p.patientName ?? "—"}</td>
                        <td className="px-3 py-2 text-ink-soft">{p.city ?? "—"}</td>
                        <td className="px-3 py-2 text-ink-soft">{p.district ?? "—"}</td>
                        <td className="px-3 py-2 text-ink-soft">
                          {[ageLabel(p.ageYears, p.ageMonths), p.sex].filter(Boolean).join(" · ") || "—"}
                        </td>
                        <td className="px-3 py-2 font-mono text-xs text-ink-soft">{p.tube ?? "—"}</td>
                        <td className="px-3 py-2 text-ink-soft">
                          {specimens.find((s) => s.key === p.specimen)?.label ?? p.specimen}
                        </td>
                        <td className="px-3 py-2 text-ink-soft">{statusLabel(p.status)}</td>
                        <td className="px-3 py-2 text-ink-soft">{istStamp(p.collectedOn).slice(0, 10)}</td>
                        <td className="px-3 py-2 text-ink-soft">{p.lab ?? "—"}</td>
                      </tr>
                    ))
                  )}
                </tbody>
              </table>
            </div>
          </Section>
        </div>
      )}

      <Modal open={pending !== null} onClose={() => setPending(null)} title="Export CSV">
        <div className="space-y-4">
          <p className="text-sm text-ink-soft">
            You have a date range selected
            {from && to ? ` (${from} → ${to})` : from ? ` (from ${from})` : ` (until ${to})`}.
            Export just that range, or every sample?
          </p>
          <div className="flex flex-wrap justify-end gap-2">
            <Button variant="secondary" onClick={exportAll} loading={exporting}>
              Export everything
            </Button>
            <Button onClick={exportRange} disabled={exporting}>
              Export selected range
            </Button>
          </div>
        </div>
      </Modal>
    </>
  );
}

export default function HomePage() {
  return (
    <AppShell>
      <DashboardContent />
    </AppShell>
  );
}
