import { chromium } from "playwright";
const OUT = process.env.SHOT_DIR;
const APP = "http://localhost:3200";
const b = await chromium.launch();
const ctx = await b.newContext({ viewport: { width: 414, height: 896 }, deviceScaleFactor: 2 });
const p = await ctx.newPage();
await p.goto(APP, { waitUntil: "load" });
await p.waitForTimeout(6000);
await p.mouse.click(207, 430);
await p.keyboard.type("staff@test.com", { delay: 25 });
await p.keyboard.press("Tab");
await p.keyboard.type("password123", { delay: 25 });
await p.mouse.click(207, 561);
await p.waitForTimeout(6000);
for (const [x, name] of [[155, "p05-visits"], [258, "p06-tasks"], [362, "p07-profile"]]) {
  await p.mouse.click(x, 862);
  await p.waitForTimeout(4000);
  await p.screenshot({ path: `${OUT}/${name}.png` });
  console.log("shot:", name);
}
// record-visit form
await p.mouse.click(155, 862);
await p.waitForTimeout(2500);
await p.mouse.click(300, 820);   // FAB "Record visit"
await p.waitForTimeout(3500);
await p.screenshot({ path: `${OUT}/p08-record-visit.png` });
console.log("shot: record-visit");
await b.close();
