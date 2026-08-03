#!/usr/bin/env node
/**
 * Tiny local helper for the demo: serves a page that reads this machine's real
 * position from the browser and moves the demo sites there, so a phone's GPS
 * lands on them.
 *
 *   node demo-apk/locate.js        then open http://localhost:3401
 *
 * Binds to localhost only — it rewrites the demo database and has no auth.
 */
const http = require("node:http");
const { execFile } = require("node:child_process");
const { join, dirname } = require("node:path");

const ROOT = dirname(__dirname);
const PORT = 3401;

const PAGE = `<!doctype html><html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Move the demo to my location</title>
<style>
 :root{color-scheme:light dark}
 body{font:16px/1.6 system-ui,sans-serif;max-width:30rem;margin:48px auto;padding:0 20px;color:#16232e}
 @media(prefers-color-scheme:dark){body{color:#e8eef4;background:#0f1720}}
 h1{font-size:20px;margin:0 0 6px}
 p{color:#5b6b7a;margin:0 0 20px}
 button{background:#0d7a6f;color:#fff;border:0;border-radius:8px;padding:11px 20px;font:inherit;font-weight:600;cursor:pointer}
 #out{margin-top:22px;white-space:pre-wrap;font-family:ui-monospace,monospace;font-size:13px}
 .ok{color:#0c7a3f}.bad{color:#b3261e}
</style></head><body>
<h1>Move the demo sites to where you are</h1>
<p>The seeded facilities sit in Mumbai. Click below and allow location once —
every site shifts to you, keeping its layout, so a real phone's GPS lands on them.</p>
<button id="go">Use my current location</button>
<div id="out"></div>
<script>
const out = document.getElementById("out");
document.getElementById("go").onclick = () => {
  out.textContent = "Asking the browser for your position…";
  navigator.geolocation.getCurrentPosition(async (pos) => {
    const { latitude, longitude, accuracy } = pos.coords;
    out.textContent = \`Got \${latitude.toFixed(6)}, \${longitude.toFixed(6)} (±\${Math.round(accuracy)} m)\\nMoving the sites…\`;
    const res = await fetch("/set", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ latitude, longitude }),
    });
    const text = await res.text();
    out.className = res.ok ? "ok" : "bad";
    out.textContent = text;
  }, (err) => {
    out.className = "bad";
    out.textContent = "Could not read your location: " + err.message +
      "\\nAllow location for this site in the browser's address bar, then retry.";
  }, { enableHighAccuracy: true, timeout: 15000 });
};
</script></body></html>`;

http
  .createServer((req, res) => {
    if (req.method === "GET" && req.url === "/") {
      res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
      return res.end(PAGE);
    }

    if (req.method === "POST" && req.url === "/set") {
      let body = "";
      req.on("data", (c) => {
        body += c;
        if (body.length > 1e4) req.destroy();
      });
      req.on("end", () => {
        let lat, lng;
        try {
          ({ latitude: lat, longitude: lng } = JSON.parse(body));
        } catch {
          res.writeHead(400).end("Bad request");
          return;
        }
        if (!Number.isFinite(lat) || !Number.isFinite(lng)) {
          res.writeHead(400).end("Bad coordinates");
          return;
        }
        execFile(
          "npx",
          ["tsx", "prisma/relocate-demo.ts", String(lat), String(lng)],
          {
            cwd: join(ROOT, "api"),
            env: {
              ...process.env,
              DATABASE_URL: "postgresql://rameez@localhost:5432/mjk_demo",
            },
          },
          (err, stdout, stderr) => {
            res.writeHead(err ? 500 : 200, {
              "Content-Type": "text/plain; charset=utf-8",
            });
            res.end(err ? `Failed:\n${stderr || err.message}` : stdout);
          },
        );
      });
      return;
    }

    res.writeHead(404).end("Not found");
  })
  .listen(PORT, "127.0.0.1", () =>
    console.log(`Open http://localhost:${PORT} and click the button.`),
  );
