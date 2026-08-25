import { chromium } from "playwright";
import { mkdirSync } from "node:fs";
const OUT = process.env.SHOT_DIR; mkdirSync(OUT, { recursive: true });
const APP = "http://localhost:3200";
const b = await chromium.launch();
const ctx = await b.newContext({ viewport: { width: 414, height: 896 }, deviceScaleFactor: 2 });
const p = await ctx.newPage();
p.on("console", m => { if (m.type() === "error") console.log("PAGE ERROR:", m.text().slice(0,160)); });

await p.goto(APP, { waitUntil: "load" });
await p.waitForTimeout(6000);
await p.screenshot({ path: `${OUT}/p01-signin.png` });
console.log("shot: signin");

await p.mouse.click(207, 430);           // email field
await p.waitForTimeout(400);
await p.keyboard.type("staff@test.com", { delay: 25 });
await p.keyboard.press("Tab");
await p.waitForTimeout(250);
await p.keyboard.type("password123", { delay: 25 });
await p.waitForTimeout(300);
await p.mouse.click(207, 561);           // Sign in button
await p.waitForTimeout(6000);
await p.screenshot({ path: `${OUT}/p02-patients.png` });
console.log("shot: patients");

// open first patient row
await p.mouse.click(207, 250);
await p.waitForTimeout(4500);
await p.screenshot({ path: `${OUT}/p03-patient-detail.png` });
console.log("shot: patient-detail");
await p.mouse.wheel(0, 500);
await p.waitForTimeout(1200);
await p.screenshot({ path: `${OUT}/p04-detail-scrolled.png` });
console.log("shot: detail-scrolled");

// back, then Visits / Tasks / Profile tabs
await p.keyboard.press("Escape");
await p.mouse.click(30, 60);
await p.waitForTimeout(2500);
for (const [x, name] of [[155, "p05-visits"], [259, "p06-tasks"], [362, "p07-profile"]]) {
  await p.mouse.click(x, 866);
  await p.waitForTimeout(3500);
  await p.screenshot({ path: `${OUT}/${name}.png` });
  console.log("shot:", name);
}
await b.close();
