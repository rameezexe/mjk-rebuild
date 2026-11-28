"use client";

import { useCallback, useEffect, useRef, useState, type ChangeEvent } from "react";
import { AppShell, PageHeader } from "@/components/shell";
import {
  Button,
  Card,
  ErrorNote,
  Field,
  Input,
  Modal,
  Spinner,
} from "@/components/ui";
import { api } from "@/lib/api";
import { parseCoords } from "@/lib/coords";
import { parseCsv } from "@/lib/csv";
import type { IrlLab, ProgrammeCity } from "@/lib/types";

interface ImportRow {
  name: string;
  city: string;
  latitude: number;
  longitude: number;
  address?: string;
}

/** Turns a parsed CSV into lab rows, collecting a reason for each bad line.
 *  Accepts either latitude+longitude columns, or a single location/maps column
 *  holding a Google Maps link or "lat, lng". */
function rowsFromCsv(records: Record<string, string>[]): {
  rows: ImportRow[];
  errors: string[];
} {
  const rows: ImportRow[] = [];
  const errors: string[] = [];
  records.forEach((r, i) => {
    const line = i + 2; // +1 header, +1 to 1-index
    const name = r.name || r.lab || r["lab name"] || "";
    const city = r.city || "";
    if (!name || !city) {
      errors.push(`Row ${line}: missing name or city`);
      return;
    }
    let lat: number | null = null;
    let lng: number | null = null;
    if (r.latitude && r.longitude) {
      lat = Number(r.latitude);
      lng = Number(r.longitude);
    } else {
      const loc = r.location || r.maps || r.link || r.coordinates || "";
      const parsed = parseCoords(loc);
      if (parsed) {
        lat = parsed.lat;
        lng = parsed.lng;
      }
    }
    if (
      lat == null ||
      lng == null ||
      Number.isNaN(lat) ||
      Number.isNaN(lng) ||
      Math.abs(lat) > 90 ||
      Math.abs(lng) > 180
    ) {
      errors.push(`Row ${line} (${name}): no valid location`);
      return;
    }
    rows.push({ name, city, latitude: lat, longitude: lng, address: r.address || undefined });
  });
  return { rows, errors };
}

/** Add or edit an IRL lab: name, address, and a location pasted as a Google
 *  Maps link or bare coordinates. */
function LabDialog({
  open,
  cityId,
  lab,
  onClose,
  onDone,
  onError,
}: {
  open: boolean;
  cityId: number;
  lab: IrlLab | null;
  onClose: () => void;
  onDone: () => void;
  onError: (msg: string) => void;
}) {
  const [name, setName] = useState("");
  const [address, setAddress] = useState("");
  const [location, setLocation] = useState("");
  const [busy, setBusy] = useState(false);

  // Reset the fields whenever the dialog opens for a different lab.
  const key = `${open}-${lab?.id ?? "new"}`;
  const [seededKey, setSeededKey] = useState("");
  if (open && key !== seededKey) {
    setSeededKey(key);
    setName(lab?.name ?? "");
    setAddress(lab?.address ?? "");
    setLocation(
      lab?.latitude != null && lab?.longitude != null
        ? `${lab.latitude}, ${lab.longitude}`
        : "",
    );
  }

  const coords = parseCoords(location);

  async function save() {
    if (!name.trim() || !coords) return;
    setBusy(true);
    try {
      const body = {
        name: name.trim(),
        address: address.trim() || undefined,
        latitude: coords.lat,
        longitude: coords.lng,
      };
      if (lab) {
        await api(`/transport/geography/labs/${lab.id}`, {
          method: "PATCH",
          body,
        });
      } else {
        await api(`/transport/geography/cities/${cityId}/labs`, {
          method: "POST",
          body,
        });
      }
      onDone();
      onClose();
    } catch (err) {
      onError(err instanceof Error ? err.message : "Could not save lab");
    } finally {
      setBusy(false);
    }
  }

  return (
    <Modal open={open} onClose={onClose} title={lab ? "Edit IRL lab" : "Add IRL lab"}>
      <div className="space-y-4">
        <Field label="Lab name">
          <Input
            value={name}
            onChange={(e) => setName(e.target.value)}
            placeholder="e.g. IRL Mumbai — Sewri"
            autoFocus
          />
        </Field>

        <Field label="Address (optional)">
          <Input
            value={address}
            onChange={(e) => setAddress(e.target.value)}
            placeholder="Street, area"
          />
        </Field>

        <Field label="Location">
          <Input
            value={location}
            onChange={(e) => setLocation(e.target.value)}
            placeholder="Paste a Google Maps link or 19.0421, 72.8401"
          />
          <p className="mt-1 text-xs">
            {location.trim() === "" ? (
              <span className="text-ink-faint">
                Open the lab in Google Maps → Share → copy link, and paste it
                here. Or paste the coordinates directly.
              </span>
            ) : coords ? (
              <span className="text-ok">
                Detected: {coords.lat.toFixed(5)}, {coords.lng.toFixed(5)} ✓
              </span>
            ) : (
              <span className="text-danger">
                Couldn’t find coordinates. Paste the full Google Maps link or
                “lat, lng”.
              </span>
            )}
          </p>
        </Field>

        <div className="flex justify-end gap-2">
          <Button variant="secondary" onClick={onClose}>
            Cancel
          </Button>
          <Button onClick={save} loading={busy} disabled={!name.trim() || !coords}>
            {lab ? "Save" : "Add lab"}
          </Button>
        </div>
      </div>
    </Modal>
  );
}

