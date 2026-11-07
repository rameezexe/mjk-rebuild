"use client";

import { useCallback, useEffect, useState } from "react";
import { AppShell, PageHeader } from "@/components/shell";
import {
  Badge,
  Button,
  Card,
  ErrorNote,
  Field,
  Input,
  Modal,
  Select,
  SlideOver,
  Spinner,
} from "@/components/ui";
import { ApiError } from "@/lib/api";
import {
  devApi,
  devLogin,
  devUpload,
  getDevToken,
  setDevToken,
} from "@/lib/devapi";
import { ROLE_LABEL, type Role } from "@/lib/types";

/* ─────────────────────────────── shapes ─────────────────────────────── */

interface DevSample {
  id: string;
  qrCode: string;
  status: string;
  nikshayId: string | null;
  patientName: string | null;
  projectId: string | null;
  patientType: string | null;
  testFor: string | null;
  sex: string | null;
  ageYears: number | null;
  ageMonths: number | null;
  sampleCount: number;
  city: string | null;
  tbDistrict: string | null;
  district: string | null;
  treatmentUnit: string | null;
  specimenKinds: string[];
  specimenOther: string | null;
  pickupKind: string | null;
  pickupName: string | null;
  fatherName: string | null;
  fatherMobile: string | null;
  motherName: string | null;
  motherMobile: string | null;
  guardianName: string | null;
  guardianMobile: string | null;
  irlLabId: number | null;
  createdAt: string;
  courier: { id: string; name: string; email: string } | null;
  irlLab: { id: number; name: string } | null;
  collectionPoint: { hfid: number; name: string } | null;
  _count: { legs: number };
}

interface DevUser {
  id: string;
  name: string;
  email: string;
  role: Role;
  emailVerified: boolean;
  isVerified: boolean;
  createdAt: string;
  _count: { samples: number };
}

interface DevLab {
  id: number;
  name: string;
  address: string | null;
  latitude: number | null;
  longitude: number | null;
}
interface DevCity {
  id: number;
  name: string;
  labs: DevLab[];
}

// The 2-stage flow only ever sets these two; AT_LAB / REPORT_COLLECTED are legacy.
const SAMPLE_STATUS = ["COLLECTED", "COMPLETED"] as const;

const STATUS_TONE: Record<string, "neutral" | "ok" | "warn" | "accent"> = {
  COLLECTED: "warn",
  AT_LAB: "accent",
  REPORT_COLLECTED: "accent",
  COMPLETED: "ok",
};

function msg(err: unknown, fallback: string) {
  return err instanceof Error ? err.message : fallback;
}

/* ─────────────────────────────── the gate ─────────────────────────────── */

function DevGate({ onUnlocked }: { onUnlocked: () => void }) {
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      await devLogin(email.trim(), password);
      onUnlocked();
    } catch (err) {
      setError(msg(err, "Could not sign in"));
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="mx-auto max-w-sm py-10">
      <Card className="p-6">
        <div className="mb-4 flex items-center gap-3">
          <span className="grid size-9 place-items-center rounded-lg bg-danger-soft text-danger">
            <svg width="20" height="20" viewBox="0 0 24 24" fill="none">
              <path
                d="M12 15v2m-6 4h12a2 2 0 0 0 2-2v-6a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v6a2 2 0 0 0 2 2Zm10-10V7a4 4 0 0 0-8 0v4"
                stroke="currentColor"
                strokeWidth="1.7"
                strokeLinecap="round"
                strokeLinejoin="round"
              />
            </svg>
          </span>
          <div>
            <h2 className="font-semibold text-ink">Developer sign-in</h2>
            <p className="text-xs text-ink-soft">
              A separate developer account is required to open this console.
            </p>
          </div>
        </div>

        {error && (
          <div className="mb-3">
            <ErrorNote message={error} />
          </div>
        )}

        <form onSubmit={submit} className="space-y-3">
          <Field label="Developer email">
            <Input
              type="email"
              value={email}
              onChange={(e) => setEmail(e.target.value)}
              placeholder="dev@mjkngo.in"
              autoComplete="off"
              autoFocus
            />
          </Field>
          <Field label="Password">
            <Input
              type="password"
              value={password}
              onChange={(e) => setPassword(e.target.value)}
              autoComplete="off"
            />
          </Field>
          <Button
            type="submit"
            variant="danger"
            loading={busy}
            disabled={!email.trim() || !password}
            className="w-full"
          >
            Unlock Dev Team
          </Button>
        </form>
      </Card>
    </div>
  );
}

/* ─────────────────────────────── samples ─────────────────────────────── */

