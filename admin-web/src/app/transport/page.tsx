"use client";

import { Suspense, useCallback, useEffect, useRef, useState } from "react";
import { useSearchParams } from "next/navigation";
import { AppShell, PageHeader } from "@/components/shell";
import {
  Badge,
  Button,
  Card,
  EmptyState,
  ErrorNote,
  Input,
  Select,
  SlideOver,
  Spinner,
} from "@/components/ui";
import { api } from "@/lib/api";
import type {
  LocationCheck,
  Paginated,
  SampleLeg,
  TransportSample,
} from "@/lib/types";
import { SampleReport } from "./sample-report";

const STAGE_LABELS: Record<string, string> = {
  COLLECT_FROM_POINT: "Collect from point",
  SUBMIT_TO_LAB: "Submit to lab",
  COLLECT_REPORT_FROM_LAB: "Collect report from lab",
  SUBMIT_REPORT_TO_POINT: "Deliver report",
};

const STATUS_LABELS: Record<string, string> = {
  COLLECTED: "Collected",
  AT_LAB: "At lab",
  REPORT_COLLECTED: "Report collected",
  COMPLETED: "Completed",
};

/** How each verification verdict should read to an admin. */
const CHECK: Record<
  LocationCheck,
  { label: string; tone: "ok" | "warn" | "danger" | "neutral" }
> = {
  VERIFIED: { label: "Location verified", tone: "ok" },
  OUT_OF_RANGE: { label: "Away from site", tone: "warn" },
  STALE: { label: "Stale reading", tone: "warn" },
  INACCURATE: { label: "Poor accuracy", tone: "warn" },
  MOCKED: { label: "Mock location", tone: "danger" },
  IMPLAUSIBLE: { label: "Impossible movement", tone: "danger" },
  NO_LOCATION: { label: "No location", tone: "danger" },
};

function PhotoThumb({ photoKey, label }: { photoKey: string; label: string }) {
  const [url, setUrl] = useState<string | null>(null);

  useEffect(() => {
    api<{ url: string }>("/transport/photo-url", { query: { key: photoKey } })
      .then((r) => setUrl(r.url))
      .catch(() => undefined);
  }, [photoKey]);

  return (
    <a
      href={url ?? undefined}
      target="_blank"
      rel="noreferrer"
      className="block overflow-hidden rounded-lg border border-line bg-muted"
      title={label}
    >
      {url ? (
        // eslint-disable-next-line @next/next/no-img-element
        <img src={url} alt={label} className="h-24 w-full object-cover" />
      ) : (
        <span className="flex h-24 items-center justify-center">
          <Spinner className="size-4 text-ink-faint" />
        </span>
      )}
    </a>
  );
}

