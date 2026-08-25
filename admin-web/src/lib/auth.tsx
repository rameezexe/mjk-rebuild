"use client";

import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useState,
  type ReactNode,
} from "react";
import { api, setToken } from "./api";
import type { CurrentUser } from "./types";

interface LoginResponse {
  accessToken: string;
  user: { id: string; name: string; email: string; role: CurrentUser["role"] };
}

interface AuthValue {
  user: CurrentUser | null;
  name: string | null;
  loading: boolean;
  isAdmin: boolean;
  login: (email: string, password: string) => Promise<void>;
  logout: () => void;
}

const AuthContext = createContext<AuthValue | null>(null);
const NAME_KEY = "mjk.name";

export function AuthProvider({ children }: { children: ReactNode }) {
  const [user, setUser] = useState<CurrentUser | null>(null);
  const [name, setName] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);

  // Restore the session on first paint: the token alone isn't trusted, /auth/me
  // re-checks it against the database so revoked accounts are logged out.
  useEffect(() => {
    let active = true;
    api<CurrentUser>("/auth/me")
      .then((me) => {
        if (!active) return;
        setUser(me);
        setName(window.localStorage.getItem(NAME_KEY));
      })
      .catch(() => {
        if (active) setUser(null);
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, []);

  const login = useCallback(async (email: string, password: string) => {
    const res = await api<LoginResponse>("/auth/login", {
      method: "POST",
      body: { email, password },
    });
    setToken(res.accessToken);
    window.localStorage.setItem(NAME_KEY, res.user.name);
    setName(res.user.name);
    setUser({
      id: res.user.id,
      email: res.user.email,
      role: res.user.role,
      isVerified: true,
    });
  }, []);

  const logout = useCallback(() => {
    setToken(null);
    window.localStorage.removeItem(NAME_KEY);
    setUser(null);
    setName(null);
    window.location.href = "/login";
  }, []);

  const value = useMemo<AuthValue>(
    () => ({
      user,
      name,
      loading,
      isAdmin: user?.role === "ADMIN",
      login,
      logout,
    }),
    [user, name, loading, login, logout],
  );

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
}

export function useAuth() {
  const ctx = useContext(AuthContext);
  if (!ctx) throw new Error("useAuth must be used inside AuthProvider");
  return ctx;
}
