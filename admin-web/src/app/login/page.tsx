"use client";

import { useRouter } from "next/navigation";
import { useEffect, useState, type FormEvent } from "react";
import { Button, Card, ErrorNote, Field, Input, Modal } from "@/components/ui";
import { api } from "@/lib/api";
import { useAuth } from "@/lib/auth";

export default function LoginPage() {
  const { user, loading, login } = useAuth();
  const router = useRouter();

  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [forgotOpen, setForgotOpen] = useState(false);
  const [forgotEmail, setForgotEmail] = useState("");
  const [forgotBusy, setForgotBusy] = useState(false);
  const [forgotDone, setForgotDone] = useState<string | null>(null);

  async function requestReset() {
    setForgotBusy(true);
    try {
      const res = await api<{ message: string }>("/auth/forgot-password", {
        method: "POST",
        body: { email: forgotEmail },
      });
      setForgotDone(res.message);
    } catch {
      // The endpoint is deliberately uniform; show the same reassurance.
      setForgotDone(
        "If that email is registered, a link to set a password has been sent.",
      );
    } finally {
      setForgotBusy(false);
    }
  }

  useEffect(() => {
    if (!loading && user) router.replace("/");
  }, [loading, user, router]);

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      await login(email, password);
      router.replace("/");
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not sign in");
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="flex min-h-dvh items-center justify-center px-4 py-10">
      <div className="w-full max-w-sm">
        <div className="mb-6 flex flex-col items-center gap-3 text-center">
          <span className="grid size-11 place-items-center rounded-xl bg-accent text-lg font-bold text-on-accent">
            M
          </span>
          <div>
            <h1 className="text-xl font-semibold tracking-tight text-ink">
              MJK Admin
            </h1>
            <p className="mt-1 text-sm text-ink-soft">
              Sign in to manage the TB programme
            </p>
          </div>
        </div>

        <Card className="p-5">
          <form onSubmit={onSubmit} className="space-y-4">
            <Field label="Email">
              <Input
                type="email"
                autoComplete="email"
                required
                autoFocus
                value={email}
                onChange={(e) => setEmail(e.target.value)}
                placeholder="you@example.org"
              />
            </Field>

            <Field label="Password">
              <Input
                type="password"
                autoComplete="current-password"
                required
                value={password}
                onChange={(e) => setPassword(e.target.value)}
                placeholder="••••••••"
              />
            </Field>

            {error && <ErrorNote message={error} />}

            <Button type="submit" loading={busy} className="w-full">
              Sign in
            </Button>

            <button
              type="button"
              onClick={() => {
                setForgotEmail(email);
                setForgotDone(null);
                setForgotOpen(true);
              }}
              className="w-full text-center text-sm text-accent hover:underline"
            >
              Forgot password?
            </button>
          </form>
        </Card>

        <Modal
          open={forgotOpen}
          onClose={() => setForgotOpen(false)}
          title="Set or reset your password"
        >
          {forgotDone ? (
            <div className="space-y-4">
              <p className="text-sm text-ink">{forgotDone}</p>
              <p className="text-xs text-ink-faint">
                Not received it? Ask an administrator to send you a link directly.
              </p>
              <div className="flex justify-end">
                <Button onClick={() => setForgotOpen(false)}>Close</Button>
              </div>
            </div>
          ) : (
            <div className="space-y-4">
              <p className="text-sm text-ink-soft">
                Enter your email and we will send a link to set a new password.
                Accounts moved over from the old app use this to choose a
                password for the first time.
              </p>
              <Field label="Email">
                <Input
                  type="email"
                  value={forgotEmail}
                  onChange={(e) => setForgotEmail(e.target.value)}
                  placeholder="you@example.org"
                />
              </Field>
              <div className="flex justify-end gap-2">
                <Button
                  variant="secondary"
                  onClick={() => setForgotOpen(false)}
                >
                  Cancel
                </Button>
                <Button
                  onClick={requestReset}
                  loading={forgotBusy}
                  disabled={!forgotEmail.includes("@")}
                >
                  Send link
                </Button>
              </div>
            </div>
          )}
        </Modal>

        <p className="mt-4 text-center text-xs text-ink-faint">
          New accounts need administrator approval before first sign in.
        </p>
      </div>
    </div>
  );
}