function LegCard({ leg }: { leg: SampleLeg }) {
  const check = CHECK[leg.locationCheck] ?? CHECK.NO_LOCATION;
  const photos = [
    leg.boxPhotoKey && { key: leg.boxPhotoKey, label: "Sample box" },
    leg.samplePhotoKey && { key: leg.samplePhotoKey, label: "Sample" },
    leg.ackSignatureKey && { key: leg.ackSignatureKey, label: "Signature" },
  ].filter(Boolean) as { key: string; label: string }[];

  return (
    <Card className="p-4">
      <div className="mb-2 flex flex-wrap items-center justify-between gap-2">
        <p className="font-medium text-ink">
          {STAGE_LABELS[leg.stage] ?? leg.stage}
        </p>
        <div className="flex flex-wrap gap-1.5">
          <Badge tone={check.tone}>
            {leg.locationCheck === "VERIFIED" && leg.distanceM == null
              ? "Location captured"
              : check.label}
          </Badge>
          {leg.geofenceOverridden &&
            (leg.distanceM != null ? (
              // A real site existed and the courier recorded out of range.
              <Badge tone="warn">Recorded anyway</Badge>
            ) : (
              // House / unmapped pickup — there was simply no site to check.
              <Badge tone="neutral">No site geofence</Badge>
            ))}
        </div>
      </div>

      <p className="text-xs text-ink-soft">
        {new Date(leg.occurredAt).toLocaleString()}
        {leg.distanceM != null && ` · ${leg.distanceM} m from site`}
        {leg.accuracyM != null && ` · ±${Math.round(leg.accuracyM)} m accuracy`}
      </p>

      <dl className="mt-3 grid grid-cols-2 gap-x-4 gap-y-2 text-sm">
        <div>
          <dt className="text-xs text-ink-faint">Temperature</dt>
          <dd className="text-ink">
            {leg.temperatureC != null ? `${leg.temperatureC} °C` : "—"}
          </dd>
        </div>
        {leg.ackName && (
          <div className="col-span-2">
            <dt className="text-xs text-ink-faint">Received by</dt>
            <dd className="text-ink">
              {leg.ackName}
              {leg.ackDesignation && ` · ${leg.ackDesignation}`}
            </dd>
          </div>
        )}
        {(leg.latitude != null || leg.address) && (
          <div className="col-span-2">
            <dt className="text-xs text-ink-faint">Recorded at</dt>
            <dd className="text-ink">
              {leg.address ??
                `${leg.latitude?.toFixed(5)}, ${leg.longitude?.toFixed(5)}`}
              {leg.latitude != null && (
                <a
                  href={`https://www.google.com/maps/search/?api=1&query=${leg.latitude},${leg.longitude}`}
                  target="_blank"
                  rel="noreferrer"
                  className="ml-2 text-accent hover:underline"
                >
                  map
                </a>
              )}
            </dd>
          </div>
        )}
      </dl>

      {photos.length > 0 && (
        <div className="mt-3 grid grid-cols-3 gap-2">
          {photos.map((p) => (
            <PhotoThumb key={p.key} photoKey={p.key} label={p.label} />
          ))}
        </div>
      )}
    </Card>
  );
}

