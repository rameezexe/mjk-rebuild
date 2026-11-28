"use client";

import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { useEffect, useState, type ReactNode } from "react";
import { useAuth } from "@/lib/auth";
import { ROLE_LABEL } from "@/lib/types";
import { Spinner, cn } from "./ui";

interface NavItem {
  href: string;
  label: string;
  icon: ReactNode;
  adminOnly?: boolean;
  /** Shown to the read-only VIEWER role (Share India). */
  viewer?: boolean;
}

const icon = (d: string) => (
  <svg width="18" height="18" viewBox="0 0 24 24" fill="none" aria-hidden>
    <path
      d={d}
      stroke="currentColor"
      strokeWidth="1.7"
      strokeLinecap="round"
      strokeLinejoin="round"
    />
  </svg>
);

const NAV: NavItem[] = [
  { href: "/", label: "Dashboard", viewer: true, icon: icon("M3 12h7V3H3v9Zm11 9h7v-9h-7v9ZM3 21h7v-6H3v6Zm11-12h7V3h-7v6Z") },
  { href: "/facilities", label: "Facilities", icon: icon("M3 21h18M5 21V7l7-4 7 4v14M10 21v-5h4v5") },
  { href: "/transport", label: "Status of samples collected and submitted", icon: icon("M3 17h2m14 0h2M5 17a2 2 0 1 0 4 0 2 2 0 0 0-4 0Zm10 0a2 2 0 1 0 4 0 2 2 0 0 0-4 0ZM3 17V7a1 1 0 0 1 1-1h9v11M13 9h4l3 4v4"), adminOnly: true, viewer: true },
  { href: "/transport/labels", label: "QR Labels", icon: icon("M4 5h16v6H4zM4 13h16v6H4zM7 8h1M7 16h1M11 8h6M11 16h6"), adminOnly: true },
  { href: "/users", label: "Users", icon: icon("M17 20v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2M9.5 10a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7ZM22 20v-2a4 4 0 0 0-3-3.9"), adminOnly: true },
  { href: "/regions", label: "Cities & districts", icon: icon("M12 21s7-6.3 7-11a7 7 0 1 0-14 0c0 4.7 7 11 7 11Zm0-8.5a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5Z"), adminOnly: true },
  { href: "/labs", label: "IRL labs", icon: icon("M9 3h6M10 3v5.5L5.6 16A2 2 0 0 0 7.3 19h9.4a2 2 0 0 0 1.7-3L14 8.5V3M8.5 14h7"), adminOnly: true },
  { href: "/dev", label: "Dev Team", icon: icon("M8 9l-4 3 4 3m8-6 4 3-4 3M14 5l-4 14"), adminOnly: true },
];

function ThemeToggle() {
  const [dark, setDark] = useState(false);

  useEffect(() => {
    const stored = window.localStorage.getItem("mjk.theme");
    const prefers =
      stored === "dark" ||
      (!stored && window.matchMedia("(prefers-color-scheme: dark)").matches);
    setDark(prefers);
    document.documentElement.classList.toggle("dark", prefers);
  }, []);

  const toggle = () => {
    const next = !dark;
    setDark(next);
    document.documentElement.classList.toggle("dark", next);
    window.localStorage.setItem("mjk.theme", next ? "dark" : "light");
  };

  return (
    <button
      onClick={toggle}
      aria-label={dark ? "Switch to light theme" : "Switch to dark theme"}
      className="rounded-lg p-2 text-ink-soft hover:bg-muted hover:text-ink"
    >
      {dark
        ? icon("M12 3v1m0 16v1m9-9h-1M4 12H3m15.4 6.4-.7-.7M6.3 6.3l-.7-.7m12.8 0-.7.7M6.3 17.7l-.7.7M16 12a4 4 0 1 1-8 0 4 4 0 0 1 8 0Z")
        : icon("M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8Z")}
    </button>
  );
}

