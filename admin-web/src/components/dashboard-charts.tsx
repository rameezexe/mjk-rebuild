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

/** Horizontal bars of samples collected per city. */
export function CityBar({ rows }: { rows: CityRow[] }) {
  if (rows.every((r) => r.collected === 0)) {
    return <p className="text-xs text-ink-faint">No samples in range.</p>;
  }
  const max = Math.max(1, ...rows.map((r) => r.collected));
  return (
    <div className="space-y-2">
      {rows.map((r) => (
        <div key={r.city} className="flex items-center gap-2 text-xs">
          <span className="w-20 shrink-0 truncate text-ink-soft">{r.city}</span>
          <div className="h-4 flex-1 overflow-hidden rounded bg-muted">
            <div
              className="h-full rounded bg-accent"
              style={{ width: `${(r.collected / max) * 100}%` }}
            />
          </div>
          <span className="w-8 text-right tabular-nums text-ink">
            {r.collected}
          </span>
        </div>
      ))}
    </div>
  );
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
            <div className="flex h-4 w-full overflow-hidden rounded bg-muted">
              {specimens.map((s, i) => {
                const v = r.specimens[s.key] ?? 0;
                if (!v) return null;
                return (
                  <div
                    key={s.key}
                    title={`${s.label}: ${v}`}
                    style={{
                      width: `${(v / total) * 100}%`,
                      background: PALETTE[i % PALETTE.length],
                    }}
                  />
                );
              })}
            </div>
          </div>
        );
      })}
    </div>
  );
}

/** Collected vs submitted over time — two lines across the selected range. */
export function TrendLine({ points }: { points: TrendPoint[] }) {
  if (points.length === 0) {
    return <p className="text-xs text-ink-faint">No samples in range.</p>;
  }
  const w = 640;
  const h = 180;
  const pad = 28;
  const max = Math.max(1, ...points.map((p) => p.collected));
  const x = (i: number) =>
    points.length === 1 ? w / 2 : pad + (i * (w - 2 * pad)) / (points.length - 1);
  const y = (v: number) => h - pad - (v / max) * (h - 2 * pad);
  const path = (key: "collected" | "submitted") =>
    points.map((p, i) => `${i ? "L" : "M"}${x(i)},${y(p[key])}`).join(" ");

  return (
    <div>
      <div className="mb-2 flex gap-4 text-xs text-ink-soft">
        <span className="flex items-center gap-1">
          <span className="h-0.5 w-4" style={{ background: PALETTE[0] }} />
          Collected
        </span>
        <span className="flex items-center gap-1">
          <span className="h-0.5 w-4" style={{ background: PALETTE[1] }} />
          Submitted
        </span>
      </div>
      <svg viewBox={`0 0 ${w} ${h}`} className="w-full" role="img">
        {/* baseline + top gridline */}
        <line x1={pad} y1={y(0)} x2={w - pad} y2={y(0)} stroke="currentColor" className="text-line" />
        <line x1={pad} y1={y(max)} x2={w - pad} y2={y(max)} stroke="currentColor" className="text-line/50" strokeDasharray="4 4" />
        <text x={pad - 6} y={y(max) + 4} textAnchor="end" className="fill-ink-faint text-[10px]">{max}</text>
        <text x={pad - 6} y={y(0) + 4} textAnchor="end" className="fill-ink-faint text-[10px]">0</text>
        <path d={path("collected")} fill="none" stroke={PALETTE[0]} strokeWidth={2} />
        <path d={path("submitted")} fill="none" stroke={PALETTE[1]} strokeWidth={2} />
        {points.map((p, i) => (
          <g key={p.date}>
            <circle cx={x(i)} cy={y(p.collected)} r={2.5} fill={PALETTE[0]} />
            <circle cx={x(i)} cy={y(p.submitted)} r={2.5} fill={PALETTE[1]} />
          </g>
        ))}
        <text x={pad} y={h - 8} textAnchor="start" className="fill-ink-faint text-[10px]">
          {points[0].date}
        </text>
        {points.length > 1 && (
          <text x={w - pad} y={h - 8} textAnchor="end" className="fill-ink-faint text-[10px]">
            {points[points.length - 1].date}
          </text>
        )}
      </svg>
    </div>
  );
}