/** Editable text/number field inside the sample editor. */
function EditRow({
  label,
  value,
  onChange,
  type = "text",
  placeholder,
}: {
  label: string;
  value: string;
  onChange: (v: string) => void;
  type?: "text" | "number";
  placeholder?: string;
}) {
  return (
    <Field label={label}>
      <Input
        type={type}
        value={value}
        onChange={(e) => onChange(e.target.value)}
        placeholder={placeholder}
      />
    </Field>
  );
}

/* ---------------------------- legs & verification photos ---------------------------- */

interface DevLeg {
  id: string;
  stage: string;
  round: number;
  occurredAt: string;
  temperatureC: string | number | null;
  address: string | null;
  latitude: number | null;
  longitude: number | null;
  locationCheck: string;
  geofenceOverridden: boolean;
  ackName: string | null;
  ackDesignation: string | null;
  ackMobile: string | null;
  boxPhotoUrl: string | null;
  samplePhotoUrl: string | null;
  ackSignatureUrl: string | null;
  /** This visit's annexure pages; only a collect leg has any. */
  annexurePhotos: { key: string; url: string | null }[];
}
interface DevLegsResponse {
  legs: DevLeg[];
  formPhotos: { key: string; url: string | null }[];
  /** LEGACY — the single annexure of a sample from before Nov 2026. */
  annexure: { key: string; url: string | null } | null;
}

// The flow has exactly two stages (STAGE_ORDER in the API). The report stages in
// the enum are legacy and never used.
const STAGES = [
  { key: "COLLECT_FROM_POINT", label: "1 · Collect from point" },
  { key: "SUBMIT_TO_LAB", label: "2 · Submit to lab" },
] as const;

const LOCATION_CHECKS = [
  "VERIFIED",
  "OUT_OF_RANGE",
  "STALE",
  "INACCURATE",
  "MOCKED",
  "IMPLAUSIBLE",
  "NO_LOCATION",
];

/** A single photo slot: shows the current image (if any) and a replace/add button. */
function PhotoSlot({
  label,
  url,
  onPick,
}: {
  label: string;
  url: string | null;
  onPick: (file: File) => void;
}) {
  const [busy, setBusy] = useState(false);
  return (
    <div className="flex flex-col items-center gap-1">
      <span className="text-xs text-ink-soft">{label}</span>
      {url ? (
        // eslint-disable-next-line @next/next/no-img-element
        <img
          src={url}
          alt={label}
          className="size-20 rounded-lg border border-line object-cover"
        />
      ) : (
        <div className="grid size-20 place-items-center rounded-lg border border-dashed border-line text-xs text-ink-faint">
          none
        </div>
      )}
      <label className="cursor-pointer text-xs font-medium text-accent hover:underline">
        {busy ? "…" : url ? "Replace" : "Add"}
        <input
          type="file"
          accept="image/*"
          className="hidden"
          onChange={async (e) => {
            const f = e.target.files?.[0];
            e.target.value = "";
            if (!f) return;
            setBusy(true);
            try {
              await onPick(f);
            } finally {
              setBusy(false);
            }
          }}
        />
      </label>
    </div>
  );
}

