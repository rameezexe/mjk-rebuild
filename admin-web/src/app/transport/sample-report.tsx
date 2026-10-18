"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import { Portal, Spinner } from "@/components/ui";
import { api } from "@/lib/api";
import type { SampleLeg, TransportSample } from "@/lib/types";

/**
 * The finished record of one patient, laid out for paper and handed to the
 * browser's print dialog, where the admin picks "Save as PDF". A static export
 * has no server to render a PDF on, and the label sheets already print this way.
 *
 * Everything here is styled in fixed greys rather than the theme tokens: an
 * admin working in dark mode would otherwise save a white-on-navy PDF.
 */

const STAGE_LABELS: Record<string, string> = {
  COLLECT_FROM_POINT: "Collect from point",
  SUBMIT_TO_LAB: "Submit to lab",
  COLLECT_REPORT_FROM_LAB: "Collect report from lab",
  SUBMIT_REPORT_TO_POINT: "Deliver report",
};

const CHECK_LABELS: Record<string, string> = {
  VERIFIED: "Location verified",
  OUT_OF_RANGE: "Away from site",
  STALE: "Stale reading",
  INACCURATE: "Poor accuracy",
  MOCKED: "Mock location",
  IMPLAUSIBLE: "Impossible movement",
  NO_LOCATION: "No location",
};

/** A slow S3 photo must not hold the dialog back for ever. */
const PHOTO_TIMEOUT_MS = 20_000;

interface Photo {
  key: string;
  label: string;
}

function legPhotos(leg: SampleLeg): Photo[] {
  return [
    leg.boxPhotoKey && { key: leg.boxPhotoKey, label: "Sample box" },
    leg.samplePhotoKey && { key: leg.samplePhotoKey, label: "Sample" },
    leg.ackSignatureKey && { key: leg.ackSignatureKey, label: "Signature" },
  ].filter(Boolean) as Photo[];
}

function documentPhotos(s: TransportSample): Photo[] {
  const out: Photo[] = [];
  if (s.annexurePhotoKey)
    out.push({ key: s.annexurePhotoKey, label: "Patient Annexure" });
  // Page-by-page for newer samples, a single image for older ones.
  if (s.formPhotoKeys?.length)
    s.formPhotoKeys.forEach((key, i) =>
      out.push({ key, label: `Referral form p${i + 1}` }),
    );
  else if (s.formPhotoKey)
    out.push({ key: s.formPhotoKey, label: "Referral form" });
  return out;
}

const when = (iso: string | null | undefined) =>
  iso ? new Date(iso).toLocaleString() : "—";

function Row({ label, value }: { label: string; value: React.ReactNode }) {
  return (
    <div>
      <dt className="text-[10px] tracking-wide text-gray-500 uppercase">
        {label}
      </dt>
      <dd className="text-sm text-gray-900">{value || "—"}</dd>
    </div>
  );
}

function PhotoFigure({
  photo,
  url,
  onSettled,
  tall,
}: {
  photo: Photo;
  url: string | null | undefined;
  onSettled: () => void;
  tall?: boolean;
}) {
  return (
    <figure className="break-inside-avoid">
      {url ? (
        // eslint-disable-next-line @next/next/no-img-element
        <img
          src={url}
          alt={photo.label}
          onLoad={onSettled}
          onError={onSettled}
          className={`w-full border border-gray-300 object-contain ${
            tall ? "max-h-[24cm]" : "max-h-48"
          }`}
        />
      ) : (
        <div className="flex h-24 items-center justify-center border border-dashed border-gray-300 text-xs text-gray-500">
          {url === null ? "Photo unavailable" : "Loading…"}
        </div>
      )}
      <figcaption className="mt-1 text-[10px] text-gray-600">
        {photo.label}
      </figcaption>
    </figure>
  );
}

