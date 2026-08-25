"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { AppShell, PageHeader } from "@/components/shell";
import {
  Badge,
  Button,
  Card,
  EmptyState,
  ErrorNote,
  Field,
  Input,
  Modal,
  Select,
  SlideOver,
  Spinner,
} from "@/components/ui";
import { api } from "@/lib/api";
import { useAuth } from "@/lib/auth";
import type { Facility, Paginated } from "@/lib/types";

function ImportDialog({
  open,
  onClose,
  onDone,
}: {
  open: boolean;
  onClose: () => void;
  onDone: () => void;
}) {
  const [file, setFile] = useState<File | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [result, setResult] = useState<{
    created: number;
    updated: number;
    skipped: number;
    unmappedColumns: string[];
    errors: { row: number; reason: string }[];
  } | null>(null);

  async function submit() {
    if (!file) return;
    setBusy(true);
    setError(null);
    const form = new FormData();
    form.append("file", file);
    try {
      setResult(await api("/facilities/import", { method: "POST", form }));
      onDone();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Import failed");
    } finally {
      setBusy(false);
    }
  }

  function reset() {
    setResult(null);
    setFile(null);
    setError(null);
    onClose();
  }

  return (
    <Modal open={open} onClose={reset} title="Import facilities">
      {result ? (
        <div className="space-y-4">
          <div className="grid grid-cols-3 gap-2 text-center">
            <Card className="p-3">
              <p className="text-lg font-semibold text-ok">{result.created}</p>
              <p className="text-xs text-ink-soft">Created</p>
            </Card>
            <Card className="p-3">
              <p className="text-lg font-semibold text-accent">
                {result.updated}
              </p>
              <p className="text-xs text-ink-soft">Updated</p>
            </Card>
            <Card className="p-3">
              <p className="text-lg font-semibold text-warn">{result.skipped}</p>
              <p className="text-xs text-ink-soft">Skipped</p>
            </Card>
          </div>
          {result.errors.length > 0 && (
            <div className="max-h-40 overflow-y-auto rounded-lg bg-warn-soft p-3 text-xs text-warn">
              {result.errors.map((e) => (
                <p key={e.row}>
                  Row {e.row}: {e.reason}
                </p>
              ))}
            </div>
          )}
          <div className="flex justify-end">
            <Button onClick={reset}>Done</Button>
          </div>
        </div>
      ) : (
        <div className="space-y-4">
          <p className="text-sm text-ink-soft">
            Upload an .xlsx or .csv of health facilities. Rows are matched on
            HFID; rows without an HFID or name are skipped.
          </p>
          <Field label="File">
            <Input
              type="file"
              accept=".xlsx,.csv"
              onChange={(e) => setFile(e.target.files?.[0] ?? null)}
              className="file:mr-3 file:rounded-md file:border-0 file:bg-muted file:px-3 file:py-1 file:text-sm file:text-ink"
            />
          </Field>
          {error && <ErrorNote message={error} />}
          <div className="flex justify-end gap-2">
            <Button variant="secondary" onClick={reset}>
              Cancel
            </Button>
            <Button onClick={submit} loading={busy} disabled={!file}>
              Import
            </Button>
          </div>
        </div>
      )}
    </Modal>
  );
}

/** Editable columns, in the order they appear in the form. */
const FORM_FIELDS = [
  ["name", "Name", true],
  ["type", "Type", false],
  // Geography, widest first. The hub is MJK's own transport grouping and does
  // not come from the Nikshay facility list, so it is free text.
  ["state", "State", false],
  ["district", "District", false],
  ["tbUnitName", "TB unit", false],
  ["hub", "Hub", false],
  ["address", "Address", false],
  ["contact", "Contact number", false],
  ["contactPersonName", "Contact person", false],
  ["contactPersonDesignation", "Designation", false],
  ["staffEmail", "Staff email", false],
] as const;

type FormField = (typeof FORM_FIELDS)[number][0];

const SUGGESTION_LIST: Partial<Record<FormField, string>> = {
  type: "facility-types",
  state: "facility-states",
  district: "facility-districts",
  tbUnitName: "facility-tbunits",
  hub: "facility-hubs",
};

