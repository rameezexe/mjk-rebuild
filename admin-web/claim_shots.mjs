import { chromium } from "playwright";
const OUT = process.env.SHOT_DIR;
const APP = "http://localhost:3100";
const b = await chromium.launch();
const ctx = await b.newContext({ viewport: { width: 1440, height: 900 } });
const p = await ctx.newPage();

// admin: users page shows "Not claimed" and can issue a link
await p.goto(`${APP}/login`, { waitUntil: "domcontentloaded" });
await p.fill('input[type="email"]', "shaikhrameez516@gmail.com");
await p.fill('input[type="password"]', "changeme-local-only");
await p.click('button[type="submit"]');
await p.waitForURL(`${APP}/`, { timeout: 15000 });
await p.goto(`${APP}/users`, { waitUntil: "domcontentloaded" });
await p.waitForTimeout(2500);
await p.screenshot({ path: `${OUT}/c01-users-unclaimed.png` });
console.log("shot: users-unclaimed");

await p.click('button:has-text("Send set-password link")');
await p.waitForTimeout(2500);
await p.screenshot({ path: `${OUT}/c02-claim-link.png` });
console.log("shot: claim-link");

// grab the link text and follow it in a clean (logged-out) context
const url = await p.locator("code").innerText();
await ctx.close();

const ctx2 = await b.newContext({ viewport: { width: 1440, height: 900 } });
const p2 = await ctx2.newPage();
await p2.goto(url, { waitUntil: "domcontentloaded" });
await p2.waitForTimeout(2500);
await p2.screenshot({ path: `${OUT}/c03-set-password.png` });
console.log("shot: set-password");

const inputs = p2.locator('input[type="password"]');
await inputs.nth(0).fill("nursePassword123");
await inputs.nth(1).fill("nursePassword123");
await p2.click('button[type="submit"]');
await p2.waitForTimeout(2500);
await p2.screenshot({ path: `${OUT}/c04-password-set.png` });
console.log("shot: password-set");

// forgot-password dialog on the login page
await p2.goto(`${APP}/login`, { waitUntil: "domcontentloaded" });
await p2.waitForTimeout(1500);
await p2.click('button:has-text("Forgot password?")');
await p2.waitForTimeout(1200);
await p2.screenshot({ path: `${OUT}/c05-forgot.png` });
console.log("shot: forgot");
await b.close();
