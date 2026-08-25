import { chromium } from "playwright";
const b = await chromium.launch();
const p = await b.newPage({ viewport: { width: 620, height: 800 } });
const docs = [
  { title: "DBT FORM", sub: "Direct Benefit Transfer", lines: 9, tint: "#f8fafc" },
  { title: "LAB REPORT", sub: "Sputum microscopy", lines: 12, tint: "#fffdf5" },
  { title: "HIV SCREENING", sub: "Consent + result", lines: 7, tint: "#f7fbff" },
];
let i = 1;
for (const d of docs) {
  await p.setContent(`<body style="margin:0;background:${d.tint};font-family:-apple-system,sans-serif;padding:40px">
    <div style="border:2px solid #0f2942;padding:26px;height:700px">
      <div style="border-bottom:2px solid #0f2942;padding-bottom:10px;margin-bottom:18px">
        <div style="font-size:22px;font-weight:700;color:#0f2942">${d.title}</div>
        <div style="font-size:13px;color:#476080;margin-top:4px">${d.sub} · Nikshay 29707588</div>
      </div>
      ${Array.from({length:d.lines}).map((_,n)=>`<div style="height:11px;background:#cbd5e1;border-radius:3px;margin:14px 0;width:${55+((n*17)%42)}%"></div>`).join("")}
      <div style="margin-top:34px;border-top:1px dashed #94a3b8;padding-top:14px;font-size:12px;color:#64748b">Signature ______________________</div>
    </div></body>`);
  await p.screenshot({ path: `${process.env.SP}/doc${i}.png` });
  i++;
}
await b.close();
