"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import { AppShell, PageHeader } from "@/components/shell";
import {
  Badge,
  Button,
  Card,
  EmptyState,
  ErrorNote,
  Input,
  Modal,
  Select,
  SlideOver,
  Spinner,
} from "@/components/ui";
import { api } from "@/lib/api";
import { useAuth } from "@/lib/auth";
import { ROLE_LABEL } from "@/lib/types";
import type { ManagedUser, ProgrammeCity, Role } from "@/lib/types";

/** "Mumbai: Andheri West, Dadar · Chennai: Chennai East" — grouped by city. */
function geoSummary(tbDistricts: ManagedUser["tbDistricts"]): string {
  if (!tbDistricts.length) return "No city / district assigned";
  const byCity = new Map<string, string[]>();
  for (const d of tbDistricts) {
    const list = byCity.get(d.city.name) ?? [];
    list.push(d.name);
    byCity.set(d.city.name, list);
  }
  return [...byCity.entries()]
    .map(([city, ds]) => `${city}: ${ds.join(", ")}`)
    .join(" · ");
}

/**
 * Pick one or more districts (grouped by their city) for a user. Used both to
 * approve a pending user and to edit an active one — the parent decides which
 * call to make. A district always belongs to a city, so this can only ever
 * produce city+district pairs, never a district alone.
 */
function CityDistrictPicker({
  user,
  cities,
  mode,
  onClose,
  onSaved,
}: {
  user: ManagedUser | null;
  cities: ProgrammeCity[];
  mode: "approve" | "edit";
  onClose: () => void;
  onSaved: () => void;
}) {
  const [selected, setSelected] = useState<number[]>([]);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    setSelected(user?.tbDistricts.map((d) => d.id) ?? []);
    setError(null);
  }, [user]);

  if (!user) return null;

  const toggle = (id: number) =>
    setSelected((s) => (s.includes(id) ? s.filter((x) => x !== id) : [...s, id]));

  async function save() {
    if (selected.length === 0) {
      setError("Select at least one city and district.");
      return;
    }
    setBusy(true);
    try {
      if (mode === "approve") {
        await api(`/users/${user!.id}/verify`, {
          method: "PATCH",
          body: { isVerified: true, tbDistrictIds: selected },
        });
      } else {
        await api(`/users/${user!.id}/districts`, {
          method: "PUT",
          body: { tbDistrictIds: selected },
        });
      }
      onSaved();
      onClose();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not save");
    } finally {
      setBusy(false);
    }
  }

  return (
    <Modal
      open={!!user}
      onClose={onClose}
      title={
        mode === "approve"
          ? `Approve ${user.name}`
          : `City & district for ${user.name}`
      }
    >
      <div className="space-y-4">
        <p className="text-sm text-ink-soft">
          {mode === "approve"
            ? "Assign at least one city and district to approve this account."
            : "Assign the cities and districts for this account."}
        </p>

        <div className="max-h-80 space-y-3 overflow-y-auto">
          {cities.length === 0 && (
            <p className="text-sm text-ink-faint">
              No cities defined yet — add them under Cities &amp; districts.
            </p>
          )}
          {cities.map((c) => (
            <div key={c.id}>
              <p className="mb-1 text-xs font-semibold tracking-wide text-ink-soft uppercase">
                {c.name}
              </p>
              {c.districts.length === 0 ? (
                <p className="px-2 text-xs text-ink-faint">No districts yet.</p>
              ) : (
                <div className="grid grid-cols-1 gap-0.5 sm:grid-cols-2">
                  {c.districts.map((d) => (
                    <label
                      key={d.id}
                      className="flex cursor-pointer items-center gap-2 rounded-lg px-2 py-1.5 hover:bg-muted"
                    >
                      <input
                        type="checkbox"
                        checked={selected.includes(d.id)}
                        onChange={() => toggle(d.id)}
                        className="size-4 accent-[var(--color-accent)]"
                      />
                      <span className="text-sm text-ink">{d.name}</span>
                    </label>
                  ))}
                </div>
              )}
            </div>
          ))}
        </div>

        {error && <ErrorNote message={error} />}

        <div className="flex items-center justify-between gap-2">
          <span className="text-xs text-ink-faint">
            {selected.length} selected
          </span>
          <div className="flex gap-2">
            <Button variant="secondary" onClick={onClose}>
              Cancel
            </Button>
            <Button onClick={save} loading={busy} disabled={selected.length === 0}>
              {mode === "approve" ? "Approve" : "Save"}
            </Button>
          </div>
        </div>
      </div>
    </Modal>
  );
}