/** One city and the IRL labs a courier can drop samples at within it. */
function CityLabs({
  city,
  onChanged,
  onError,
}: {
  city: ProgrammeCity;
  onChanged: () => void;
  onError: (msg: string) => void;
}) {
  const [labDialog, setLabDialog] = useState<{ lab: IrlLab | null } | null>(
    null,
  );

  async function removeLab(lab: IrlLab) {
    if (!confirm(`Remove ${lab.name}?`)) return;
    try {
      await api(`/transport/geography/labs/${lab.id}`, { method: "DELETE" });
      onChanged();
    } catch (err) {
      onError(err instanceof Error ? err.message : "Could not remove lab");
    }
  }

  return (
    <Card className="p-4">
      <div className="mb-3 flex items-center justify-between gap-2">
        <div>
          <h3 className="font-medium text-ink">{city.name}</h3>
          <p className="text-xs text-ink-soft">
            {city.labs.length} lab{city.labs.length === 1 ? "" : "s"}
          </p>
        </div>
        <button
          onClick={() => setLabDialog({ lab: null })}
          className="text-xs font-medium text-accent hover:underline"
        >
          + Add lab
        </button>
      </div>

      {city.labs.length === 0 ? (
        <p className="text-xs text-ink-faint">
          No labs yet — add one so MJK Staff in {city.name} can drop samples here.
        </p>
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
                        {lab.address ? ` · ${lab.address}` : ""}
                      </>
                    ) : (
                      <span className="text-danger">No location set</span>
                    )}
                  </p>
                </div>
                <div className="flex shrink-0 gap-2 text-xs">
                  <button
                    onClick={() => setLabDialog({ lab })}
                    className="text-accent hover:underline"
                  >
                    Edit
                  </button>
                  <button
                    onClick={() => removeLab(lab)}
                    className="text-ink-faint hover:text-danger"
                  >
                    Remove
                  </button>
                </div>
              </li>
            );
          })}
        </ul>
      )}

      <LabDialog
        open={labDialog !== null}
        cityId={city.id}
        lab={labDialog?.lab ?? null}
        onClose={() => setLabDialog(null)}
        onDone={onChanged}
        onError={onError}
      />
    </Card>
  );
}