/** One stage: create it if missing, edit its fields, and manage its 3 photos. */
function LegCard({
  sampleId,
  stageKey,
  stageLabel,
  leg,
  onChanged,
  onError,
}: {
  sampleId: string;
  stageKey: string;
  stageLabel: string;
  leg: DevLeg | undefined;
  onChanged: () => void;
  onError: (m: string) => void;
}) {
  const [busy, setBusy] = useState(false);
  const [f, setF] = useState(() => ({
    occurredAt: leg?.occurredAt ? leg.occurredAt.slice(0, 16) : "",
    temperatureC: leg?.temperatureC != null ? String(leg.temperatureC) : "",
    address: leg?.address ?? "",
    locationCheck: leg?.locationCheck ?? "NO_LOCATION",
    geofenceOverridden: leg?.geofenceOverridden ?? false,
    ackName: leg?.ackName ?? "",
    ackDesignation: leg?.ackDesignation ?? "",
    ackMobile: leg?.ackMobile ?? "",
  }));
  const set = (k: keyof typeof f, v: string | boolean) =>
    setF((p) => ({ ...p, [k]: v }));

  async function save() {
    setBusy(true);
    try {
      const body = {
        occurredAt: f.occurredAt ? new Date(f.occurredAt).toISOString() : undefined,
        temperatureC: f.temperatureC.trim() === "" ? undefined : Number(f.temperatureC),
        address: f.address.trim() === "" ? undefined : f.address.trim(),
        locationCheck: f.locationCheck,
        geofenceOverridden: f.geofenceOverridden,
        ackName: f.ackName.trim() === "" ? undefined : f.ackName.trim(),
        ackDesignation:
          f.ackDesignation.trim() === "" ? undefined : f.ackDesignation.trim(),
        ackMobile: f.ackMobile.trim() === "" ? undefined : f.ackMobile.trim(),
      };
      await devApi(`/dev/samples/${sampleId}/legs/${stageKey}`, {
        method: "PUT",
        body,
      });
      onChanged();
    } catch (err) {
      onError(msg(err, "Could not save leg"));
    } finally {
      setBusy(false);
    }
  }

  async function uploadPhoto(slot: string, file: File) {
    try {
      const fd = new FormData();
      fd.append("file", file);
      await devUpload(`/dev/samples/${sampleId}/photos/${slot}`, fd, {
        stage: stageKey,
      });
      onChanged();
    } catch (err) {
      onError(msg(err, "Could not upload photo"));
    }
  }

  return (
    <Card className="p-3">
      <div className="mb-2 flex items-center justify-between gap-2">
        <h4 className="text-sm font-semibold text-ink">{stageLabel}</h4>
        {leg ? (
          <Badge tone="ok">recorded</Badge>
        ) : (
          <Badge tone="warn">not recorded</Badge>
        )}
      </div>

      <div className="grid grid-cols-2 gap-2">
        <Field label="Occurred at">
          <Input
            type="datetime-local"
            value={f.occurredAt}
            onChange={(e) => set("occurredAt", e.target.value)}
          />
        </Field>
        <Field label="Temp °C">
          <Input
            type="number"
            value={f.temperatureC}
            onChange={(e) => set("temperatureC", e.target.value)}
          />
        </Field>
        <Field label="Ack name">
          <Input value={f.ackName} onChange={(e) => set("ackName", e.target.value)} />
        </Field>
        <Field label="Ack relation">
          <Input
            value={f.ackDesignation}
            onChange={(e) => set("ackDesignation", e.target.value)}
          />
        </Field>
        <Field label="Ack mobile">
          <Input value={f.ackMobile} onChange={(e) => set("ackMobile", e.target.value)} />
        </Field>
        <Field label="Location check">
          <Select
            value={f.locationCheck}
            onChange={(e) => set("locationCheck", e.target.value)}
          >
            {LOCATION_CHECKS.map((c) => (
              <option key={c} value={c}>
                {c}
              </option>
            ))}
          </Select>
        </Field>
      </div>
      <Field label="Address">
        <Input value={f.address} onChange={(e) => set("address", e.target.value)} />
      </Field>
      <label className="mt-2 flex items-center gap-2 text-sm text-ink-soft">
        <input
          type="checkbox"
          checked={f.geofenceOverridden}
          onChange={(e) => set("geofenceOverridden", e.target.checked)}
        />
        Geofence overridden
      </label>

      <div className="mt-3 flex gap-4">
        <PhotoSlot
          label="Box"
          url={leg?.boxPhotoUrl ?? null}
          onPick={(file) => uploadPhoto("box", file)}
        />
        <PhotoSlot
          label="Sample"
          url={leg?.samplePhotoUrl ?? null}
          onPick={(file) => uploadPhoto("sample", file)}
        />
        <PhotoSlot
          label="Signature"
          url={leg?.ackSignatureUrl ?? null}
          onPick={(file) => uploadPhoto("signature", file)}
        />
      </div>

      <div className="mt-3 flex justify-end">
        <Button size="sm" onClick={save} loading={busy}>
          {leg ? "Save leg" : "Create leg"}
        </Button>
      </div>
    </Card>
  );
}