export function AppShell({ children }: { children: ReactNode }) {
  const { user, name, loading, isAdmin, logout } = useAuth();
  const pathname = usePathname();
  const router = useRouter();
  const [collapsed, setCollapsed] = useState(false);
  const [mobileOpen, setMobileOpen] = useState(false);

  // VIEWER (read-only partner account) may open only the pages flagged
  // `viewer` in NAV -- exact paths, so /transport/labels stays out of reach.
  const path = pathname.length > 1 ? pathname.replace(/\/+$/, "") : pathname;
  const viewerBlocked =
    user?.role === "VIEWER" &&
    !NAV.some((item) => item.viewer && item.href === path);

  useEffect(() => {
    if (loading) return;
    if (!user) {
      router.replace("/login");
    } else if (user.role === "COURIER" && pathname !== "/facilities") {
      router.replace("/facilities");
    } else if (viewerBlocked) {
      router.replace("/");
    }
  }, [loading, user, pathname, router, viewerBlocked]);

  useEffect(() => {
    setCollapsed(window.localStorage.getItem("mjk.nav") === "collapsed");
  }, []);

  // Close the mobile drawer whenever navigation happens.
  useEffect(() => setMobileOpen(false), [pathname]);

  // Hold the spinner while a blocked viewer is redirected, so the page behind
  // never mounts and never fires requests the API would refuse anyway.
  if (loading || !user || viewerBlocked) {
    return (
      <div className="flex min-h-dvh items-center justify-center">
        <Spinner className="size-6 text-accent" />
      </div>
    );
  }

  // Couriers work in the Transport app; everything else in this panel is either
  // admin-only or patient data the API now refuses them, so show only what works.
  const isCourier = user?.role === "COURIER";
  const isViewer = user?.role === "VIEWER";
  const items = NAV.filter((item) =>
    isViewer
      ? item.viewer
      : isCourier
        ? item.href === "/facilities"
        : isAdmin || !item.adminOnly,
  );
  const initials = (name ?? user.email)
    .split(" ")
    .map((p) => p[0])
    .slice(0, 2)
    .join("")
    .toUpperCase();

  const toggleCollapsed = () => {
    const next = !collapsed;
    setCollapsed(next);
    window.localStorage.setItem("mjk.nav", next ? "collapsed" : "expanded");
  };

  const activeHref = items
    .filter((i) =>
      i.href === "/"
        ? pathname === "/"
        : pathname === i.href || pathname.startsWith(`${i.href}/`),
    )
    .sort((a, b) => b.href.length - a.href.length)[0]?.href;

  const nav = (
    <nav className="flex-1 space-y-0.5 px-2 py-3">
      {items.map((item) => {
        // Longest match wins, so /transport/labels highlights QR Labels only —
        // a plain startsWith would light up /transport as well.
        const active = item.href === activeHref;
        return (
          <Link
            key={item.href}
            href={item.href}
            title={collapsed ? item.label : undefined}
            className={cn(
              "flex items-center gap-3 rounded-lg px-3 py-2 text-sm font-medium transition-colors",
              active
                ? "bg-accent-soft text-accent"
                : "text-ink-soft hover:bg-muted hover:text-ink",
              collapsed && "md:justify-center md:px-2",
            )}
          >
            <span className="shrink-0">{item.icon}</span>
            <span className={cn(collapsed && "md:hidden")}>{item.label}</span>
          </Link>
        );
      })}
    </nav>
  );

  return (
    <div className="flex min-h-dvh">
      {/* Desktop sidebar. Neither it nor the header belongs on paper, on any
          page — printed content brings its own margin (.print-pad). */}
      <aside
        className={cn(
          "hidden shrink-0 flex-col border-r border-line bg-surface transition-[width] md:flex print:hidden",
          collapsed ? "w-16" : "w-60",
        )}
      >
        <div
          className={cn(
            "flex h-14 items-center gap-2 border-b border-line px-4",
            collapsed && "justify-center px-2",
          )}
        >
          <span className="grid size-7 shrink-0 place-items-center rounded-md bg-accent text-sm font-bold text-on-accent">
            M
          </span>
          {!collapsed && (
            <span className="font-semibold tracking-tight text-ink">
              MJK Admin
            </span>
          )}
        </div>
        {nav}
        <div className="border-t border-line p-2">
          <button
            onClick={toggleCollapsed}
            className={cn(
              "flex w-full items-center gap-3 rounded-lg px-3 py-2 text-sm text-ink-soft hover:bg-muted hover:text-ink",
              collapsed && "justify-center px-2",
            )}
            aria-label={collapsed ? "Expand sidebar" : "Collapse sidebar"}
          >
            {icon(collapsed ? "M9 6l6 6-6 6" : "M15 6l-6 6 6 6")}
            {!collapsed && <span>Collapse</span>}
          </button>
        </div>
      </aside>

      {/* Mobile drawer */}
      {mobileOpen && (
        <div className="fixed inset-0 z-50 md:hidden">
          <div
            className="animate-fade absolute inset-0 bg-[#0f2942]/30"
            onClick={() => setMobileOpen(false)}
            aria-hidden
          />
          <aside className="relative flex h-full w-64 flex-col border-r border-line bg-surface">
            <div className="flex h-14 items-center gap-2 border-b border-line px-4">
              <span className="grid size-7 place-items-center rounded-md bg-accent text-sm font-bold text-on-accent">
                M
              </span>
              <span className="font-semibold text-ink">MJK Admin</span>
            </div>
            {nav}
          </aside>
        </div>
      )}

      <div className="flex min-w-0 flex-1 flex-col">
        <header className="sticky top-0 z-30 flex h-14 items-center gap-3 border-b border-line bg-surface px-4 print:hidden">
          <button
            onClick={() => setMobileOpen(true)}
            aria-label="Open menu"
            className="rounded-lg p-2 text-ink-soft hover:bg-muted md:hidden"
          >
            {icon("M4 6h16M4 12h16M4 18h16")}
          </button>

          <span className="font-semibold text-ink md:hidden">MJK</span>

          <div className="ml-auto flex items-center gap-2">
            <ThemeToggle />
            <div className="flex items-center gap-2 rounded-lg py-1 pr-1 pl-2">
              <div className="hidden text-right leading-tight sm:block">
                <p className="text-sm font-medium text-ink">{name ?? "—"}</p>
                <p className="text-xs text-ink-faint">
                  {user ? ROLE_LABEL[user.role] : ""}
                </p>
              </div>
              <span className="grid size-8 place-items-center rounded-full bg-accent-soft text-xs font-semibold text-accent">
                {initials}
              </span>
            </div>
            <button
              onClick={logout}
              title="Sign out"
              aria-label="Sign out"
              className="rounded-lg p-2 text-ink-soft hover:bg-muted hover:text-ink"
            >
              {icon("M15 17l5-5-5-5M20 12H9M13 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h8")}
            </button>
          </div>
        </header>

        <main className="min-w-0 flex-1 px-4 py-5 md:px-6 md:py-6 print:p-0">
          {children}
        </main>
      </div>
    </div>
  );
}

export function PageHeader({
  title,
  description,
  actions,
}: {
  title: string;
  description?: string;
  actions?: ReactNode;
}) {
  return (
    <div className="mb-5 flex flex-wrap items-start justify-between gap-3">
      <div>
        <h1 className="text-xl font-semibold tracking-tight text-ink md:text-2xl">
          {title}
        </h1>
        {description && (
          <p className="mt-1 text-sm text-ink-soft">{description}</p>
        )}
      </div>
      {actions && <div className="flex items-center gap-2">{actions}</div>}
    </div>
  );
}
