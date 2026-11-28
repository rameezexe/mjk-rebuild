"use client";

import type { CityRow, DashboardSpecimen, TrendPoint } from "@/lib/types";

/**
 * Distinct series colours, reused across the specimen chart + legends. One per
 * specimen column -- ten since CHG-1's four stool tubes -- because the chart
 * wraps with `%` and a repeat would make two specimens read as one.
 */
export const PALETTE = [
  "#2563eb",
  "#16a34a",
  "#f59e0b",
  "#db2777",
  "#7c3aed",
  "#0891b2",
  "#64748b",
  "#dc2626",
  "#92400e",
  "#a3e635",
];

/** Horizontal bars of trips collected per city: first visits, then follow ups. */
export function CityBar({ rows }: { rows: CityRow[] }) {
  if (rows.every((r) => r.collected === 0)) {
    return <p className="text-xs text-ink-faint">No samples in range.</p>;
  }
  const max = Math.max(1, ...rows.map((r) => r.collected));
  return (
    <div className="space-y-2">
      <div className="flex gap-4 text-xs text-ink-soft">
        <span className="flex items-center gap-1">
          <span className="size-3 rounded-sm bg-accent" />
          New participants
        </span>
        <span className="flex items-center gap-1">
          <span className="size-3 rounded-sm bg-accent/45" />
          Follow ups
        </span>
      </div>
      {rows.map((r) => (
        <div key={r.city} className="flex items-center gap-2 text-xs">
          <span className="w-20 shrink-0 truncate text-ink-soft">{r.city}</span>
          <div
            className="flex h-6 flex-1 overflow-hidden rounded bg-muted text-[10px] font-semibold tabular-nums"
            title={`${r.city}: ${r.newParticipants} new participants + ${r.followUps} follow ups`}
          >
            <div
              className="flex h-full items-center justify-center overflow-hidden bg-accent text-on-accent"
              style={{ width: `${(r.newParticipants / max) * 100}%` }}
            >
              {/* Too thin a sliver to fit a number: the tooltip has it. */}
              {r.newParticipants / max >= 0.03 && r.newParticipants}
            </div>
            <div
              className="flex h-full items-center justify-center overflow-hidden bg-accent/45 text-ink"
              style={{ width: `${(r.followUps / max) * 100}%` }}
            >
              {r.followUps / max >= 0.03 && r.followUps}
            </div>
          </div>
          <span className="w-8 text-right tabular-nums text-ink">
            {r.collected}
          </span>
        </div>
      ))}
    </div>
  );
}

/** Dark or light text, whichever reads on a given palette colour. */
function inkOn(hex: string) {
  const n = parseInt(hex.slice(1), 16);
  const lum =
    (0.299 * ((n >> 16) & 255) + 0.587 * ((n >> 8) & 255) + 0.114 * (n & 255)) /
    255;
  return lum > 0.6 ? "#0f172a" : "#ffffff";
}

/** Stacked bar per city showing the specimen breakdown. */
export function SpecimenStacked({
  rows,
  specimens,
}: {
  rows: CityRow[];
  specimens: DashboardSpecimen[];
}) {
  const anything = rows.some((r) =>
    specimens.some((s) => (r.specimens[s.key] ?? 0) > 0),
  );
  if (!anything) {
    return <p className="text-xs text-ink-faint">No specimens in range.</p>;
  }
  return (
    <div className="space-y-3">
      <div className="flex flex-wrap gap-x-3 gap-y-1 text-xs text-ink-soft">
        {specimens.map((s, i) => (
          <span key={s.key} className="flex items-center gap-1">
            <span
              className="size-3 rounded-sm"
              style={{ background: PALETTE[i % PALETTE.length] }}
            />
            {s.label}
          </span>
        ))}
      </div>
      {rows.map((r) => {
        const total =
          specimens.reduce((n, s) => n + (r.specimens[s.key] ?? 0), 0) || 1;
        return (
          <div key={r.city} className="space-y-1">
            <div className="flex justify-between text-xs text-ink-soft">
              <span className="truncate">{r.city}</span>
            </div>
            <div className="flex h-6 w-full overflow-hidden rounded bg-muted">
              {specimens.map((s, i) => {
                const v = r.specimens[s.key] ?? 0;
                if (!v) return null;
                const colour = PALETTE[i % PALETTE.length];
                const share = v / total;
                return (
                  <div
                    key={s.key}
                    title={`${s.label}: ${v} (${Math.round(share * 100)}%)`}
                    className="flex items-center justify-center overflow-hidden text-[10px] font-semibold tabular-nums"
                    style={{
                      width: `${share * 100}%`,
                      background: colour,
                      color: inkOn(colour),
                    }}
                  >
                    {/* Too thin a sliver to fit a number: the tooltip has it. */}
                    {share >= 0.03 && v}
                  </div>
                );
              })}
            </div>
          </div>
        );
      })}
    </div>
  );
}