function UsersContent() {
  const { user: me } = useAuth();
  const [users, setUsers] = useState<ManagedUser[]>([]);
  const [cities, setCities] = useState<ProgrammeCity[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [query, setQuery] = useState("");
  // The picker target, plus whether opening it approves or just edits geography.
  const [assigning, setAssigning] = useState<{
    user: ManagedUser;
    mode: "approve" | "edit";
  } | null>(null);
  const [detail, setDetail] = useState<ManagedUser | null>(null);
  const [busyId, setBusyId] = useState<string | null>(null);

  const load = useCallback(() => {
    Promise.all([
      api<ManagedUser[]>("/users"),
      api<ProgrammeCity[]>("/transport/geography/cities"),
    ])
      .then(([u, c]) => {
        setUsers(u);
        setCities(c);
        setError(null);
      })
      .catch((err) =>
        setError(err instanceof Error ? err.message : "Could not load"),
      )
      .finally(() => setLoading(false));
  }, []);

  useEffect(load, [load]);

  async function act(id: string, fn: () => Promise<unknown>) {
    setBusyId(id);
    try {
      await fn();
      load();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Action failed");
    } finally {
      setBusyId(null);
    }
  }

  const revoke = (u: ManagedUser) =>
    act(u.id, () =>
      api(`/users/${u.id}/verify`, {
        method: "PATCH",
        body: { isVerified: false },
      }),
    );

  const setRole = (u: ManagedUser, role: Role) =>
    act(u.id, () =>
      api(`/users/${u.id}/role`, { method: "PATCH", body: { role } }),
    );

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    if (!q) return users;
    return users.filter(
      (u) =>
        u.name.toLowerCase().includes(q) || u.email.toLowerCase().includes(q),
    );
  }, [users, query]);

  if (loading) {
    return (
      <div className="flex justify-center py-20">
        <Spinner className="size-6 text-accent" />
      </div>
    );
  }

  const pending = filtered.filter((u) => !u.isVerified);
  const active = filtered.filter((u) => u.isVerified);

  const row = (u: ManagedUser) => (
    <li key={u.id} className="flex flex-wrap items-center gap-3 px-4 py-3">
      <button
        onClick={() => setDetail(u)}
        className="flex min-w-0 flex-1 items-center gap-3 text-left"
      >
        <span className="grid size-9 shrink-0 place-items-center rounded-full bg-accent-soft text-xs font-semibold text-accent">
          {u.name
            .split(" ")
            .map((p) => p[0])
            .slice(0, 2)
            .join("")
            .toUpperCase()}
        </span>
        <span className="min-w-0">
          <span className="flex items-center gap-2">
            <span className="truncate font-medium text-ink">{u.name}</span>
            {u.role !== "STAFF" && (
              <Badge tone={u.role === "ADMIN" ? "accent" : "neutral"}>
                {ROLE_LABEL[u.role]}
              </Badge>
            )}
            {u.id === me?.id && <Badge tone="neutral">You</Badge>}
          </span>
          <span className="block truncate text-xs text-ink-soft">
            {u.email}
          </span>
          <span className="mt-0.5 block truncate text-xs text-ink-faint">
            {geoSummary(u.tbDistricts)}
          </span>
        </span>
      </button>

      <div className="flex flex-wrap items-center gap-2">
        {u.role === "DEVELOPER" ? (
          // A developer account is off-limits here — it can only be changed from
          // the Dev Team console. The server enforces this too.
          <Badge tone="neutral">Managed in Dev Team</Badge>
        ) : (
          <>
            {u.isVerified ? (
              <>
                <Button
                  size="sm"
                  variant="secondary"
                  onClick={() => setAssigning({ user: u, mode: "edit" })}
                  disabled={busyId === u.id}
                >
                  City / District
                </Button>
                {u.id !== me?.id && (
                  // Select is w-full by design; the wrapper constrains it here.
                  <div className="w-36">
                    <Select
                      value={u.role}
                      aria-label={`Role for ${u.name}`}
                      disabled={busyId === u.id}
                      onChange={(e) => setRole(u, e.target.value as Role)}
                      className="py-1.5 text-xs"
                    >
                      {(Object.keys(ROLE_LABEL) as Role[])
                        .filter((r) => r !== "DEVELOPER")
                        .filter((r) => r !== "STAFF" || u.role === "STAFF")
                        .map((r) => (
                          <option key={r} value={r}>
                            {ROLE_LABEL[r]}
                          </option>
                        ))}
                    </Select>
                  </div>
                )}
                {u.id !== me?.id && (
                  <Button
                    size="sm"
                    variant="ghost"
                    loading={busyId === u.id}
                    onClick={() => revoke(u)}
                  >
                    Revoke
                  </Button>
                )}
              </>
            ) : (
              <Button
                size="sm"
                disabled={busyId === u.id}
                onClick={() => setAssigning({ user: u, mode: "approve" })}
              >
                Approve
              </Button>
            )}
          </>
        )}
      </div>
    </li>
  );

  return (
    <>
      <PageHeader
        title="Users"
        description={`${users.filter((u) => u.isVerified).length} active · ${users.filter((u) => !u.isVerified).length} awaiting approval`}
      />

      {error && <ErrorNote message={error} />}

      <div className="mb-4">
        <Input
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          placeholder="Search by name or email…"
          aria-label="Search users"
        />
      </div>

      {pending.length > 0 && (
        <Card className="mb-4 overflow-hidden border-warn/40">
          <div className="border-b border-line bg-warn-soft px-4 py-2.5">
            <p className="text-sm font-medium text-warn">
              Awaiting approval — these people cannot sign in yet
            </p>
          </div>
          <ul className="divide-y divide-line">{pending.map(row)}</ul>
        </Card>
      )}

      <Card className="overflow-hidden">
        {active.length === 0 ? (
          <EmptyState
            title={query ? "No users match your search" : "No active users yet"}
          />
        ) : (
          <ul className="divide-y divide-line">{active.map(row)}</ul>
        )}
      </Card>

      <CityDistrictPicker
        user={assigning?.user ?? null}
        cities={cities}
        mode={assigning?.mode ?? "edit"}
        onClose={() => setAssigning(null)}
        onSaved={load}
      />

      <SlideOver
        open={!!detail}
        onClose={() => setDetail(null)}
        title={detail?.name ?? ""}
        subtitle={detail?.email}
      >
        {detail && (
          <div className="space-y-5">
            <div className="flex flex-wrap gap-2">
              <Badge tone={detail.role === "ADMIN" ? "accent" : "neutral"}>
                {ROLE_LABEL[detail.role]}
              </Badge>
              <Badge tone={detail.isVerified ? "ok" : "warn"}>
                {detail.isVerified ? "Active" : "Pending approval"}
              </Badge>
            </div>

            <div>
              <p className="mb-1.5 text-xs font-semibold tracking-wider text-ink-soft uppercase">
                Cities &amp; districts
              </p>
              {detail.tbDistricts.length ? (
                <div className="flex flex-wrap gap-1.5">
                  {detail.tbDistricts.map((d) => (
                    <Badge key={d.id} tone="accent">
                      {d.city.name}: {d.name}
                    </Badge>
                  ))}
                </div>
              ) : (
                <p className="text-sm text-ink-faint">None assigned.</p>
              )}
            </div>

            {detail._count && (
              <div>
                <p className="mb-1.5 text-xs font-semibold tracking-wider text-ink-soft uppercase">
                  Activity
                </p>
                <dl className="grid grid-cols-1 gap-2 text-center">
                  <Card className="p-3">
                    <dd className="text-lg font-semibold text-ink">
                      {detail._count.samples}
                    </dd>
                    <dt className="text-xs text-ink-soft">Samples collected</dt>
                  </Card>
                </dl>
              </div>
            )}

            <p className="text-xs text-ink-faint">
              Joined {new Date(detail.createdAt).toLocaleDateString()}
            </p>
          </div>
        )}
      </SlideOver>
    </>
  );
}

export default function UsersPage() {
  return (
    <AppShell>
      <UsersContent />
    </AppShell>
  );
}
