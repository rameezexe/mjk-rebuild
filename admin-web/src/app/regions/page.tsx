"use client";

import { useCallback, useEffect, useState } from "react";
import { AppShell, PageHeader } from "@/components/shell";
import { Button, Card, ErrorNote, Input, Spinner } from "@/components/ui";
import { api } from "@/lib/api";
import type { ProgrammeCity } from "@/lib/types";

function CloseIcon() {
  return (
    <svg width="12" height="12" viewBox="0 0 24 24" fill="none">
      <path
        d="M18 6 6 18M6 6l12 12"
        stroke="currentColor"
        strokeWidth="3"
        strokeLinecap="round"
      />
    </svg>
  );
}

/** One city: its districts, plus inline add/remove. */
function CityCard({
  city,
  onChanged,
  onError,
}: {
  city: ProgrammeCity;
  onChanged: () => void;
  onError: (msg: string) => void;
}) {
  const [name, setName] = useState("");
  const [busy, setBusy] = useState(false);

  async function addDistrict() {
    const value = name.trim();
    if (!value) return;
    setBusy(true);
    try {
      await api(`/transport/geography/cities/${city.id}/districts`, {
        method: "POST",
        body: { name: value },
      });
      setName("");
      onChanged();
    } catch (err) {
      onError(err instanceof Error ? err.message : "Could not add district");
    } finally {
      setBusy(false);
    }
  }

  async function removeDistrict(id: number) {
    try {
      await api(`/transport/geography/districts/${id}`, { method: "DELETE" });
      onChanged();
    } catch (err) {
      onError(err instanceof Error ? err.message : "Could not remove district");
    }
  }

  async function removeCity() {
    if (!confirm(`Delete ${city.name} and its districts?`)) return;
    try {
      await api(`/transport/geography/cities/${city.id}`, { method: "DELETE" });
      onChanged();
    } catch (err) {
      onError(err instanceof Error ? err.message : "Could not delete city");
    }
  }

  return (
    <Card className="p-4">
      <div className="mb-3 flex items-start justify-between gap-2">
        <div>
          <h3 className="font-medium text-ink">{city.name}</h3>
          <p className="text-xs text-ink-soft">
            {city.districts.length} district
            {city.districts.length === 1 ? "" : "s"}
          </p>
        </div>
        <button
          onClick={removeCity}
          className="text-xs text-ink-faint hover:text-danger"
          aria-label={`Delete ${city.name}`}
        >
          Delete city
        </button>
      </div>

      <p className="mb-1.5 text-xs font-semibold tracking-wide text-ink-soft uppercase">
        Districts
      </p>
      {city.districts.length === 0 ? (
        <p className="mb-3 text-xs text-ink-faint">No districts yet.</p>
      ) : (
        <div className="mb-3 flex flex-wrap gap-1.5">
          {city.districts.map((d) => (
            <span
              key={d.id}
              className="inline-flex items-center gap-1 rounded-full bg-accent-soft py-0.5 pr-1 pl-2 text-xs text-accent"
            >
              {d.name}
              <button
                onClick={() => removeDistrict(d.id)}
                aria-label={`Remove ${d.name}`}
                className="rounded-full p-0.5 hover:bg-accent/20"
              >
                <CloseIcon />
              </button>
            </span>
          ))}
        </div>
      )}

      <div className="flex gap-2">
        <Input
          value={name}
          onChange={(e) => setName(e.target.value)}
          placeholder="Add a district"
          onKeyDown={(e) => e.key === "Enter" && addDistrict()}
          className="py-1.5 text-sm"
        />
        <Button
          size="sm"
          onClick={addDistrict}
          loading={busy}
          disabled={!name.trim()}
        >
          Add
        </Button>
      </div>
    </Card>
  );
}

function CitiesContent() {
  const [cities, setCities] = useState<ProgrammeCity[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [newCity, setNewCity] = useState("");
  const [busy, setBusy] = useState(false);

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

  async function addCity() {
    const value = newCity.trim();
    if (!value) return;
    setBusy(true);
    try {
      await api("/transport/geography/cities", {
        method: "POST",
        body: { name: value },
      });
      setNewCity("");
      load();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not add city");
    } finally {
      setBusy(false);
    }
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
        title="Cities & districts"
        description="The geography MJK Staff pick from in the app. Add a district to a city and it appears in the app's dropdowns straight away."
      />

      {error && <ErrorNote message={error} />}

      <Card className="mb-4 p-3">
        <div className="flex flex-col gap-2 sm:flex-row">
          <Input
            value={newCity}
            onChange={(e) => setNewCity(e.target.value)}
            placeholder="New city name"
            onKeyDown={(e) => e.key === "Enter" && addCity()}
          />
          <Button onClick={addCity} loading={busy} disabled={!newCity.trim()}>
            Add city
          </Button>
        </div>
      </Card>

      {cities.length === 0 ? (
        <Card className="p-6 text-center text-sm text-ink-soft">
          No cities yet — add one above.
        </Card>
      ) : (
        <div className="grid gap-3 md:grid-cols-2">
          {cities.map((city) => (
            <CityCard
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

export default function CitiesPage() {
  return (
    <AppShell>
      <CitiesContent />
    </AppShell>
  );
}
