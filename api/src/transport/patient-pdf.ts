import { join } from 'node:path';
import PDFDocument from 'pdfkit';

/**
 * One patient's transport record as a PDF, for the monthly download (owner,
 * 2026-12-10): the whole trip, not just its pictures. Mirrors the admin's
 * per-sample "Download PDF" -- details, tubes, every stage with its checks and
 * photos, then the documents a page each -- but built on the server, since
 * the monthly ZIP is.
 *
 * Fonts are bundled (Noto, OFL) because PDF's built-in fonts cannot draw
 * Tamil or Devanagari, and the app accepts names in both.
 */

const FONTS = join(__dirname, '..', 'assets', 'fonts');
const FONT = {
  latin: join(FONTS, 'NotoSans-Regular.ttf'),
  bold: join(FONTS, 'NotoSans-Bold.ttf'),
  tamil: join(FONTS, 'NotoSansTamil-Regular.ttf'),
  devanagari: join(FONTS, 'NotoSansDevanagari-Regular.ttf'),
};

const CHECK_LABELS: Record<string, string> = {
  VERIFIED: 'Location verified',
  OUT_OF_RANGE: 'Away from site',
  STALE: 'Stale reading',
  INACCURATE: 'Poor accuracy',
  MOCKED: 'Mock location',
  IMPLAUSIBLE: 'Impossible movement',
  NO_LOCATION: 'No location',
};

const SPECIMEN: Record<string, string> = {
  STOOL: 'Stool 1',
  STOOL_1: 'Stool 1',
  STOOL_2: 'Stool 2',
  STOOL_3: 'Stool 3',
  STOOL_4: 'Stool 4',
  SWAB_1: 'Swab 1',
  SWAB_2: 'Swab 2',
  SWAB_3: 'Swab 3',
  SWAB_4: 'Swab 4',
  SPUTUM: 'Sputum',
  OTHER: 'Other',
};

/** What the PDF needs about one patient. Dates are as Prisma returns them. */
export type PatientRecord = {
  qrCode: string;
  patientName: string | null;
  nikshayId: string | null;
  projectId: string | null;
  city: string | null;
  tbDistrict: string | null;
  district: string | null;
  sex: string | null;
  ageYears: number | null;
  ageMonths: number | null;
  patientType: string | null;
  testFor: string | null;
  pickupKind: string | null;
  pickupName: string | null;
  createdAt: Date;
  formPhotoKey: string | null;
  formPhotoKeys: string[];
  annexurePhotoKey: string | null;
  courier: { name: string } | null;
  irlLab: { name: string } | null;
  lab: { name: string } | null;
  collectionPoint: { name: string } | null;
  legs: {
    stage: string;
    round: number;
    occurredAt: Date;
    temperatureC: unknown;
    latitude: number | null;
    longitude: number | null;
    accuracyM: number | null;
    address: string | null;
    locationCheck: string;
    distanceM: number | null;
    geofenceOverridden: boolean;
    ackName: string | null;
    ackDesignation: string | null;
    boxPhotoKey: string | null;
    samplePhotoKey: string | null;
    ackSignatureKey: string | null;
    annexurePhotoKeys: string[];
    courier: { name: string } | null;
  }[];
  labels: {
    code: string;
    specimenKind: string;
    round: number | null;
    claimedAt: Date | null;
    claimedBy: { name: string } | null;
  }[];
  repeats: {
    labelCode: string;
    note: string | null;
    round: number | null;
    collectedAt: Date | null;
    collectedBy: { name: string } | null;
    label: { specimenKind: string };
  }[];
};

/** Reads a stored photo; resolves null when it cannot be read. */
export type PhotoLoader = (key: string) => Promise<Buffer | null>;

/** An Indian date and time: "3 Nov 2026, 10:30". */
export function istTime(d: Date | null | undefined): string {
  if (!d) return '—';
  return new Intl.DateTimeFormat('en-IN', {
    timeZone: 'Asia/Kolkata',
    day: 'numeric',
    month: 'short',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
    hour12: false,
  }).format(d);
}

const specimen = (k: string) => SPECIMEN[k] ?? k;
const visit = (trip: number) =>
  trip === 1 ? 'First visit' : `Follow up ${trip - 1}`;