/** "2026-11-13" -> "13 Nov". */
function shortDay(iso: string) {
  const [y, m, d] = iso.split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, d)).toLocaleDateString("en-GB", {
    day: "numeric",
    month: "short",
    timeZone: "UTC",
  });
}

/**
 * Trips collected and submitted per day, as paired bars. A trip is collected
 * on its collect day and submitted on the day it reached the lab.
 */
export function TrendBars({ points }: { points: TrendPoint[] }) {
  if (points.length === 0) {
    return <p className="text-xs text-ink-faint">No samples in range.</p>;
  }
  const w = 640;
  const h = 200;
  const padX = 28;
  const top = 16;
  const bottom = 24;
  const max = Math.max(1, ...points.map((p) => Math.max(p.collected, p.submitted)));
  const slot = (w - 2 * padX) / points.length;
  const bar = Math.min(14, slot * 0.36);
  const y = (v: number) => h - bottom - (v / max) * (h - top - bottom);
  // Numbers over the bars only while they have room; the tooltip always has them.
  const showValues = slot >= 18;
  // Enough date labels to read the axis without them colliding.
  const every = Math.max(1, Math.ceil(points.length / 10));
  const series = [
    { key: "collected" as const, label: "Collected", colour: PALETTE[0] },
    { key: "submitted" as const, label: "Submitted", colour: PALETTE[1] },
  ];

  return (
    <div>
      <div className="mb-2 flex gap-4 text-xs text-ink-soft">
        {series.map((s) => (
          <span key={s.key} className="flex items-center gap-1">
            <span className="size-3 rounded-sm" style={{ background: s.colour }} />
            {s.label}
          </span>
        ))}
      </div>
      <svg viewBox={`0 0 ${w} ${h}`} className="w-full" role="img" aria-label="Daily collected and submitted trips">
        <line x1={padX} y1={y(0)} x2={w - padX} y2={y(0)} stroke="currentColor" className="text-line" />
        <line x1={padX} y1={y(max)} x2={w - padX} y2={y(max)} stroke="currentColor" className="text-line/50" strokeDasharray="4 4" />
        <text x={padX - 6} y={y(max) + 4} textAnchor="end" className="fill-ink-faint text-[10px]">{max}</text>
        <text x={padX - 6} y={y(0) + 4} textAnchor="end" className="fill-ink-faint text-[10px]">0</text>
        {points.map((p, i) => {
          const mid = padX + slot * (i + 0.5);
          return (
            <g key={p.date}>
              <title>{`${shortDay(p.date)}: ${p.collected} collected, ${p.submitted} submitted`}</title>
              {series.map((s, j) => {
                const v = p[s.key];
                const x = mid + (j === 0 ? -bar - 1 : 1);
                return (
                  <g key={s.key}>
                    {v > 0 && (
                      <rect x={x} y={y(v)} width={bar} height={y(0) - y(v)} rx={1.5} fill={s.colour} />
                    )}
                    {showValues && v > 0 && (
                      <text x={x + bar / 2} y={y(v) - 3} textAnchor="middle" className="fill-ink-soft text-[9px]">
                        {v}
                      </text>
                    )}
                  </g>
                );
              })}
              {(i % every === 0 || i === points.length - 1) && (
                <text x={mid} y={h - 8} textAnchor="middle" className="fill-ink-faint text-[10px]">
                  {shortDay(p.date)}
                </text>
              )}
            </g>
          );
        })}
      </svg>
    </div>
  );
}