function LegsPanel({
  sampleId,
  onError,
}: {
  sampleId: string;
  onError: (m: string) => void;
}) {
  const [data, setData] = useState<DevLegsResponse | null>(null);
  const [loading, setLoading] = useState(true);

  const load = useCallback(() => {
    devApi<DevLegsResponse>(`/dev/samples/${sampleId}/legs`)
      .then(setData)
      .catch((err) => onError(msg(err, "Could not load legs")))
      .finally(() => setLoading(false));
  }, [sampleId, onError]);

  useEffect(load, [load]);

  async function uploadSample(slot: "form" | "annexure", file: File) {
    try {
      const fd = new FormData();
      fd.append("file", file);
      await devUpload(`/dev/samples/${sampleId}/photos/${slot}`, fd);
      load();
    } catch (err) {
      onError(msg(err, "Could not upload photo"));
    }
  }

  // The API adds annexure pages to the current trip's collect leg, so that is
  // the one shown here.
  const annexure =
    (data?.legs ?? [])
      .filter((l) => l.stage === "COLLECT_FROM_POINT")
      .sort((a, b) => b.round - a.round)[0]?.annexurePhotos ?? [];

  if (loading) {
    return (
      <div className="flex justify-center py-6">
        <Spinner className="size-5 text-accent" />
      </div>
    );
  }

  return (
    <div className="space-y-3">
      {STAGES.map((s) => (
        <LegCard
          key={s.key}
          sampleId={sampleId}
          stageKey={s.key}
          stageLabel={s.label}
          leg={data?.legs.find((l) => l.stage === s.key)}
          onChanged={load}
          onError={onError}
        />
      ))}

      <Card className="p-3">
        <h4 className="mb-2 text-sm font-semibold text-ink">
          Referral form &amp; annexure
        </h4>
        <div className="flex flex-wrap gap-4">
          {(data?.formPhotos ?? []).map((p, i) => (
            <div key={p.key} className="flex flex-col items-center gap-1">
              <span className="text-xs text-ink-soft">Form {i + 1}</span>
              {/* eslint-disable-next-line @next/next/no-img-element */}
              {p.url && (
                <img
                  src={p.url}
                  alt={`Form ${i + 1}`}
                  className="size-20 rounded-lg border border-line object-cover"
                />
              )}
            </div>
          ))}
          <PhotoSlot
            label="Add form page"
            url={null}
            onPick={(file) => uploadSample("form", file)}
          />
          {data?.annexure && (
            <div className="flex flex-col items-center gap-1">
              <span className="text-xs text-ink-soft">Annexure (old)</span>
              {data.annexure.url && (
                // eslint-disable-next-line @next/next/no-img-element
                <img
                  src={data.annexure.url}
                  alt="Annexure (old)"
                  className="size-20 rounded-lg border border-line object-cover"
                />
              )}
            </div>
          )}
          {annexure.map((p, i) => (
            <div key={p.key} className="flex flex-col items-center gap-1">
              <span className="text-xs text-ink-soft">Annexure {i + 1}</span>
              {p.url && (
                // eslint-disable-next-line @next/next/no-img-element
                <img
                  src={p.url}
                  alt={`Annexure ${i + 1}`}
                  className="size-20 rounded-lg border border-line object-cover"
                />
              )}
            </div>
          ))}
          <PhotoSlot
            label="Add annexure page"
            url={null}
            onPick={(file) => uploadSample("annexure", file)}
          />
        </div>
      </Card>
    </div>
  );
}