function LabsContent() {
  const [cities, setCities] = useState<ProgrammeCity[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [importing, setImporting] = useState(false);
  const [importMsg, setImportMsg] = useState<string | null>(null);
  const fileInput = useRef<HTMLInputElement>(null);

  const load = useCallback(() => {
    api<ProgrammeCity[]>("/transport/geography/cities")
      .then((c) => {
        setCities(c);
        setError(null);
      })
      .catch((err) =>
        setError(err instanceof Error ? err.message : "Could not load"),
      )
      .finally(() => setLoading(false));
  }, []);

  useEffect(load, [load]);

  async function onFile(e: ChangeEvent<HTMLInputElement>) {
    const file = e.target.files?.[0];
    e.target.value = ""; // allow re-picking the same file
    if (!file) return;
    setImporting(true);
    setImportMsg(null);
    setError(null);
    try {
      const { rows, errors } = rowsFromCsv(parseCsv(await file.text()));
      if (rows.length === 0) {
        setError(
          `No valid rows found. ${errors.slice(0, 3).join("; ")}${errors.length > 3 ? "…" : ""}`,
        );
        return;
      }
      const res = await api<{ added: number; skipped: number }>(
        "/transport/geography/labs/import",
        { method: "POST", body: { rows } },
      );
      const bits = [`Added ${res.added}`];
      if (res.skipped) bits.push(`skipped ${res.skipped} duplicate${res.skipped === 1 ? "" : "s"}`);
      if (errors.length) bits.push(`${errors.length} row${errors.length === 1 ? "" : "s"} had no valid location`);
      setImportMsg(bits.join(" · "));
      load();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Import failed");
    } finally {
      setImporting(false);
    }
  }

  function downloadTemplate() {
    const csv =
      "name,city,latitude,longitude,address\n" +
      "IRL Sewri,Mumbai,19.0176,72.8562,Sewri\n" +
      "IRL Andheri,Mumbai,19.1197,72.8468,\n";
    const url = URL.createObjectURL(new Blob([csv], { type: "text/csv;charset=utf-8;" }));
    const a = document.createElement("a");
    a.href = url;
    a.download = "irl-labs-template.csv";
    a.click();
    URL.revokeObjectURL(url);
  }

  if (loading) {
    return (
      <div className="flex justify-center py-20">
        <Spinner className="size-6 text-accent" />
      </div>
    );
  }

  return (
    <>
      <PageHeader
        title="IRL labs"
        description="The drop-off labs for each city. MJK Staff only see the labs of the city they are collecting in, and the app routes them to the nearest one. Every lab needs a location — labs without one are hidden from the app."
        actions={
          <div className="flex items-center gap-2">
            <input
              ref={fileInput}
              type="file"
              accept=".csv,text/csv"
              className="hidden"
              onChange={onFile}
            />
            <Button
              variant="secondary"
              onClick={() => fileInput.current?.click()}
              loading={importing}
            >
              Import CSV
            </Button>
          </div>
        }
      />

      {error && <ErrorNote message={error} />}

      <Card className="mb-4 p-3">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <p className="text-xs text-ink-soft">
            Bulk-add labs from a CSV with columns{" "}
            <code className="text-ink">name, city, latitude, longitude, address</code>{" "}
            (address optional). Or use a single <code className="text-ink">location</code>{" "}
            column with a Google Maps link. New cities are created automatically;
            duplicate lab names in a city are skipped.
          </p>
          <button
            onClick={downloadTemplate}
            className="shrink-0 text-xs font-medium text-accent hover:underline"
          >
            Download template
          </button>
        </div>
        {importMsg && <p className="mt-2 text-xs text-ok">{importMsg}</p>}
      </Card>

      {cities.length === 0 ? (
        <Card className="p-6 text-center text-sm text-ink-soft">
          No cities yet. Add cities on the Cities &amp; districts page first.
        </Card>
      ) : (
        <div className="grid gap-3 md:grid-cols-2">
          {cities.map((city) => (
            <CityLabs
              key={city.id}
              city={city}
              onChanged={load}
              onError={setError}
            />
          ))}
        </div>
      )}
    </>
  );
}

export default function LabsPage() {
  return (
    <AppShell>
      <LabsContent />
    </AppShell>
  );
}
