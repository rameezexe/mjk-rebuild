"use client";

import { useCallback, useEffect, useState } from "react";
import { AppShell, PageHeader } from "@/components/shell";
import {
  Badge,
  Button,
  Card,
  EmptyState,
  ErrorNote,
  Modal,
  Select,
  SlideOver,
  Spinner,
} from "@/components/ui";
import { api } from "@/lib/api";
import { useAuth } from "@/lib/auth";
import { ROLE_LABEL } from "@/lib/types";
import type { ManagedUser, Region, Role } from "@/lib/types";

function RegionPicker({
  user,
  regions,
  onClose,
  onSaved,
}: {
  user: ManagedUser | null;
  regions: Region[];
  onClose: () => void;
  onSaved: () => void;
}) {
  const [selected, setSelected] = useState<number[]>([]);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    setSelected(user?.regions.map((r) => r.id) ?? []);
    setError(null);
  }, [user]);

  if (!user) return null;

  const toggle = (id: number) =>
    setSelected((s) => (s.includes(id) ? s.filter((x) => x !== id) : [...s, id]));

  async function save() {
    setBusy(true);
    try {
      await api(`/users/${user!.id}/regions`, {
        method: "PUT",
        body: { regionIds: selected },
      });
      onSaved();
      onClose();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not save");
    } finally {
      setBusy(false);
    }
  }

  return (
    <Modal open={!!user} onClose={onClose} title={`Regions for ${user.name}`}>
      <div className="space-y-4">
        <p className="text-sm text-ink-soft">
          This staff member sees only patients in districts mapped to the
          selected regions.
        </p>

        <div className="max-h-72 space-y-1 overflow-y-auto">
          {regions.map((r) => {
            const districts = (
              r as Region & { districts?: { district: string }[] }
            ).districts;
            return (
              <label
                key={r.id}
                className="flex cursor-pointer items-start gap-3 rounded-lg px-2 py-2 hover:bg-muted"
              >
                <input
                  type="checkbox"
                  checked={selected.includes(r.id)}
                  onChange={() => toggle(r.id)}
                  className="mt-1 size-4 accent-[var(--color-accent)]"
                />
                <span className="min-w-0">
                  <span className="block text-sm text-ink">{r.name}</span>
                  <span className="block truncate text-xs text-ink-faint">
                    {districts?.length
                      ? districts.map((d) => d.district).join(", ")
                      : "No districts mapped — sees no patients"}
                  </span>
                </span>
              </label>
            );
          })}
        </div>

        {selected.length === 0 && (
          <p className="rounded-lg bg-warn-soft px-3 py-2 text-xs text-warn">
            With no regions selected this user will not see any patients.
          </p>
        )}

        {error && <ErrorNote message={error} />}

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

function UsersContent() {
  const { user: me } = useAuth();
  const [users, setUsers] = useState<ManagedUser[]>([]);
  const [regions, setRegions] = useState<Region[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [editing, setEditing] = useState<ManagedUser | null>(null);
  const [detail, setDetail] = useState<ManagedUser | null>(null);
  const [busyId, setBusyId] = useState<string | null>(null);

  const load = useCallback(() => {
    Promise.all([api<ManagedUser[]>("/users"), api<Region[]>("/regions")])
      .then(([u, r]) => {
        setUsers(u);
        setRegions(r);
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

  const setVerified = (u: ManagedUser, isVerified: boolean) =>
    act(u.id, () =>
      api(`/users/${u.id}/verify`, { method: "PATCH", body: { isVerified } }),
    );

  const setRole = (u: ManagedUser, role: Role) =>
    act(u.id, () =>
      api(`/users/${u.id}/role`, { method: "PATCH", body: { role } }),
    );

  if (loading) {
    return (
      <div className="flex justify-center py-20">
        <Spinner className="size-6 text-accent" />
      </div>
    );
  }

  const pending = users.filter((u) => !u.isVerified);
  const active = users.filter((u) => u.isVerified);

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
            {u.regions.length
              ? u.regions.map((r) => r.name).join(", ")
              : "No regions assigned"}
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
            <Button
              size="sm"
              variant="secondary"
              onClick={() => setEditing(u)}
              disabled={busyId === u.id}
            >
              Regions
            </Button>
            {u.isVerified ? (
              <>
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
                    onClick={() => setVerified(u, false)}
                  >
                    Revoke
                  </Button>
                )}
              </>
            ) : (
              <Button
                size="sm"
                loading={busyId === u.id}
                onClick={() => setVerified(u, true)}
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
        description={`${active.length} active · ${pending.length} awaiting approval`}
      />

      {error && <ErrorNote message={error} />}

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
          <EmptyState title="No active users yet" />
        ) : (
          <ul className="divide-y divide-line">{active.map(row)}</ul>
        )}
      </Card>

      <RegionPicker
        user={editing}
        regions={regions}
        onClose={() => setEditing(null)}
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
                Regions
              </p>
              {detail.regions.length ? (
                <div className="flex flex-wrap gap-1.5">
                  {detail.regions.map((r) => (
                    <Badge key={r.id} tone="accent">
                      {r.name}
                    </Badge>
                  ))}
                </div>
              ) : (
                <p className="text-sm text-ink-faint">
                  None — this user sees no patients.
                </p>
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
                    <dt className="text-xs text-ink-soft">
                      Samples collected
                    </dt>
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