function SampleEditor({
  sample,
  onClose,
  onSaved,
  onDeleted,
  onError,
}: {
  sample: DevSample;
  onClose: () => void;
  onSaved: () => void;
  onDeleted: () => void;
  onError: (m: string) => void;
}) {
  // A working copy as strings, so empty inputs are easy to represent.
  const [f, setF] = useState(() => ({
    status: sample.status,
    patientName: sample.patientName ?? "",
    nikshayId: sample.nikshayId ?? "",
    projectId: sample.projectId ?? "",
    patientType: sample.patientType ?? "",
    testFor: sample.testFor ?? "",
    sex: sample.sex ?? "",
    ageYears: sample.ageYears?.toString() ?? "",
    ageMonths: sample.ageMonths?.toString() ?? "",
    sampleCount: sample.sampleCount.toString(),
    city: sample.city ?? "",
    tbDistrict: sample.tbDistrict ?? "",
    district: sample.district ?? "",
    treatmentUnit: sample.treatmentUnit ?? "",
    specimenKinds: sample.specimenKinds.join(", "),
    specimenOther: sample.specimenOther ?? "",
    pickupKind: sample.pickupKind ?? "",
    pickupName: sample.pickupName ?? "",
    fatherName: sample.fatherName ?? "",
    fatherMobile: sample.fatherMobile ?? "",
    motherName: sample.motherName ?? "",
    motherMobile: sample.motherMobile ?? "",
    guardianName: sample.guardianName ?? "",
    guardianMobile: sample.guardianMobile ?? "",
  }));
  const [busy, setBusy] = useState(false);
  const set = (k: keyof typeof f) => (v: string) =>
    setF((prev) => ({ ...prev, [k]: v }));

  async function save() {
    setBusy(true);
    try {
      const intOrNull = (s: string) =>
        s.trim() === "" ? null : Number.parseInt(s, 10);
      const strOrNull = (s: string) => (s.trim() === "" ? null : s.trim());
      const body = {
        status: f.status,
        patientName: strOrNull(f.patientName),
        nikshayId: strOrNull(f.nikshayId),
        projectId: strOrNull(f.projectId),
        patientType: strOrNull(f.patientType),
        testFor: strOrNull(f.testFor),
        sex: strOrNull(f.sex),
        ageYears: intOrNull(f.ageYears),
        ageMonths: intOrNull(f.ageMonths),
        sampleCount: Number.parseInt(f.sampleCount || "1", 10),
        city: strOrNull(f.city),
        tbDistrict: strOrNull(f.tbDistrict),
        district: strOrNull(f.district),
        treatmentUnit: strOrNull(f.treatmentUnit),
        specimenKinds: f.specimenKinds
          .split(",")
          .map((s) => s.trim())
          .filter(Boolean),
        specimenOther: strOrNull(f.specimenOther),
        pickupKind: strOrNull(f.pickupKind),
        pickupName: strOrNull(f.pickupName),
        fatherName: strOrNull(f.fatherName),
        fatherMobile: strOrNull(f.fatherMobile),
        motherName: strOrNull(f.motherName),
        motherMobile: strOrNull(f.motherMobile),
        guardianName: strOrNull(f.guardianName),
        guardianMobile: strOrNull(f.guardianMobile),
      };
      await devApi(`/dev/samples/${sample.id}`, { method: "PATCH", body });
      onSaved();
      onClose();
    } catch (err) {
      onError(msg(err, "Could not save sample"));
    } finally {
      setBusy(false);
    }
  }

  async function remove() {
    if (
      !confirm(
        `Delete sample ${sample.qrCode}? This also removes its ${sample._count.legs} recorded leg(s). This cannot be undone.`,
      )
    )
      return;
    setBusy(true);
    try {
      await devApi(`/dev/samples/${sample.id}`, { method: "DELETE" });
      onDeleted();
      onClose();
    } catch (err) {
      onError(msg(err, "Could not delete sample"));
    } finally {
      setBusy(false);
    }
  }

  return (
    <SlideOver
      open
      onClose={onClose}
      title={sample.qrCode}
      subtitle={`Courier: ${sample.courier?.name ?? "—"} · ${sample._count.legs} leg(s)`}
      footer={
        <div className="flex items-center justify-between gap-2">
          <Button variant="danger" onClick={remove} loading={busy} size="sm">
            Delete sample
          </Button>
          <div className="flex gap-2">
            <Button variant="secondary" onClick={onClose} size="sm">
              Cancel
            </Button>
            <Button onClick={save} loading={busy} size="sm">
              Save changes
            </Button>
          </div>
        </div>
      }
    >
      <div className="space-y-4">
        <Field label="Status">
          <Select
            value={f.status}
            onChange={(e) => set("status")(e.target.value)}
          >
            {SAMPLE_STATUS.map((s) => (
              <option key={s} value={s}>
                {s}
              </option>
            ))}
          </Select>
        </Field>

        <div className="grid grid-cols-2 gap-3">
          <EditRow label="Patient name" value={f.patientName} onChange={set("patientName")} />
          <EditRow label="Nikshay ID" value={f.nikshayId} onChange={set("nikshayId")} />
          <EditRow label="Project ID" value={f.projectId} onChange={set("projectId")} />
          <Field label="Patient type">
            <Select value={f.patientType} onChange={(e) => set("patientType")(e.target.value)}>
              <option value="">—</option>
              <option value="PRIVATE">PRIVATE</option>
              <option value="PUBLIC">PUBLIC</option>
            </Select>
          </Field>
          <Field label="Test for">
            <Select value={f.testFor} onChange={(e) => set("testFor")(e.target.value)}>
              <option value="">—</option>
              <option value="DIAGNOSIS">DIAGNOSIS</option>
              <option value="TREATMENT">TREATMENT</option>
            </Select>
          </Field>
          <Field label="Sex">
            <Select value={f.sex} onChange={(e) => set("sex")(e.target.value)}>
              <option value="">—</option>
              <option value="MALE">MALE</option>
              <option value="FEMALE">FEMALE</option>
              <option value="OTHER">OTHER</option>
            </Select>
          </Field>
          <EditRow label="Age (years)" value={f.ageYears} onChange={set("ageYears")} type="number" />
          <EditRow label="Age (months)" value={f.ageMonths} onChange={set("ageMonths")} type="number" />
          <EditRow label="Sample count" value={f.sampleCount} onChange={set("sampleCount")} type="number" />
        </div>

        <div className="grid grid-cols-2 gap-3">
          <EditRow label="City" value={f.city} onChange={set("city")} />
          <EditRow label="TB district" value={f.tbDistrict} onChange={set("tbDistrict")} />
          <EditRow label="District" value={f.district} onChange={set("district")} />
          <EditRow label="Treatment unit" value={f.treatmentUnit} onChange={set("treatmentUnit")} />
        </div>

        <EditRow
          label="Specimen kinds (comma-separated)"
          value={f.specimenKinds}
          onChange={set("specimenKinds")}
          placeholder="SPUTUM, SWAB_1"
        />
        <EditRow label="Specimen other" value={f.specimenOther} onChange={set("specimenOther")} />

        <div className="grid grid-cols-2 gap-3">
          <Field label="Pickup kind">
            <Select value={f.pickupKind} onChange={(e) => set("pickupKind")(e.target.value)}>
              <option value="">—</option>
              <option value="HOUSE">HOUSE</option>
              <option value="HOSPITAL">HOSPITAL</option>
            </Select>
          </Field>
          <EditRow label="Pickup name" value={f.pickupName} onChange={set("pickupName")} />
          <EditRow label="Father name" value={f.fatherName} onChange={set("fatherName")} />
          <EditRow label="Father mobile" value={f.fatherMobile} onChange={set("fatherMobile")} />
          <EditRow label="Mother name" value={f.motherName} onChange={set("motherName")} />
          <EditRow label="Mother mobile" value={f.motherMobile} onChange={set("motherMobile")} />
          <EditRow label="Guardian name" value={f.guardianName} onChange={set("guardianName")} />
          <EditRow label="Guardian mobile" value={f.guardianMobile} onChange={set("guardianMobile")} />
        </div>

        <div className="border-t border-line pt-4">
          <h3 className="mb-2 text-sm font-semibold text-ink">
            Legs &amp; verification photos
          </h3>
          <p className="mb-3 text-xs text-ink-soft">
            Add or correct any stage — including its box, sample and signature
            photos. A stage is created automatically if you add a photo to it.
          </p>
          <LegsPanel sampleId={sample.id} onError={onError} />
        </div>
      </div>
    </SlideOver>
  );
}