export function SampleReport({
  sample,
  onDone,
}: {
  sample: TransportSample;
  onDone: () => void;
}) {
  const docs = useMemo(() => documentPhotos(sample), [sample]);
  const allPhotos = useMemo(
    () => [...sample.legs.flatMap(legPhotos), ...docs],
    [sample, docs],
  );

  // key → presigned URL; null when it could not be fetched.
  const [urls, setUrls] = useState<Record<string, string | null> | null>(null);
  const settled = useRef(new Set<string>());
  const [settledCount, setSettledCount] = useState(0);
  const printed = useRef(false);

  useEffect(() => {
    let live = true;
    Promise.all(
      allPhotos.map((p) =>
        api<{ url: string }>("/transport/photo-url", { query: { key: p.key } })
          .then((r) => [p.key, r.url] as const)
          .catch(() => [p.key, null] as const),
      ),
    ).then((pairs) => {
      if (!live) return;
      const map = Object.fromEntries(pairs);
      // A photo with no URL has nothing to wait for.
      pairs.forEach(([k, u]) => u === null && settled.current.add(k));
      setSettledCount(settled.current.size);
      setUrls(map);
    });
    return () => {
      live = false;
    };
  }, [allPhotos]);

  const settle = (key: string) => {
    settled.current.add(key);
    setSettledCount(settled.current.size);
  };

  const keys = useMemo(
    () => new Set(allPhotos.map((p) => p.key)),
    [allPhotos],
  );
  const ready = urls !== null && settledCount >= keys.size;

  // Print once every photo has loaded (or failed), or after the timeout.
  useEffect(() => {
    if (urls === null || printed.current) return;
    const go = () => {
      if (printed.current) return;
      printed.current = true;
      // The PDF's default file name comes from the page title.
      const prevTitle = document.title;
      document.title = `MJK-${sample.qrCode.replace(/[^\w-]+/g, "-")}`;
      const finish = () => {
        window.removeEventListener("afterprint", finish);
        document.title = prevTitle;
        onDone();
      };
      window.addEventListener("afterprint", finish);
      // One frame so the last image is painted before the dialog snapshots.
      requestAnimationFrame(() => window.print());
    };
    if (ready) {
      go();
      return;
    }
    const t = setTimeout(go, PHOTO_TIMEOUT_MS);
    return () => clearTimeout(t);
  }, [urls, ready, sample.qrCode, onDone]);

  const rounds = [...new Set(sample.legs.map((l) => l.round ?? 1))].sort(
    (a, b) => a - b,
  );
  const multiRound = rounds.length > 1;

  return (
    <Portal>
      {/* On screen: a small notice while photos load. Never printed. */}
      <div className="fixed inset-0 z-[60] flex items-center justify-center bg-[#0f2942]/25 print:hidden">
        <div className="flex items-center gap-3 rounded-xl bg-surface px-5 py-4 text-sm text-ink shadow-lg">
          <Spinner className="size-4 text-accent" />
          Preparing PDF… ({Math.min(settledCount, keys.size)}/{keys.size}{" "}
          photos)
        </div>
      </div>

      <div className="sample-report hidden bg-white text-gray-900 print:block">
        <header className="mb-4 border-b border-gray-300 pb-3">
          <p className="text-[10px] tracking-wider text-gray-500 uppercase">
            MJK sample transport record
          </p>
          <h1 className="font-mono text-lg font-semibold">{sample.qrCode}</h1>
          <p className="text-sm">
            {sample.patientName ?? "No patient name"}
            {sample.district && ` · ${sample.district}`}
          </p>
          <p className="mt-1 text-[10px] text-gray-500">
            Status: Completed · Generated {new Date().toLocaleString()}
          </p>
        </header>

        <section className="mb-4 break-inside-avoid">
          <h2 className="mb-2 text-xs font-semibold tracking-wider text-gray-600 uppercase">
            Run
          </h2>
          <dl className="grid grid-cols-3 gap-x-4 gap-y-2">
            <div className="col-span-3">
              <Row
                label="Route"
                value={`${sample.collectionPoint?.name ?? "—"} → ${
                  sample.lab?.name ?? "—"
                }`}
              />
            </div>
            <Row label="Courier" value={sample.courier?.name} />
            <Row label="Nikshay ID" value={sample.nikshayId} />
            <Row
              label="Patient type"
              value={[
                sample.patientType?.toLowerCase(),
                sample.testFor?.toLowerCase(),
              ]
                .filter(Boolean)
                .join(" · ")}
            />
            <Row
              label="Specimen"
              value={
                sample.specimen &&
                `${sample.specimen.name}${
                  sample.sampleCount > 1 ? ` ×${sample.sampleCount}` : ""
                }`
              }
            />
            <Row label="Test" value={sample.testType?.name} />
            <Row
              label="Distance travelled"
              value={
                sample.gpsDistanceM != null
                  ? `${(sample.gpsDistanceM / 1000).toFixed(2)} km`
                  : "No track"
              }
            />
            <Row label="Created" value={when(sample.createdAt)} />
          </dl>
        </section>

        {sample.labels?.length > 0 && (
          <section className="mb-4 break-inside-avoid">
            <h2 className="mb-2 text-xs font-semibold tracking-wider text-gray-600 uppercase">
              Tubes collected
            </h2>
            <table className="w-full border-collapse text-xs">
              <thead>
                <tr className="border-b border-gray-300 text-left text-gray-500">
                  <th className="py-1 pr-2 font-medium">Code</th>
                  <th className="py-1 pr-2 font-medium">Kind</th>
                  <th className="py-1 pr-2 font-medium">Trip</th>
                  <th className="py-1 pr-2 font-medium">Collected by</th>
                  <th className="py-1 font-medium">When</th>
                </tr>
              </thead>
              <tbody>
                {sample.labels.map((t) => (
                  <tr key={t.code} className="border-b border-gray-200">
                    <td className="py-1 pr-2 font-mono">{t.code}</td>
                    <td className="py-1 pr-2">{t.specimenKind}</td>
                    <td className="py-1 pr-2">{t.round ?? "—"}</td>
                    <td className="py-1 pr-2">{t.claimedBy?.name ?? "—"}</td>
                    <td className="py-1">{when(t.claimedAt)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </section>
        )}

        <section className="mb-4">
          <h2 className="mb-2 text-xs font-semibold tracking-wider text-gray-600 uppercase">
            Stages &amp; verification
          </h2>
          {rounds.map((round) => (
            <div key={round} className="mb-3">
              {multiRound && (
                <h3 className="mb-1 text-xs font-semibold">Trip {round}</h3>
              )}
              {sample.legs
                .filter((l) => (l.round ?? 1) === round)
                .map((leg) => (
                  <div
                    key={leg.id}
                    className="mb-3 break-inside-avoid border border-gray-300 p-3"
                  >
                    <p className="text-sm font-medium">
                      {STAGE_LABELS[leg.stage] ?? leg.stage}
                      <span className="ml-2 text-xs font-normal text-gray-600">
                        {CHECK_LABELS[leg.locationCheck] ?? leg.locationCheck}
                        {leg.geofenceOverridden &&
                          (leg.distanceM != null
                            ? " · recorded anyway"
                            : " · no site geofence")}
                      </span>
                    </p>
                    <dl className="mt-2 grid grid-cols-3 gap-x-4 gap-y-2">
                      <Row label="Time" value={when(leg.occurredAt)} />
                      <Row
                        label="Temperature"
                        value={
                          leg.temperatureC != null && `${leg.temperatureC} °C`
                        }
                      />
                      <Row
                        label="From site"
                        value={
                          leg.distanceM != null &&
                          `${leg.distanceM} m${
                            leg.accuracyM != null
                              ? ` (±${Math.round(leg.accuracyM)} m)`
                              : ""
                          }`
                        }
                      />
                      {leg.ackName && (
                        <div className="col-span-3">
                          <Row
                            label="Received by"
                            value={`${leg.ackName}${
                              leg.ackDesignation
                                ? ` · ${leg.ackDesignation}`
                                : ""
                            }`}
                          />
                        </div>
                      )}
                      {(leg.latitude != null || leg.address) && (
                        <div className="col-span-3">
                          <Row
                            label="Recorded at"
                            value={
                              leg.address ??
                              `${leg.latitude?.toFixed(5)}, ${leg.longitude?.toFixed(5)}`
                            }
                          />
                        </div>
                      )}
                    </dl>
                    {legPhotos(leg).length > 0 && (
                      <div className="mt-2 grid grid-cols-3 gap-2">
                        {legPhotos(leg).map((p) => (
                          <PhotoFigure
                            key={p.key}
                            photo={p}
                            url={urls?.[p.key]}
                            onSettled={() => settle(p.key)}
                          />
                        ))}
                      </div>
                    )}
                  </div>
                ))}
            </div>
          ))}
        </section>

        {/* Documents last, one per page, at a size that stays legible. */}
        {docs.map((p) => (
          <section key={p.key} className="break-before-page">
            <PhotoFigure
              photo={p}
              url={urls?.[p.key]}
              onSettled={() => settle(p.key)}
              tall
            />
          </section>
        ))}
      </div>
    </Portal>
  );
}
