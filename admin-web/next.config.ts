import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // The panel is a pure client-side app talking to the NestJS API, so it ships
  // as static files behind nginx — nothing to run, nothing to crash, and the
  // same build can move to S3 + CloudFront later without changes.
  output: "export",
  // Static export cannot use the built-in image optimiser.
  images: { unoptimized: true },
  // Emit /patients/index.html so nginx `try_files` resolves clean URLs.
  trailingSlash: true,
  // Pin the workspace root to this package. Left to infer, Turbopack walks up,
  // finds a stray package-lock.json in the home directory, picks that as the
  // root, and then cannot resolve `next` from src/app — which kills `next dev`
  // outright and warns on every production build.
  turbopack: { root: import.meta.dirname },
};

export default nextConfig;