function SamplesTab({ onError }: { onError: (m: string) => void }) {
  const [samples, setSamples] = useState<DevSample[]>([]);
  const [q, setQ] = useState("");
  const [loading, setLoading] = useState(true);
  const [editing, setEditing] = useState<DevSample | null>(null);

  const load = useCallback(
    (query?: string) => {
      setLoading(true);
      devApi<DevSample[]>("/dev/samples", { query: { q: query } })
        .then(setSamples)
        .catch((err) => onError(msg(err, "Could not load samples")))
        .finally(() => setLoading(false));
    },
    [onError],
  );

  useEffect(() => load(), [load]);

  return (
    <>
      <form
        onSubmit={(e) => {
          e.preventDefault();
          load(q);
        }}
        className="mb-3 flex gap-2"
      >
        <Input
          value={q}
          onChange={(e) => setQ(e.target.value)}
          placeholder="Search QR, patient, Nikshay ID, city or TB district…"
        />
        <Button type="submit" variant="secondary">
          Search
        </Button>
      </form>

      {loading ? (
        <div className="flex justify-center py-16">
          <Spinner className="size-6 text-accent" />
        </div>
      ) : samples.length === 0 ? (
        <Card className="p-6 text-center text-sm text-ink-soft">
          No samples found.
        </Card>
      ) : (
        <Card className="divide-y divide-line">
          {samples.map((s) => (
            <button
              key={s.id}
              onClick={() => setEditing(s)}
              className="flex w-full items-center gap-3 px-4 py-3 text-left hover:bg-muted"
            >
              <div className="min-w-0 flex-1">
                <p className="truncate text-sm font-medium text-ink">
                  {s.patientName || "(no name)"}{" "}
                  <span className="font-mono text-xs text-ink-faint">
                    {s.qrCode}
                  </span>
                </p>
                <p className="truncate text-xs text-ink-soft">
                  {[s.city, s.tbDistrict || s.district].filter(Boolean).join(" · ") ||
                    "—"}{" "}
                  · {s.courier?.name ?? "no courier"} · {s._count.legs} leg(s)
                </p>
              </div>
              <Badge tone={STATUS_TONE[s.status] ?? "neutral"}>{s.status}</Badge>
            </button>
          ))}
        </Card>
      )}

      {editing && (
        <SampleEditor
          sample={editing}
          onClose={() => setEditing(null)}
          onSaved={() => load(q)}
          onDeleted={() => load(q)}
          onError={onError}
        />
      )}
    </>
  );
}

/* ─────────────────────────────── users ─────────────────────────────── */

const ROLES: Role[] = ["ADMIN", "STAFF", "COURIER", "DEVELOPER"];