/** Splits text into runs that each one font can draw. */
export function runs(text: string): { font: string; text: string }[] {
  const out: { font: string; text: string }[] = [];
  for (const ch of text) {
    const cp = ch.codePointAt(0)!;
    const font =
      cp >= 0x0b80 && cp <= 0x0bff
        ? FONT.tamil
        : cp >= 0x0900 && cp <= 0x097f
          ? FONT.devanagari
          : FONT.latin;
    const last = out[out.length - 1];
    // A space stays in the run it is in, so a Tamil name is not split into a
    // font change at every gap.
    if (last && (last.font === font || /\s/.test(ch))) last.text += ch;
    else out.push({ font, text: ch });
  }
  return out;
}

const PAGE = { margin: 40, width: 595.28, height: 841.89 };
const INNER = PAGE.width - PAGE.margin * 2;
const GREY = '#555555';
const FAINT = '#888888';
const LINE = '#cccccc';

/**
 * Draws the record into `doc` (already created, A4, margins 40), loading
 * photos one at a time as it goes. `trips` limits it to the month's trips.
 */
export async function drawPatientRecord(
  doc: PDFKit.PDFDocument,
  s: PatientRecord,
  trips: Set<number>,
  heading: string,
  loadPhoto: PhotoLoader,
): Promise<void> {
  /** Text in the right font for each script it holds. */
  const write = (
    text: string,
    opts: PDFKit.Mixins.TextOptions & { bold?: boolean } = {},
  ) => {
    const { bold, ...rest } = opts;
    const parts = runs(text || ' ');
    parts.forEach((r, i) => {
      doc.font(r.font === FONT.latin && bold ? FONT.bold : r.font);
      doc.text(r.text, { ...rest, continued: i < parts.length - 1 });
    });
  };
  const room = (needed: number) => {
    if (doc.y + needed > PAGE.height - PAGE.margin) doc.addPage();
  };

  // ---- header ---------------------------------------------------------
  doc.fillColor(FAINT).fontSize(8);
  write(`MJK SAMPLE TRANSPORT RECORD · ${heading}`);
  doc.fillColor('black').fontSize(16);
  write(s.qrCode, { bold: true });
  doc.fontSize(11);
  write(
    [s.patientName ?? 'No patient name', s.city, s.tbDistrict ?? s.district]
      .filter(Boolean)
      .join(' · '),
  );
  doc
    .moveTo(PAGE.margin, doc.y + 6)
    .lineTo(PAGE.width - PAGE.margin, doc.y + 6)
    .strokeColor(LINE)
    .stroke();
  doc.moveDown(1);

  // ---- details --------------------------------------------------------
  const age = [
    s.ageYears ? `${s.ageYears}y` : '',
    s.ageMonths ? `${s.ageMonths}m` : '',
  ]
    .filter(Boolean)
    .join(' ');
  const pickup =
    s.pickupName ??
    s.collectionPoint?.name ??
    (s.pickupKind === 'HOUSE' ? "Patient's house" : null);
  const details: [string, string | null][] = [
    ['Nikshay ID', s.nikshayId],
    ['Project ID', s.projectId],
    ['Sex', s.sex?.toLowerCase() ?? null],
    ['Age', age || null],
    ['Patient type', s.patientType?.toLowerCase() ?? null],
    ['Test for', s.testFor?.toLowerCase() ?? null],
    ['Collected from', pickup],
    ['IRL lab', s.irlLab?.name ?? s.lab?.name ?? null],
    ['First visit by', s.courier?.name ?? null],
    ['Record created', istTime(s.createdAt)],
  ];
  sectionTitle('Patient');
  grid(details, 2);

  // ---- tubes ----------------------------------------------------------
  const tubes = [
    ...s.labels
      .filter((l) => trips.has(l.round ?? 1))
      .map((l) => ({
        code: l.code,
        what: specimen(l.specimenKind),
        trip: l.round ?? 1,
        by: l.claimedBy?.name ?? '—',
        at: l.claimedAt,
      })),
    ...s.repeats
      .filter((r) => r.round != null && trips.has(r.round))
      .map((r) => ({
        code: r.labelCode,
        what: `${specimen(r.label.specimenKind)} (repeat)`,
        trip: r.round!,
        by: r.collectedBy?.name ?? '—',
        at: r.collectedAt,
      })),
  ].sort((a, b) => a.trip - b.trip || a.code.localeCompare(b.code));
  if (tubes.length) {
    doc.moveDown(0.6);
    sectionTitle('Samples collected');
    const cols = [190, 95, 45, 95, INNER - 425];
    row(
      ['Sample code', 'Specimen', 'Trip', 'Collected by', 'When'],
      cols,
      true,
    );
    for (const t of tubes) {
      row([t.code, t.what, String(t.trip), t.by, istTime(t.at)], cols);
    }
  }
  const pending = s.repeats.filter((r) => r.round == null);
  if (pending.length) {
    doc.moveDown(0.3);
    doc.fontSize(9).fillColor(GREY);
    for (const r of pending) {
      write(
        `Repeat requested, not yet collected: ${specimen(r.label.specimenKind)}${r.note ? ` — ${r.note}` : ''}`,
      );
    }
    doc.fillColor('black');
  }

  // ---- each trip ------------------------------------------------------
  for (const trip of [...trips].sort((a, b) => a - b)) {
    const legs = s.legs.filter((l) => l.round === trip);
    room(80);
    doc.moveDown(0.8);
    sectionTitle(`Trip ${trip} · ${visit(trip)}`);
    if (!legs.length) {
      doc.fontSize(9).fillColor(GREY);
      write('No stage recorded for this trip.');
      doc.fillColor('black');
    }
    for (const leg of legs) {
      const atLab = leg.stage === 'SUBMIT_TO_LAB';
      room(120);
      doc.moveDown(0.4);
      doc.fontSize(11).fillColor('black');
      write(atLab ? 'Hand-over at the lab' : 'Collection', {
        bold: true,
        continued: false,
      });
      doc.fontSize(9).fillColor(GREY);
      const check = CHECK_LABELS[leg.locationCheck] ?? leg.locationCheck;
      write(
        check +
          (leg.geofenceOverridden
            ? leg.distanceM != null
              ? ' · recorded anyway'
              : ' · no site geofence'
            : ''),
      );
      doc.fillColor('black');
      const where =
        leg.latitude != null && leg.longitude != null
          ? `${leg.address ? `${leg.address} · ` : ''}${leg.latitude.toFixed(5)}, ${leg.longitude.toFixed(5)}${leg.accuracyM != null ? ` (±${Math.round(leg.accuracyM)} m)` : ''}`
          : leg.address;
      grid(
        [
          ['Time', istTime(leg.occurredAt)],
          ['MJK Staff', leg.courier?.name ?? null],
          [
            'Temperature',
            leg.temperatureC != null ? `${Number(leg.temperatureC)} °C` : null,
          ],
          [atLab ? 'Lab' : 'From', atLab ? (s.irlLab?.name ?? null) : pickup],
          [
            'Received by',
            leg.ackName
              ? `${leg.ackName}${leg.ackDesignation ? ` · ${leg.ackDesignation}` : ''}`
              : null,
          ],
          ['Recorded at', where],
        ],
        2,
      );
      await photoRow([
        ['Sample box', leg.boxPhotoKey],
        ['Sample', leg.samplePhotoKey],
        ['Signature', leg.ackSignatureKey],
      ]);
    }
  }

  // ---- documents, a page each, large enough to read --------------------
  const docs: [string, string][] = [];
  for (const leg of s.legs) {
    if (!trips.has(leg.round)) continue;
    leg.annexurePhotoKeys.forEach((k, i) =>
      docs.push([
        `Trip ${leg.round} annexure${leg.annexurePhotoKeys.length > 1 ? ` page ${i + 1}` : ''} · ${istTime(leg.occurredAt)}`,
        k,
      ]),
    );
  }
  if (trips.has(1)) {
    if (s.annexurePhotoKey) docs.push(['Patient annexure', s.annexurePhotoKey]);
    if (s.formPhotoKeys.length) {
      s.formPhotoKeys.forEach((k, i) =>
        docs.push([`Referral form page ${i + 1}`, k]),
      );
    } else if (s.formPhotoKey) {
      docs.push(['Referral form', s.formPhotoKey]);
    }
  }
  for (const [label, key] of docs) {
    doc.addPage();
    doc.fontSize(10).fillColor(GREY);
    write(`${s.qrCode} · ${label}`);
    doc.fillColor('black');
    const top = doc.y + 6;
    await picture(
      key,
      PAGE.margin,
      top,
      INNER,
      PAGE.height - PAGE.margin - top,
    );
  }

  // ---- helpers ----------------------------------------------------------
  function sectionTitle(text: string) {
    doc.fontSize(9).fillColor(GREY);
    write(text.toUpperCase(), { bold: true, characterSpacing: 0.5 });
    doc.fillColor('black');
    doc.moveDown(0.2);
  }

  function grid(items: [string, string | null][], perRow: number) {
    const w = INNER / perRow;
    for (let i = 0; i < items.length; i += perRow) {
      const y = doc.y;
      let bottom = y;
      items.slice(i, i + perRow).forEach(([label, value], j) => {
        const x = PAGE.margin + j * w;
        doc.fontSize(8).fillColor(FAINT);
        doc.font(FONT.latin).text(label, x, y, { width: w - 10 });
        doc.fontSize(10).fillColor('black');
        doc.x = x;
        write(value || '—', { width: w - 10 });
        bottom = Math.max(bottom, doc.y);
      });
      doc.x = PAGE.margin;
      doc.y = bottom + 4;
    }
  }

  function row(cells: string[], widths: number[], head = false) {
    room(18);
    const y = doc.y;
    let bottom = y;
    let x = PAGE.margin;
    doc.fontSize(head ? 8 : 9).fillColor(head ? FAINT : 'black');
    cells.forEach((c, i) => {
      doc.x = x;
      doc.y = y;
      write(c, { width: widths[i] - 6, bold: head });
      bottom = Math.max(bottom, doc.y);
      x += widths[i];
    });
    doc
      .moveTo(PAGE.margin, bottom + 2)
      .lineTo(PAGE.width - PAGE.margin, bottom + 2)
      .strokeColor(LINE)
      .stroke();
    doc.x = PAGE.margin;
    doc.y = bottom + 5;
    doc.fillColor('black');
  }

  async function photoRow(items: [string, string | null][]) {
    const shown = items.filter((i): i is [string, string] => i[1] != null);
    if (!shown.length) return;
    const w = (INNER - 20) / 3;
    const h = 150;
    room(h + 24);
    const y = doc.y + 4;
    for (const [i, [label, key]] of shown.entries()) {
      const x = PAGE.margin + i * (w + 10);
      await picture(key, x, y, w, h);
      doc.fontSize(8).fillColor(GREY).font(FONT.latin);
      doc.text(label, x, y + h + 2, { width: w, align: 'center' });
    }
    doc.fillColor('black');
    doc.x = PAGE.margin;
    doc.y = y + h + 16;
  }

  /** One stored photo, fitted into the box; a note where it cannot be read. */
  async function picture(
    key: string,
    x: number,
    y: number,
    w: number,
    h: number,
  ) {
    const bytes = await loadPhoto(key);
    try {
      if (!bytes) throw new Error('missing');
      doc.image(bytes, x, y, {
        fit: [w, h],
        align: 'center',
        valign: 'center',
      });
    } catch {
      doc.rect(x, y, w, h).strokeColor(LINE).stroke();
      doc.fontSize(8).fillColor(FAINT).font(FONT.latin);
      doc.text('Photo could not be read', x, y + h / 2 - 5, {
        width: w,
        align: 'center',
      });
      doc.fillColor('black');
    }
  }
}

/** A new A4 document with the bundled fonts, ready for {@link drawPatientRecord}. */
export function newPatientPdf(title: string): PDFKit.PDFDocument {
  const doc = new PDFDocument({
    size: 'A4',
    margin: PAGE.margin,
    info: { Title: title, Author: 'MJK sample transport' },
  });
  doc.font(FONT.latin);
  return doc;
}
