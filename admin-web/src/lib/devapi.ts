// A deliberately separate client for the Dev Team console. It never touches the
// admin's own "mjk.token", and — unlike the shared api() — it never redirects on
// a 401. A lapsed dev session just re-shows the gate inside the page; it must not
// throw the admin back to /login. The token lives in sessionStorage, so it dies
// with the tab: closing the browser re-locks the console.
import { ApiError, API_BASE } from "./api";

const DEV_TOKEN_KEY = "mjk.devtoken";

export function getDevToken(): string | null {
  if (typeof window === "undefined") return null;
  return window.sessionStorage.getItem(DEV_TOKEN_KEY);
}

export function setDevToken(token: string | null) {
  if (typeof window === "undefined") return;
  if (token) window.sessionStorage.setItem(DEV_TOKEN_KEY, token);
  else window.sessionStorage.removeItem(DEV_TOKEN_KEY);
}

interface DevRequestOptions {
  method?: string;
  body?: unknown;
  query?: Record<string, string | number | boolean | undefined>;
}

export async function devApi<T>(
  path: string,
  options: DevRequestOptions = {},
): Promise<T> {
  const { method = "GET", body, query } = options;

  const url = new URL(`${API_BASE}${path}`);
  if (query) {
    for (const [key, value] of Object.entries(query)) {
      if (value !== undefined && value !== "") {
        url.searchParams.set(key, String(value));
      }
    }
  }

  const headers: Record<string, string> = {};
  const token = getDevToken();
  if (token) headers.Authorization = `Bearer ${token}`;
  if (body !== undefined) headers["Content-Type"] = "application/json";

  const res = await fetch(url.toString(), {
    method,
    headers,
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });

  if (res.status === 401) {
    // Drop the stale dev token but do NOT redirect — the page re-shows the gate.
    setDevToken(null);
    throw new ApiError(401, "Developer session expired — sign in again.");
  }

  if (!res.ok) {
    let message = `Request failed (${res.status})`;
    try {
      const data = await res.json();
      const raw = (data as { message?: string | string[] }).message;
      if (Array.isArray(raw)) message = raw.join(", ");
      else if (raw) message = raw;
    } catch {
      /* non-JSON error body — keep the generic message */
    }
    throw new ApiError(res.status, message);
  }

  if (res.status === 204) return undefined as T;
  return (await res.json()) as T;
}

/** Multipart upload with the dev token. Content-Type is left to the browser so
 *  it sets the multipart boundary. Same no-redirect 401 behaviour as devApi. */
export async function devUpload<T>(
  path: string,
  form: FormData,
  query?: Record<string, string | undefined>,
): Promise<T> {
  const url = new URL(`${API_BASE}${path}`);
  if (query) {
    for (const [k, v] of Object.entries(query)) {
      if (v !== undefined && v !== "") url.searchParams.set(k, v);
    }
  }
  const headers: Record<string, string> = {};
  const token = getDevToken();
  if (token) headers.Authorization = `Bearer ${token}`;

  const res = await fetch(url.toString(), { method: "POST", headers, body: form });
  if (res.status === 401) {
    setDevToken(null);
    throw new ApiError(401, "Developer session expired — sign in again.");
  }
  if (!res.ok) {
    let message = `Upload failed (${res.status})`;
    try {
      const data = await res.json();
      const raw = (data as { message?: string | string[] }).message;
      if (Array.isArray(raw)) message = raw.join(", ");
      else if (raw) message = raw;
    } catch {
      /* keep generic */
    }
    throw new ApiError(res.status, message);
  }
  return (await res.json()) as T;
}

/** Log in with the developer account. Rejects any non-DEVELOPER login so an
 *  ordinary admin password cannot open the console. */
export async function devLogin(email: string, password: string): Promise<void> {
  const res = await fetch(`${API_BASE}/auth/login`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ email, password }),
  });
  if (!res.ok) {
    let message = "Invalid developer credentials";
    try {
      const data = await res.json();
      const raw = (data as { message?: string | string[] }).message;
      if (Array.isArray(raw)) message = raw.join(", ");
      else if (raw) message = raw;
    } catch {
      /* keep generic */
    }
    throw new ApiError(res.status, message);
  }
  const data = (await res.json()) as {
    accessToken: string;
    user: { role: string };
  };
  if (data.user.role !== "DEVELOPER") {
    throw new ApiError(403, "That account is not a developer account.");
  }
  setDevToken(data.accessToken);
}