function FacilityForm({
  open,
  facility,
  options,
  onClose,
  onSaved,
}: {
  open: boolean;
  /** null = create a new facility; otherwise edit this one. */
  facility: Facility | null;
  options: { states: string[]; districts: string[]; tbUnits: string[]; hubs: string[]; types: string[] } | null;
  onClose: () => void;
  onSaved: (hfid: number) => void;
}) {
  const [hfid, setHfid] = useState("");
  const [values, setValues] = useState<Record<FormField, string>>(
    {} as Record<FormField, string>,
  );
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (!open) return;
    setError(null);
    setHfid(facility ? String(facility.hfid) : "");
    setValues(
      Object.fromEntries(
        FORM_FIELDS.map(([key]) => [key, facility?.[key] ?? ""]),
      ) as Record<FormField, string>,
    );
  }, [open, facility]);

  const set = (key: FormField, v: string) =>
    setValues((prev) => ({ ...prev, [key]: v }));

  async function submit() {
    const name = values.name?.trim();
    if (!name) {
      setError("Name is required.");
      return;
    }
    if (!facility && !/^\d+$/.test(hfid.trim())) {
      setError("HFID is required and must be a number.");
      return;
    }

    // Send blanks as null so clearing a field actually clears it, rather than
    // storing an empty string that then reads as a value everywhere else.
    const body: Record<string, string | number | null> = {};
    for (const [key] of FORM_FIELDS) {
      const v = values[key]?.trim() ?? "";
      if (facility) {
        if (v !== (facility[key] ?? "")) body[key] = v || null;
      } else if (v) {
        body[key] = v;
      }
    }

    setBusy(true);
    setError(null);
    try {
      if (facility) {
        if (Object.keys(body).length === 0) {
          onClose();
          return;
        }
        await api(`/facilities/${facility.hfid}`, {
          method: "PATCH",
          body,
        });
        onSaved(facility.hfid);
      } else {
        const created = await api<Facility>("/facilities", {
          method: "POST",
          body: { ...body, hfid: Number(hfid.trim()) },
        });
        onSaved(created.hfid);
      }
      onClose();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not save");
    } finally {
      setBusy(false);
    }
  }

  return (
    <Modal
      open={open}
      onClose={onClose}
      title={facility ? `Edit ${facility.name}` : "Add facility"}
    >
      <div className="space-y-4">
        <datalist id="facility-districts">
          {options?.districts.map((d) => (
            <option key={d} value={d} />
          ))}
        </datalist>
        <datalist id="facility-types">
          {options?.types.map((t) => (
            <option key={t} value={t} />
          ))}
        </datalist>
        <datalist id="facility-states">
          {options?.states.map((v) => (
            <option key={v} value={v} />
          ))}
        </datalist>
        <datalist id="facility-tbunits">
          {options?.tbUnits.map((v) => (
            <option key={v} value={v} />
          ))}
        </datalist>
        <datalist id="facility-hubs">
          {options?.hubs.map((v) => (
            <option key={v} value={v} />
          ))}
        </datalist>

        <Field
          label="HFID"
          hint={
            facility
              ? "The health facility ID cannot be changed."
              : "The government health facility ID. Must be unique."
          }
        >
          <Input
            value={hfid}
            inputMode="numeric"
            disabled={!!facility}
            onChange={(e) => setHfid(e.target.value)}
            placeholder="e.g. 123456"
          />
        </Field>

        <div className="grid gap-3 sm:grid-cols-2">
          {FORM_FIELDS.map(([key, label, required]) => (
            <div key={key} className={key === "address" ? "sm:col-span-2" : ""}>
              <Field label={required ? `${label} *` : label}>
                <Input
                  value={values[key] ?? ""}
                  onChange={(e) => set(key, e.target.value)}
                  // Suggest what other facilities already use, so the same
                  // TB unit does not end up spelled three ways.
                  list={SUGGESTION_LIST[key]}
                  type={key === "staffEmail" ? "email" : "text"}
                />
              </Field>
            </div>
          ))}
        </div>

        <p className="text-xs text-ink-faint">
          Location coordinates are not set here — they are captured
          automatically the first time a courier confirms arrival on site.
        </p>

        {error && <ErrorNote message={error} />}

        <div className="flex justify-end gap-2">
          <Button variant="secondary" onClick={onClose}>
            Cancel
          </Button>
          <Button onClick={submit} loading={busy}>
            {facility ? "Save changes" : "Add facility"}
          </Button>
        </div>
      </div>
    </Modal>
  );
}