function UsersTab({ onError }: { onError: (m: string) => void }) {
  const [users, setUsers] = useState<DevUser[]>([]);
  const [loading, setLoading] = useState(true);
  const [busyId, setBusyId] = useState<string | null>(null);

  const load = useCallback(() => {
    setLoading(true);
    devApi<DevUser[]>("/dev/users")
      .then(setUsers)
      .catch((err) => onError(msg(err, "Could not load users")))
      .finally(() => setLoading(false));
  }, [onError]);

  useEffect(load, [load]);

  async function patch(id: string, body: Partial<DevUser>) {
    setBusyId(id);
    try {
      await devApi(`/dev/users/${id}`, { method: "PATCH", body });
      load();
    } catch (err) {
      onError(msg(err, "Could not update user"));
    } finally {
      setBusyId(null);
    }
  }

  async function remove(u: DevUser) {
    if (!confirm(`Delete ${u.name} (${u.email})? This cannot be undone.`)) return;
    setBusyId(u.id);
    try {
      await devApi(`/dev/users/${u.id}`, { method: "DELETE" });
      load();
    } catch (err) {
      onError(msg(err, "Could not delete user"));
    } finally {
      setBusyId(null);
    }
  }

  if (loading) {
    return (
      <div className="flex justify-center py-16">
        <Spinner className="size-6 text-accent" />
      </div>
    );
  }

  return (
    <Card className="divide-y divide-line">
      {users.map((u) => (
        <div key={u.id} className="flex flex-wrap items-center gap-3 px-4 py-3">
          <div className="min-w-0 flex-1">
            <p className="truncate text-sm font-medium text-ink">
              {u.name}{" "}
              {u.isVerified ? (
                <Badge tone="ok">verified</Badge>
              ) : (
                <Badge tone="warn">pending</Badge>
              )}
            </p>
            <p className="truncate text-xs text-ink-soft">
              {u.email} · {u._count.samples} sample(s)
            </p>
          </div>

          <Select
            value={u.role}
            disabled={busyId === u.id}
            onChange={(e) => patch(u.id, { role: e.target.value as Role })}
            className="w-40"
          >
            {ROLES.map((r) => (
              <option key={r} value={r}>
                {ROLE_LABEL[r]}
              </option>
            ))}
          </Select>

          <Button
            size="sm"
            variant={u.isVerified ? "secondary" : "primary"}
            loading={busyId === u.id}
            onClick={() => patch(u.id, { isVerified: !u.isVerified })}
          >
            {u.isVerified ? "Revoke" : "Approve"}
          </Button>
          <Button
            size="sm"
            variant="ghost"
            onClick={() => remove(u)}
            className="text-danger"
          >
            Delete
          </Button>
        </div>
      ))}
    </Card>
  );
}

/* ─────────────────────────────── labs ─────────────────────────────── */

function LabEditor({
  lab,
  onClose,
  onSaved,
  onError,
}: {
  lab: DevLab;
  onClose: () => void;
  onSaved: () => void;
  onError: (m: string) => void;
}) {
  const [lat, setLat] = useState(lab.latitude?.toString() ?? "");
  const [lng, setLng] = useState(lab.longitude?.toString() ?? "");
  const [address, setAddress] = useState(lab.address ?? "");
  const [busy, setBusy] = useState(false);

  async function save() {
    setBusy(true);
    try {
      await devApi(`/dev/labs/${lab.id}`, {
        method: "PATCH",
        body: {
          latitude: lat.trim() === "" ? undefined : Number(lat),
          longitude: lng.trim() === "" ? undefined : Number(lng),
          address,
        },
      });
      onSaved();
      onClose();
    } catch (err) {
      onError(msg(err, "Could not save lab"));
    } finally {
      setBusy(false);
    }
  }

  return (
    <Modal open onClose={onClose} title={`Edit ${lab.name}`}>
      <div className="space-y-4">
        <div className="grid grid-cols-2 gap-3">
          <Field label="Latitude">
            <Input value={lat} onChange={(e) => setLat(e.target.value)} placeholder="19.0176" />
          </Field>
          <Field label="Longitude">
            <Input value={lng} onChange={(e) => setLng(e.target.value)} placeholder="72.8562" />
          </Field>
        </div>
        <Field label="Address">
          <Input value={address} onChange={(e) => setAddress(e.target.value)} />
        </Field>
        <div className="flex justify-end gap-2">
          <Button variant="secondary" onClick={onClose}>
            Cancel
          </Button>
          <Button onClick={save} loading={busy}>
            Save
          </Button>
        </div>
      </div>
    </Modal>
  );
}

