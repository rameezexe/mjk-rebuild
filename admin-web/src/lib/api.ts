export const API_BASE =
  process.env.NEXT_PUBLIC_API_BASE ?? "http://localhost:3000/api";

const TOKEN_KEY = "mjk.token";

export function getToken(): string | null {
  if (typeof window === "undefined") return null;
  return window.localStorage.getItem(TOKEN_KEY);
}

export function setToken(token: string | null) {
  if (typeof window === "undefined") return;
  if (token) window.localStorage.setItem(TOKEN_KEY, token);
  else window.localStorage.removeItem(TOKEN_KEY);
}

export class ApiError extends Error {
  constructor(
    public status: number,
    message: string,
  ) {
    super(message);
  }
}

interface RequestOptions {
  method?: string;
  body?: unknown;
  /** FormData bypasses JSON encoding (file uploads). */
  form?: FormData;
  query?: Record<string, string | number | boolean | undefined>;
}

export async function api<T>(
  path: string,
  options: RequestOptions = {},
): Promise<T> {
  const { method = "GET", body, form, query } = options;

  const url = new URL(`${API_BASE}${path}`);
  if (query) {
    for (const [key, value] of Object.entries(query)) {
      if (value !== undefined && value !== "") {
        url.searchParams.set(key, String(value));
      }
    }
  }

  const headers: Record<string, string> = {};
  const token = getToken();
  if (token) headers.Authorization = `Bearer ${token}`;
  if (body !== undefined) headers["Content-Type"] = "application/json";

  // Only a *lapsed* session should bounce to the login screen. A 401 with no
  // token simply means "not signed in", which is the normal state on public
  // pages like /set-password — redirecting there would break the reset link.
  const hadToken = token !== null;

  const res = await fetch(url.toString(), {
    method,
    headers,
    body: form ?? (body !== undefined ? JSON.stringify(body) : undefined),
  });

  if (res.status === 401) {
    setToken(null);
    if (hadToken && typeof window !== "undefined") {
      const path = window.location.pathname;
      const isPublic = ["/login", "/set-password"].some((p) =>
        path.startsWith(p),
      );
      if (!isPublic) window.location.href = "/login";
    }
    throw new ApiError(401, "Session expired");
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