function FacilitiesContent() {
  const { isAdmin } = useAuth();
  const [search, setSearch] = useState("");
  const [state, setState] = useState("");
  const [district, setDistrict] = useState("");
  const [tbUnitName, setTbUnitName] = useState("");
  const [hub, setHub] = useState("");
  const [type, setType] = useState("");
  const [page, setPage] = useState(1);
  const [data, setData] = useState<Paginated<Facility> | null>(null);
  const [options, setOptions] = useState<{
    states: string[];
    districts: string[];
    tbUnits: string[];
    hubs: string[];
    types: string[];
  } | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [selected, setSelected] = useState<Facility | null>(null);
  const [importOpen, setImportOpen] = useState(false);
  const [formOpen, setFormOpen] = useState(false);
  const [editing, setEditing] = useState<Facility | null>(null);
  const [deleting, setDeleting] = useState(false);
  const debounce = useRef<ReturnType<typeof setTimeout> | null>(null);

  const loadOptions = useCallback(() => {
    api<{ states: string[]; districts: string[]; tbUnits: string[]; hubs: string[]; types: string[] }>("/facilities/filter-options")
      .then(setOptions)
      .catch(() => undefined);
  }, []);

  const load = useCallback(() => {
    setLoading(true);
    api<Paginated<Facility>>("/facilities", {
      query: { search, state, district, tbUnitName, hub, type, page, limit: 25 },
    })
      .then((res) => {
        setData(res);
        setError(null);
      })
      .catch((err) =>
        setError(err instanceof Error ? err.message : "Could not load"),
      )
      .finally(() => setLoading(false));
  }, [search, state, district, tbUnitName, hub, type, page]);

  useEffect(() => {
    if (debounce.current) clearTimeout(debounce.current);
    debounce.current = setTimeout(load, search ? 300 : 0);
    return () => {
      if (debounce.current) clearTimeout(debounce.current);
    };
  }, [load, search]);

  useEffect(loadOptions, [loadOptions]);

  useEffect(
    () => setPage(1),
    [search, state, district, tbUnitName, hub, type],
  );

  function open(hfid: number) {
    api<Facility>(`/facilities/${hfid}`)
      .then(setSelected)
      .catch(() => undefined);
  }

  function startAdd() {
    setEditing(null);
    setFormOpen(true);
  }

  function startEdit(f: Facility) {
    setEditing(f);
    setFormOpen(true);
  }

  /** A new district or type typed into the form should appear in the filters. */
  function afterSave(hfid: number) {
    load();
    loadOptions();
    open(hfid);
  }

  async function remove(f: Facility) {
    if (
      !window.confirm(
        `Delete ${f.name} (HFID ${f.hfid})? This cannot be undone.`,
      )
    ) {
      return;
    }
    setDeleting(true);
    setError(null);
    try {
      await api(`/facilities/${f.hfid}`, { method: "DELETE" });
      setSelected(null);
      load();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not delete");
    } finally {
      setDeleting(false);
    }
  }

  return (
    <>
      <PageHeader
        title="Facilities"
        description={
          data ? `${data.total.toLocaleString()} health facilities` : undefined
        }
        actions={
          isAdmin ? (
            <div className="flex gap-2">
              <Button variant="secondary" onClick={() => setImportOpen(true)}>
                Import
              </Button>
              <Button onClick={startAdd}>Add facility</Button>
            </div>
          ) : undefined
        }
      />

      <Card className="mb-4 p-3">
        <div className="flex flex-col gap-2 sm:flex-row sm:flex-wrap">
          <Input
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Search name, address, TB unit, hub or HFID"
            aria-label="Search facilities"
            className="sm:min-w-56 sm:flex-1"
          />
          <Select
            value={state}
            onChange={(e) => setState(e.target.value)}
            aria-label="Filter by state"
            className="sm:w-36"
          >
            <option value="">All states</option>
            {options?.states.map((v) => (
              <option key={v} value={v}>
                {v}
              </option>
            ))}
          </Select>
          <Select
            value={district}
            onChange={(e) => setDistrict(e.target.value)}
            aria-label="Filter by district"
            className="sm:w-40"
          >
            <option value="">All districts</option>
            {options?.districts.map((d) => (
              <option key={d} value={d}>
                {d}
              </option>
            ))}
          </Select>
          <Select
            value={tbUnitName}
            onChange={(e) => setTbUnitName(e.target.value)}
            aria-label="Filter by TB unit"
            className="sm:w-40"
          >
            <option value="">All TB units</option>
            {options?.tbUnits.map((v) => (
              <option key={v} value={v}>
                {v}
              </option>
            ))}
          </Select>
          <Select
            value={hub}
            onChange={(e) => setHub(e.target.value)}
            aria-label="Filter by hub"
            className="sm:w-36"
          >
            <option value="">All hubs</option>
            {options?.hubs.map((v) => (
              <option key={v} value={v}>
                {v}
              </option>
            ))}
          </Select>
          <Select
            value={type}
            onChange={(e) => setType(e.target.value)}
            aria-label="Filter by type"
            className="sm:w-36"
          >
            <option value="">Any type</option>
            {options?.types.map((t) => (
              <option key={t} value={t}>
                {t}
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
            icon="🏥"
            title="No facilities found"
            hint="Try a different search, or import the facility list."
          />
        ) : (
          <ul className="divide-y divide-line">
            {data?.items.map((f) => (
              <li key={f.hfid}>
                <button
                  onClick={() => open(f.hfid)}
                  className="flex w-full items-center gap-3 px-4 py-3 text-left hover:bg-muted"
                >
                  <div className="min-w-0 flex-1">
                    <div className="flex flex-wrap items-center gap-x-2">
                      <span className="font-mono text-xs text-ink-soft">
                        {f.hfid}
                      </span>
                      <span className="truncate font-medium text-ink">
                        {f.name}
                      </span>
                      {f.addedByRider && <Badge tone="accent">Rider ★</Badge>}
                    </div>
                    <p className="mt-0.5 truncate text-xs text-ink-soft">
                      {[f.state, f.district, f.tbUnitName, f.hub]
                        .filter(Boolean)
                        .join(" · ")}
                    </p>
                  </div>
                  {f.type && <Badge tone="neutral">{f.type}</Badge>}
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
        title={selected?.name ?? ""}
        subtitle={selected ? `HFID ${selected.hfid}` : undefined}
      >
        {selected && (
          <div className="space-y-5">
            <div className="flex flex-wrap items-center gap-2">
              {selected.type && <Badge tone="accent">{selected.type}</Badge>}
              {selected.district && (
                <Badge tone="neutral">{selected.district}</Badge>
              )}
              {isAdmin && (
                <div className="ml-auto flex gap-2">
                  <Button
                    size="sm"
                    variant="secondary"
                    onClick={() => startEdit(selected)}
                  >
                    Edit
                  </Button>
                  <Button
                    size="sm"
                    variant="ghost"
                    loading={deleting}
                    onClick={() => remove(selected)}
                  >
                    Delete
                  </Button>
                </div>
              )}
            </div>

            <dl className="space-y-3 text-sm">
              {(
                [
                  ["Address", selected.address],
                  ["Contact", selected.contact],
                  ["State", selected.state],
                  ["District", selected.district],
                  ["TB unit", selected.tbUnitName],
                  ["Hub", selected.hub],
                  [
                    "Contact person",
                    [selected.contactPersonName, selected.contactPersonDesignation]
                      .filter(Boolean)
                      .join(" · "),
                  ],
                  ["Staff email", selected.staffEmail],
                ] as const
              ).map(([label, value]) => (
                <div key={label}>
                  <dt className="text-xs text-ink-faint">{label}</dt>
                  <dd className="text-ink">{value || "—"}</dd>
                </div>
              ))}
            </dl>
          </div>
        )}
      </SlideOver>

      <ImportDialog
        open={importOpen}
        onClose={() => setImportOpen(false)}
        onDone={() => {
          load();
          loadOptions();
        }}
      />

      <FacilityForm
        open={formOpen}
        facility={editing}
        options={options}
        onClose={() => setFormOpen(false)}
        onSaved={afterSave}
      />
    </>
  );
}

export default function FacilitiesPage() {
  return (
    <AppShell>
      <FacilitiesContent />
    </AppShell>
  );
}
