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
};

export default nextConfig;
