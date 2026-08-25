import { chromium } from "playwright";
import { mkdirSync } from "node:fs";

const OUT = process.env.SHOT_DIR ?? "./shots";
const APP = "http://localhost:3100";
const EMAIL = "shaikhrameez516@gmail.com";
const PASSWORD = "changeme-local-only";

mkdirSync(OUT, { recursive: true });

const browser = await chromium.launch();

async function shoot(page, name) {
  await page.waitForTimeout(1000);
  await page.screenshot({ path: `${OUT}/${name}.png`, fullPage: false });
  console.log("shot:", name);
}

async function login(page) {
  await page.goto(`${APP}/login`, { waitUntil: "domcontentloaded" });
  await page.fill('input[type="email"]', EMAIL);
  await page.fill('input[type="password"]', PASSWORD);
  await page.click('button[type="submit"]');
  await page.waitForURL(`${APP}/`, { timeout: 15000 });
  await page.waitForTimeout(1200);
}

// Desktop
const desktop = await browser.newContext({ viewport: { width: 1440, height: 900 } });
const page = await desktop.newPage();

await page.goto(`${APP}/login`, { waitUntil: "domcontentloaded" });
await shoot(page, "01-login");

await login(page);
await shoot(page, "02-dashboard");

await page.goto(`${APP}/patients`, { waitUntil: "domcontentloaded" });
await shoot(page, "03-patients");

// Open the slide-over on a patient with real data + documents
await page.fill('input[aria-label="Search patients"]', "29707588");
await page.waitForTimeout(1200);
await page.waitForSelector("ul li button", { timeout: 15000 });
await page.click("ul li button");
await page.waitForTimeout(2200);
await shoot(page, "04-patient-panel");

// Lightbox on the first image document
await page.click('button[title="Lab Report"], button[title="DBT Form"]');
await page.waitForTimeout(2000);
await shoot(page, "04b-lightbox");
await page.keyboard.press("Escape");
await page.waitForTimeout(400);

// Dark mode
await page.keyboard.press("Escape");
await page.click('button[aria-label*="dark theme"], button[aria-label*="light theme"]');
await page.waitForTimeout(500);
await shoot(page, "05-patients-dark");

// Mobile
const mobile = await browser.newContext({
  viewport: { width: 390, height: 844 },
  deviceScaleFactor: 2,
});
const m = await mobile.newPage();
await login(m);
await shoot(m, "06-mobile-dashboard");
await m.goto(`${APP}/patients`, { waitUntil: "domcontentloaded" });
await shoot(m, "07-mobile-patients");
await m.fill('input[aria-label="Search patients"]', "29707588");
await m.waitForTimeout(1200);
await m.waitForSelector("ul li button", { timeout: 15000 });
await m.click("ul li button");
await m.waitForTimeout(1400);
await shoot(m, "08-mobile-panel");

await browser.close();
console.log("done");
