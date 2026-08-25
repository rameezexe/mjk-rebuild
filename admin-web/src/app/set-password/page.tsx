"use client";

import { useRouter, useSearchParams } from "next/navigation";
import { Suspense, useEffect, useState, type FormEvent } from "react";
import { Button, Card, ErrorNote, Field, Input, Spinner } from "@/components/ui";
import { api } from "@/lib/api";

interface TokenInfo {
  email: string;
  name: string;
}

function SetPasswordForm() {
  const params = useSearchParams();
  const router = useRouter();
  const token = params.get("token") ?? "";

  const [info, setInfo] = useState<TokenInfo | null>(null);
  const [checking, setChecking] = useState(true);
  const [linkError, setLinkError] = useState<string | null>(null);

  const [password, setPassword] = useState("");
  const [confirm, setConfirm] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [done, setDone] = useState(false);

  useEffect(() => {
    if (!token) {
      setLinkError("This link is missing its token.");
      setChecking(false);
      return;
    }
    api<TokenInfo>(`/auth/password-token/${encodeURIComponent(token)}`)
      .then(setInfo)
      .catch((err) =>
        setLinkError(
          err instanceof Error ? err.message : "This link is no longer valid.",
        ),
      )
      .finally(() => setChecking(false));
  }, [token]);

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    if (password !== confirm) {
      setError("The two passwords do not match.");
      return;
    }
    setBusy(true);
    setError(null);
    try {
      await api("/auth/set-password", {
        method: "POST",
        body: { token, password },
      });
      setDone(true);
      setTimeout(() => router.replace("/login"), 2500);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not set password");
    } finally {
      setBusy(false);
    }
  }

  if (checking) {
    return (
      <div className="flex justify-center py-10">
        <Spinner className="size-6 text-accent" />
      </div>
    );
  }

  if (linkError) {
    return (
      <Card className="p-5">
        <ErrorNote message={linkError} />
        <p className="mt-3 text-sm text-ink-soft">
          Use “Forgot password” on the sign-in page to request a new link.
        </p>
        <Button
          variant="secondary"
          className="mt-4 w-full"
          onClick={() => router.replace("/login")}
        >
          Back to sign in
        </Button>
      </Card>
    );
  }

  if (done) {
    return (
      <Card className="p-6 text-center">
        <p className="text-lg font-semibold text-ink">Password set</p>
        <p className="mt-1 text-sm text-ink-soft">
          Taking you to the sign-in page…
        </p>
      </Card>
    );
  }

  return (
    <Card className="p-5">
      <p className="mb-1 text-sm text-ink-soft">Reset the password for</p>
      <p className="mb-4 font-medium text-ink">
        {info?.name}{" "}
        <span className="font-normal text-ink-soft">({info?.email})</span>
      </p>

      <form onSubmit={onSubmit} className="space-y-4">
        <Field label="New password" hint="At least 8 characters">
          <Input
            type="password"
            autoComplete="new-password"
            required
            minLength={8}
            autoFocus
            value={password}
            onChange={(e) => setPassword(e.target.value)}
          />
        </Field>

        <Field label="Confirm password">
          <Input
            type="password"
            autoComplete="new-password"
            required
            value={confirm}
            onChange={(e) => setConfirm(e.target.value)}
          />
        </Field>

        {error && <ErrorNote message={error} />}

        <Button type="submit" loading={busy} className="w-full">
          Set password
        </Button>
      </form>
    </Card>
  );
}

export default function SetPasswordPage() {
  return (
    <div className="flex min-h-dvh items-center justify-center px-4 py-10">
      <div className="w-full max-w-sm">
        <div className="mb-6 flex flex-col items-center gap-3 text-center">
          <span className="grid size-11 place-items-center rounded-xl bg-accent text-lg font-bold text-on-accent">
            M
          </span>
          <h1 className="text-xl font-semibold tracking-tight text-ink">
            MJK Admin
          </h1>
        </div>

        <Suspense
          fallback={
            <div className="flex justify-center py-10">
              <Spinner className="size-6 text-accent" />
            </div>
          }
        >
          <SetPasswordForm />
        </Suspense>
      </div>
    </div>
  );
}