function TransportContent() {
  // `?q=` lets the patient sheet link straight to one sample. Seeded as the
  // initial search only, so typing afterwards is not fought by the URL.
  const params = useSearchParams();
  const [search, setSearch] = useState(params.get("q") ?? "");
  const [status, setStatus] = useState("");
  const [page, setPage] = useState(1);
  const [data, setData] = useState<Paginated<TransportSample> | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [selected, setSelected] = useState<TransportSample | null>(null);
  const [printing, setPrinting] = useState<TransportSample | null>(null);
  const donePrinting = useCallback(() => setPrinting(null), []);
  const debounce = useRef<ReturnType<typeof setTimeout> | null>(null);

  const load = useCallback(() => {
    setLoading(true);
    api<Paginated<TransportSample>>("/transport/samples", {
      query: { search, status, page, limit: 25 },
    })
      .then((res) => {
        setData(res);
        setError(null);
      })
      .catch((err) =>
        setError(err instanceof Error ? err.message : "Could not load"),
      )
      .finally(() => setLoading(false));
  }, [search, status, page]);

  useEffect(() => {
    if (debounce.current) clearTimeout(debounce.current);
    debounce.current = setTimeout(load, search ? 300 : 0);
    return () => {
      if (debounce.current) clearTimeout(debounce.current);
    };
  }, [load, search]);

  useEffect(() => setPage(1), [search, status]);

  /** Anything an admin should look at twice. A house/unmapped pickup has no
   *  site to geofence — that is normal and is not flagged. Only a failed
   *  location check, or an out-of-range record (a real site with a distance),
   *  is worth a second look. */
  const flagged = (s: TransportSample) =>
    s.legs.some(
      (l) =>
        l.locationCheck !== "VERIFIED" ||
        (l.geofenceOverridden && l.distanceM != null),
    );

  return (
    <>
      <PageHeader
        title="Sample transport"
        description={
          data ? `${data.total.toLocaleString()} runs` : "Courier sample runs"
        }
      />

      <Card className="mb-4 p-3">
        <div className="flex flex-col gap-2 sm:flex-row">
          <Input
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Search QR code, Nikshay ID or patient"
            aria-label="Search samples"
            className="flex-1"
          />
          <Select
            value={status}
            onChange={(e) => setStatus(e.target.value)}
            aria-label="Filter by status"
            className="sm:w-52"
          >
            <option value="">Any status</option>
            {Object.entries(STATUS_LABELS).map(([k, v]) => (
              <option key={k} value={k}>
                {v}
              </option>
            ))}
          </Select>
        </div>
      </Card>

      {error && <ErrorNote message={error} />}

      <Card className="overflow-hidden">
        {loading && !data ? (
          <div className="flex justify-center py-16">
            <Spinner className="size-6 text-accent" />
          </div>
        ) : data && data.items.length === 0 ? (
          <EmptyState
            icon="🧪"
            title="No sample runs yet"
            hint="Runs appear here as couriers scan and move samples."
          />
        ) : (
          <ul className="divide-y divide-line">
            {data?.items.map((s) => (
              <li key={s.id}>
                <button
                  onClick={() => setSelected(s)}
                  className="flex w-full items-center gap-3 px-4 py-3 text-left hover:bg-muted"
                >
                  <div className="min-w-0 flex-1">
                    <div className="flex flex-wrap items-center gap-2">
                      <span className="font-mono text-xs text-ink-soft">
                        {s.qrCode}
                      </span>
                      <span className="truncate font-medium text-ink">
                        {s.patientName ?? "No patient name"}
                      </span>
                      {flagged(s) && <Badge tone="warn">Check</Badge>}
                    </div>
                    <p className="mt-0.5 truncate text-xs text-ink-soft">
                      {s.collectionPoint?.name ?? "—"} → {s.lab?.name ?? "—"}
                      {s.courier && ` · ${s.courier.name}`}
                    </p>
                  </div>
                  {s.gpsDistanceM != null && (
                    <span className="hidden text-xs text-ink-faint sm:block">
                      {(s.gpsDistanceM / 1000).toFixed(1)} km
                    </span>
                  )}
                  <Badge tone={s.status === "COMPLETED" ? "ok" : "accent"}>
                    {STATUS_LABELS[s.status] ?? s.status}
                  </Badge>
                </button>
              </li>
            ))}
          </ul>
        )}
      </Card>

      {data && data.pages > 1 && (
        <div className="mt-4 flex items-center justify-between">
          <p className="text-xs text-ink-soft">
            Page {data.page} of {data.pages}
          </p>
          <div className="flex gap-2">
            <Button
              size="sm"
              variant="secondary"
              disabled={page <= 1}
              onClick={() => setPage((p) => p - 1)}
            >
              Previous
            </Button>
            <Button
              size="sm"
              variant="secondary"
              disabled={page >= data.pages}
              onClick={() => setPage((p) => p + 1)}
            >
              Next
            </Button>
          </div>
        </div>
      )}

      <SlideOver
        open={!!selected}
        onClose={() => setSelected(null)}
        title={selected?.qrCode ?? ""}
        subtitle={
          selected
            ? `${selected.patientName ?? "No patient name"}${
                selected.district ? ` · ${selected.district}` : ""
              }`
            : undefined
        }
      >
        {selected && (
          <div className="space-y-6">
            <div className="flex flex-wrap items-center gap-2">
              <Badge tone={selected.status === "COMPLETED" ? "ok" : "accent"}>
                {STATUS_LABELS[selected.status] ?? selected.status}
              </Badge>
              {selected.invoicedAt && <Badge tone="neutral">Invoiced</Badge>}
              {/* Only a finished record. A later trip reopens the sample to
                  COLLECTED, and the button returns once that trip is at the lab. */}
              {selected.status === "COMPLETED" && (
                <Button
                  size="sm"
                  variant="secondary"
                  className="ml-auto"
                  loading={!!printing}
                  onClick={() => setPrinting(selected)}
                >
                  Download PDF
                </Button>
              )}
            </div>

            <section>
              <h3 className="mb-2 text-xs font-semibold tracking-wider text-ink-soft uppercase">
                Run
              </h3>
              <dl className="grid grid-cols-2 gap-x-4 gap-y-3 text-sm">
                <div className="col-span-2">
                  <dt className="text-xs text-ink-faint">Route</dt>
                  <dd className="text-ink">
                    {selected.collectionPoint?.name ?? "—"} →{" "}
                    {selected.lab?.name ?? "—"}
                  </dd>
                </div>
                <div>
                  <dt className="text-xs text-ink-faint">Courier</dt>
                  <dd className="text-ink">{selected.courier?.name ?? "—"}</dd>
                </div>
                <div>
                  <dt className="text-xs text-ink-faint">Nikshay ID</dt>
                  <dd className="text-ink">{selected.nikshayId ?? "—"}</dd>
                </div>
                <div>
                  <dt className="text-xs text-ink-faint">Specimen</dt>
                  <dd className="text-ink">
                    {selected.specimen?.name ?? "—"}
                    {selected.sampleCount > 1 && ` ×${selected.sampleCount}`}
                  </dd>
                </div>
                <div>
                  <dt className="text-xs text-ink-faint">Test</dt>
                  <dd className="text-ink">{selected.testType?.name ?? "—"}</dd>
                </div>
                <div>
                  <dt className="text-xs text-ink-faint">Distance travelled</dt>
                  <dd className="text-ink">
                    {selected.gpsDistanceM != null
                      ? `${(selected.gpsDistanceM / 1000).toFixed(2)} km`
                      : "No track"}
                  </dd>
                </div>
                <div>
                  <dt className="text-xs text-ink-faint">Patient type</dt>
                  <dd className="text-ink">
                    {selected.patientType?.toLowerCase() ?? "—"}
                    {selected.testFor && ` · ${selected.testFor.toLowerCase()}`}
                  </dd>
                </div>
              </dl>
            </section>

            {(selected.formPhotoKeys?.length ||
              selected.formPhotoKey ||
              selected.annexurePhotoKey) && (
              <section>
                <h3 className="mb-2 text-xs font-semibold tracking-wider text-ink-soft uppercase">
                  Documents
                </h3>
                <div className="grid grid-cols-2 gap-3 sm:grid-cols-3">
                  {selected.annexurePhotoKey && (
                    <PhotoThumb
                      photoKey={selected.annexurePhotoKey}
                      label="Patient Annexure"
                    />
                  )}
                  {/* Referral form: page-by-page for newer samples, single
                      image for older ones. */}
                  {selected.formPhotoKeys?.length
                    ? selected.formPhotoKeys.map((key, i) => (
                        <PhotoThumb
                          key={key}
                          photoKey={key}
                          label={`Referral form p${i + 1}`}
                        />
                      ))
                    : selected.formPhotoKey && (
                        <PhotoThumb
                          photoKey={selected.formPhotoKey}
                          label="Referral form"
                        />
                      )}
                </div>
              </section>
            )}

            <section>
              <h3 className="mb-2 text-xs font-semibold tracking-wider text-ink-soft uppercase">
                Stages &amp; verification ({selected.legs.length}/2)
              </h3>
              <div className="space-y-3">
                {selected.legs.map((leg) => (
                  <LegCard key={leg.id} leg={leg} />
                ))}
                {selected.legs.length === 0 && (
                  <p className="text-sm text-ink-faint">
                    No stages recorded yet.
                  </p>
                )}
              </div>
            </section>
          </div>
        )}
      </SlideOver>

      {printing && <SampleReport sample={printing} onDone={donePrinting} />}
    </>
  );
}

export default function TransportPage() {
  return (
    <AppShell>
      {/*
        useSearchParams needs a Suspense boundary on a prerendered page: without
        one the production build fails, even though dev renders on demand and
        looks fine.
      */}
      <Suspense
        fallback={
          <div className="flex justify-center py-16">
            <Spinner />
          </div>
        }
      >
        <TransportContent />
      </Suspense>
    </AppShell>
  );
}