function LabsTab({ onError }: { onError: (m: string) => void }) {
  const [cities, setCities] = useState<DevCity[]>([]);
  const [loading, setLoading] = useState(true);
  const [editing, setEditing] = useState<DevLab | null>(null);

  const load = useCallback(() => {
    setLoading(true);
    devApi<DevCity[]>("/dev/labs")
      .then(setCities)
      .catch((err) => onError(msg(err, "Could not load labs")))
      .finally(() => setLoading(false));
  }, [onError]);

  useEffect(load, [load]);

  if (loading) {
    return (
      <div className="flex justify-center py-16">
        <Spinner className="size-6 text-accent" />
      </div>
    );
  }

  return (
    <>
      <div className="grid gap-3 md:grid-cols-2">
        {cities.map((city) => (
          <Card key={city.id} className="p-4">
            <h3 className="mb-2 font-medium text-ink">{city.name}</h3>
            {city.labs.length === 0 ? (
              <p className="text-xs text-ink-faint">No labs.</p>
            ) : (
              <ul className="space-y-1.5">
                {city.labs.map((lab) => {
                  const located = lab.latitude != null && lab.longitude != null;
                  return (
                    <li
                      key={lab.id}
                      className="flex items-center justify-between gap-2 rounded-lg border border-line px-3 py-2"
                    >
                      <div className="min-w-0">
                        <p className="truncate text-sm font-medium text-ink">
                          {lab.name}
                        </p>
                        <p className="truncate text-xs text-ink-soft">
                          {located ? (
                            <>
                              {lab.latitude!.toFixed(4)}, {lab.longitude!.toFixed(4)}
                            </>
                          ) : (
                            <span className="text-danger">No location set</span>
                          )}
                        </p>
                      </div>
                      <button
                        onClick={() => setEditing(lab)}
                        className="shrink-0 text-xs font-medium text-accent hover:underline"
                      >
                        Edit
                      </button>
                    </li>
                  );
                })}
              </ul>
            )}
          </Card>
        ))}
      </div>

      {editing && (
        <LabEditor
          lab={editing}
          onClose={() => setEditing(null)}
          onSaved={load}
          onError={onError}
        />
      )}
    </>
  );
}

/* ─────────────────────────────── console ─────────────────────────────── */

type Tab = "samples" | "users" | "labs";

function DevConsole({ onLock }: { onLock: () => void }) {
  const [tab, setTab] = useState<Tab>("samples");
  const [error, setError] = useState<string | null>(null);

  // A 401 anywhere means the dev session lapsed — devApi already cleared the
  // token, so re-lock the console.
  const onError = useCallback(
    (m: string) => {
      setError(m);
      if (!getDevToken()) onLock();
    },
    [onLock],
  );

  const tabs: { key: Tab; label: string }[] = [
    { key: "samples", label: "Samples" },
    { key: "users", label: "Users" },
    { key: "labs", label: "IRL labs" },
  ];

  return (
    <>
      <PageHeader
        title="Dev Team"
        description="Ground-truth editing. Every change here is written to the audit log."
        actions={
          <Button
            variant="secondary"
            size="sm"
            onClick={() => {
              setDevToken(null);
              onLock();
            }}
          >
            Lock console
          </Button>
        }
      />

      <div className="mb-4 flex gap-1 border-b border-line">
        {tabs.map((t) => (
          <button
            key={t.key}
            onClick={() => {
              setError(null);
              setTab(t.key);
            }}
            className={
              tab === t.key
                ? "border-b-2 border-accent px-4 py-2 text-sm font-medium text-accent"
                : "px-4 py-2 text-sm font-medium text-ink-soft hover:text-ink"
            }
          >
            {t.label}
          </button>
        ))}
      </div>

      {error && (
        <div className="mb-3">
          <ErrorNote message={error} />
        </div>
      )}

      {tab === "samples" && <SamplesTab onError={onError} />}
      {tab === "users" && <UsersTab onError={onError} />}
      {tab === "labs" && <LabsTab onError={onError} />}
    </>
  );
}

/* ─────────────────────────────── page ─────────────────────────────── */

function DevContent() {
  // Start locked on the server / first paint; read the token after mount so SSR
  // and the client agree.
  const [unlocked, setUnlocked] = useState(false);
  useEffect(() => {
    setUnlocked(getDevToken() !== null);
  }, []);

  if (!unlocked) {
    return (
      <>
        <PageHeader
          title="Dev Team"
          description="Restricted developer console."
        />
        <DevGate onUnlocked={() => setUnlocked(true)} />
      </>
    );
  }
  return <DevConsole onLock={() => setUnlocked(false)} />;
}

export default function DevPage() {
  return (
    <AppShell>
      <DevContent />
    </AppShell>
  );
}
