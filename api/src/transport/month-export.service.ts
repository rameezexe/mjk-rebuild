import { once } from 'node:events';
import type { Writable } from 'node:stream';
import {
  BadRequestException,
  HttpException,
  HttpStatus,
  Injectable,
  Logger,
} from '@nestjs/common';
// archiver ships with exceljs already; typed locally in ../types/archiver.d.ts.
import archiver from 'archiver';
import { PrismaService } from '../prisma/prisma.service';
import { StorageService } from '../storage/storage.service';
import { SamplesService } from './samples.service';
import {
  drawPatientRecord,
  newPatientPdf,
  type PatientRecord,
} from './patient-pdf';

/** One patient's PDF in the ZIP: its file name, record, and the month's trips. */
export type PatientPdf = {
  name: string;
  record: PatientRecord;
  trips: Set<number>;
};

/** One month's share of a ZIP. */
export type MonthPart = { month: string; csv: string; patients: PatientPdf[] };

/** Everything the patient PDF draws, read in one query per month. */
const RECORD_SELECT = {
  qrCode: true,
  patientName: true,
  nikshayId: true,
  projectId: true,
  city: true,
  tbDistrict: true,
  district: true,
  sex: true,
  ageYears: true,
  ageMonths: true,
  patientType: true,
  testFor: true,
  pickupKind: true,
  pickupName: true,
  createdAt: true,
  formPhotoKey: true,
  formPhotoKeys: true,
  annexurePhotoKey: true,
  courier: { select: { name: true } },
  irlLab: { select: { name: true } },
  lab: { select: { name: true } },
  collectionPoint: { select: { name: true } },
  legs: {
    orderBy: { occurredAt: 'asc' as const },
    select: {
      stage: true,
      round: true,
      occurredAt: true,
      temperatureC: true,
      latitude: true,
      longitude: true,
      accuracyM: true,
      address: true,
      locationCheck: true,
      distanceM: true,
      geofenceOverridden: true,
      ackName: true,
      ackDesignation: true,
      boxPhotoKey: true,
      samplePhotoKey: true,
      ackSignatureKey: true,
      annexurePhotoKeys: true,
      courier: { select: { name: true } },
    },
  },
  labels: {
    orderBy: { code: 'asc' as const },
    select: {
      code: true,
      specimenKind: true,
      round: true,
      claimedAt: true,
      claimedBy: { select: { name: true } },
    },
  },
  repeats: {
    select: {
      labelCode: true,
      note: true,
      round: true,
      collectedAt: true,
      collectedBy: { select: { name: true } },
      label: { select: { specimenKind: true } },
    },
  },
};

/** The most months one download may span: about a year of photos. */
export const MAX_MONTHS = 12;

type Row = Awaited<
  ReturnType<SamplesService['dashboardReport']>
>['patients'][number];

/**
 * One month (or a run of months) in a single download: the patient sheet as
 * CSV, plus one PDF per patient holding that patient's whole record for the
 * month's trips -- details, tubes, each stage and its checks, and the photos
 * inline (owner, 2026-12-09 and 2026-12-10). No loose photo files.
 *
 * Built as it streams. The box has under 2 GB of RAM shared with Postgres,
 * so nothing is held whole: one patient's PDF is drawn at a time, reading one
 * photo at a time from storage. The PDF places each JPEG as it is, without
 * re-encoding, and the ZIP stores the PDFs without compressing them again.
 */
@Injectable()
export class MonthExportService {
  private readonly log = new Logger(MonthExportService.name);

  /**
   * One ZIP at a time per API process. Each is light on memory and CPU, but
   * two at once would double the box's outgoing traffic while riders are
   * saving collections. With pm2 running two workers, at most two can run.
   */
  private busy = false;

  constructor(
    private readonly prisma: PrismaService,
    private readonly storage: StorageService,
    private readonly samples: SamplesService,
  ) {}

  /** "2026-11" → first and last day, as the dashboard's IST day strings. */
  static range(month: string): { from: string; to: string } {
    const m = /^(\d{4})-(0[1-9]|1[0-2])$/.exec(month ?? '');
    if (!m) throw new BadRequestException('Month must look like 2026-11');
    const year = Number(m[1]);
    const mon = Number(m[2]);
    const last = new Date(Date.UTC(year, mon, 0)).getUTCDate();
    return {
      from: `${month}-01`,
      to: `${month}-${String(last).padStart(2, '0')}`,
    };
  }

  /** Every month from `from` to `to`, inclusive: "2026-09".."2026-11". */
  static months(from: string, to: string): string[] {
    MonthExportService.range(from);
    MonthExportService.range(to);
    if (from > to) {
      throw new BadRequestException(
        'The first month must not be after the last',
      );
    }
    const out: string[] = [];
    let [y, m] = from.split('-').map(Number);
    for (;;) {
      const month = `${y}-${String(m).padStart(2, '0')}`;
      out.push(month);
      if (month === to) return out;
      if (out.length >= MAX_MONTHS) {
        throw new BadRequestException(
          `Choose at most ${MAX_MONTHS} months at a time`,
        );
      }
      m += 1;
      if (m > 12) [y, m] = [y + 1, 1];
    }
  }

  /** Plans each month of a range; see [plan]. */
  async planRange(from: string, to: string): Promise<MonthPart[]> {
    const parts: MonthPart[] = [];
    for (const month of MonthExportService.months(from, to)) {
      parts.push({ month, ...(await this.plan(month)) });
    }
    return parts;
  }

  /** "2026-11" → "November 2026", for the PDF's heading. */
  static monthName(month: string): string {
    const [y, m] = month.split('-').map(Number);
    return new Date(Date.UTC(y, m - 1, 1)).toLocaleString('en-IN', {
      month: 'long',
      year: 'numeric',
      timeZone: 'UTC',
    });
  }

  /** The programme's cities, in the order the owner lists them. */
  private static readonly CITIES = [
    { code: 'MUM', name: 'Mumbai' },
    { code: 'DEL', name: 'Delhi' },
    { code: 'CHN', name: 'Chennai' },
  ];

  /**
   * The city folder a patient's PDF goes in. From the record's city, or --
   * where that was never filled in -- from the serial, which carries it
   * ("0001-ETBIC-MUM/2026"). Anything else keeps its own name.
   */
  static cityFolder(city: string | null, qrCode: string): string {
    const name = city?.trim() ?? '';
    const known = MonthExportService.CITIES.find(
      (c) =>
        c.name.toUpperCase() === name.toUpperCase() ||
        (!name && qrCode.toUpperCase().includes(`-${c.code}/`)),
    );
    if (known) return known.name;
    if (!name) return 'Other';
    const safe = name.replace(/[^A-Za-z0-9 -]+/g, '').trim() || 'Other';
    return safe.charAt(0).toUpperCase() + safe.slice(1).toLowerCase();
  }

  /** Mumbai, Delhi, Chennai, then any other city, then none. */
  static cityRank(city: string | null, qrCode: string): number {
    const folder = MonthExportService.cityFolder(city, qrCode);
    const i = MonthExportService.CITIES.findIndex((c) => c.name === folder);
    return i >= 0 ? i : folder === 'Other' ? 99 : 50;
  }

  /** "Mumbai/0001-ETBIC-MUM-2026.pdf": where a patient's PDF sits in the ZIP. */
  static pdfPath(city: string | null, qrCode: string): string {
    return `${MonthExportService.cityFolder(city, qrCode)}/${MonthExportService.folder(qrCode)}.pdf`;
  }

  /** "0001-ETBIC-MUM/2026" → "0001-ETBIC-MUM-2026": safe as a file name. */
  static folder(qrCode: string): string {
    return qrCode.replace(/[^A-Za-z0-9-]+/g, '-').replace(/^-+|-+$/g, '');
  }

  /** Everything that goes in the ZIP for this month, before any byte is read. */
  async plan(month: string): Promise<{ csv: string; patients: PatientPdf[] }> {
    const { from, to } = MonthExportService.range(month);
    const report = await this.samples.dashboardReport(from, to);
    const rows = report.patients;

    // Which trips of which patient fall in the month: only those are drawn.
    const trips = new Map<string, Set<number>>();
    for (const r of rows) {
      (
        trips.get(r.qrCode) ?? trips.set(r.qrCode, new Set()).get(r.qrCode)!
      ).add(r.trip);
    }
    const records = trips.size
      ? await this.prisma.sample.findMany({
          where: { qrCode: { in: [...trips.keys()] } },
          orderBy: { qrCode: 'asc' },
          select: RECORD_SELECT,
        })
      : [];

    const patients = records
      .sort(
        (a, b) =>
          MonthExportService.cityRank(a.city, a.qrCode) -
            MonthExportService.cityRank(b.city, b.qrCode) ||
          a.qrCode.localeCompare(b.qrCode),
      )
      .map((record) => ({
        name: MonthExportService.pdfPath(record.city, record.qrCode),
        record,
        trips: trips.get(record.qrCode)!,
      }));
    const labels = new Map(report.specimens.map((s) => [s.key, s.label]));
    return { csv: MonthExportService.csv(rows, labels), patients };
  }

  /**
   * Writes the ZIP to `out`. One month sits at the top of the ZIP; several
   * months each get a folder of their own ("2026-10/...") with their own CSV.
   * Trips are dated by their collection, so no photo is in two months.
   *
   * A photo that cannot be read is listed in MISSING.txt rather than failing
   * the whole download: by then it has started, and a broken ZIP would lose
   * every other file with it. If `signal` fires -- the admin cancelled, or
   * closed the tab -- work stops at the next photo instead of reading the rest
   * of the month from storage for nobody.
   */
  async write(
    label: string,
    parts: MonthPart[],
    out: Writable,
    signal?: AbortSignal,
  ): Promise<void> {
    if (this.busy) {
      throw new HttpException(
        'Another download is being prepared — try again in a few minutes',
        HttpStatus.TOO_MANY_REQUESTS,
      );
    }
    this.busy = true;
    try {
      await this.writeZip(label, parts, out, signal);
    } finally {
      this.busy = false;
    }
  }

  /** True while a ZIP is being written by this process. */
  get inProgress(): boolean {
    return this.busy;
  }

  private async writeZip(
    label: string,
    parts: MonthPart[],
    out: Writable,
    signal?: AbortSignal,
  ): Promise<void> {
    const zip = archiver('zip', { store: true });
    zip.on('warning', (e) => this.log.warn(`zip ${label}: ${e.message}`));
    zip.pipe(out);

    const missing: string[] = [];
    const nested = parts.length > 1;
    // Reads one stored photo whole -- the PDF needs its bytes -- or notes it
    // as missing and lets the PDF show a placeholder.
    const load = (dir: string, patient: string) => async (key: string) => {
      if (signal?.aborted) return null;
      try {
        const chunks: Buffer[] = [];
        for await (const c of await this.storage.getStream(key)) {
          chunks.push(Buffer.isBuffer(c) ? c : Buffer.from(c as Uint8Array));
        }
        return Buffer.concat(chunks);
      } catch (e) {
        missing.push(
          `${dir}${patient}\t${key}\t${e instanceof Error ? e.message : 'error'}`,
        );
        return null;
      }
    };

    for (const { month, csv, patients } of parts) {
      const dir = nested ? `${month}/` : '';
      zip.append(csv, { name: `${dir}MJK-samples-${month}.csv` });
      for (const p of patients) {
        if (signal?.aborted) {
          zip.abort();
          return;
        }
        const doc = newPatientPdf(p.record.qrCode);
        zip.append(doc, { name: `${dir}${p.name}` });
        try {
          await drawPatientRecord(
            doc,
            p.record,
            p.trips,
            MonthExportService.monthName(month),
            load(dir, p.name),
          );
        } catch (e) {
          // A record that cannot be drawn still closes its PDF, so the rest
          // of the ZIP survives; the problem is listed instead.
          missing.push(
            `${dir}${p.name}\t(record)\t${e instanceof Error ? e.message : 'error'}`,
          );
        }
        doc.end();
        // One patient at a time: this PDF is in the ZIP before the next starts.
        try {
          await once(zip, 'entry', { signal });
        } catch {
          zip.abort();
          return;
        }
      }
    }
    if (missing.length) {
      zip.append(
        `These photos could not be read; their PDFs show a blank box instead:\n\n${missing.join('\n')}\n`,
        { name: 'MISSING.txt' },
      );
    }
    await zip.finalize();
  }

  /**
   * The patient sheet, in the same columns as the dashboard's "Patientwise
   * data" export, with the folder each patient's photos are in instead of a
   * link to the admin panel.
   */
  static csv(rows: Row[], specLabel: Map<string, string>): string {
    const ist = (d: Date | null) => {
      if (!d) return '';
      const parts = new Intl.DateTimeFormat('en-CA', {
        timeZone: 'Asia/Kolkata',
        year: 'numeric',
        month: '2-digit',
        day: '2-digit',
        hour: '2-digit',
        minute: '2-digit',
        hour12: false,
      }).formatToParts(d);
      const get = (t: string) => parts.find((p) => p.type === t)?.value ?? '';
      return `${get('year')}-${get('month')}-${get('day')} ${get('hour')}:${get('minute')}`;
    };
    const age = (y: number | null, m: number | null) => {
      const parts: string[] = [];
      if (y != null && y > 0) parts.push(`${y}y`);
      if (m != null && m > 0) parts.push(`${m}m`);
      if (parts.length === 0 && (y === 0 || m === 0)) return '0m';
      return parts.join(' ');
    };
    const pickup = (r: Row) => {
      if (r.pickupKind === 'HOUSE') {
        return r.collectLatitude != null && r.collectLongitude != null
          ? `Patient's house — https://www.google.com/maps/search/?api=1&query=${r.collectLatitude},${r.collectLongitude}`
          : "Patient's house";
      }
      return r.pickup ?? '';
    };
    const cell = (v: string | number | null | undefined) => {
      const s = v == null ? '' : String(v);
      return /[",\r\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
    };

    const head = [
      'Sr No',
      'QR code',
      'Sample code',
      'Specimen',
      'Visit',
      'Participant name',
      'Nikshay ID',
      'Project ID',
      'City',
      'District',
      'Sex',
      'Age',
      'Type',
      'Status',
      'Collected on',
      'Submitted to IRL date & time',
      'MJK Staff',
      'IRL lab',
      'Pickup',
      'Collection temp (°C)',
      'Lab temp (°C)',
      'Patient record (PDF)',
    ];
    // Grouped by city in the programme's order; within a city the report's
    // own order (newest trip first) is kept, as sort is stable.
    const sorted = [...rows].sort(
      (a, b) =>
        MonthExportService.cityRank(a.city, a.qrCode) -
        MonthExportService.cityRank(b.city, b.qrCode),
    );
    const body = sorted.map((r, i) => {
      let spec =
        r.specimen === 'OTHER' && r.specimenOther
          ? `Other (${r.specimenOther})`
          : (specLabel.get(r.specimen) ?? r.specimen);
      if (r.repeat) spec += ' (repeat)';
      return [
        i + 1,
        r.qrCode,
        r.tube ?? '',
        spec,
        r.trip === 1 ? 'First visit' : `Follow up ${r.trip - 1}`,
        r.patientName ?? '',
        r.nikshayId ?? '',
        r.projectId ?? '',
        r.city ?? '',
        r.district ?? '',
        r.sex ?? '',
        age(r.ageYears, r.ageMonths),
        r.patientType ?? '',
        r.status === 'COLLECTED' ? 'Collected' : 'Submitted to lab',
        ist(r.collectedOn),
        ist(r.submittedOn),
        r.courier ?? '',
        r.lab ?? '',
        pickup(r),
        r.collectTempC ?? '',
        r.labTempC ?? '',
        MonthExportService.pdfPath(r.city, r.qrCode),
      ];
    });
    // BOM so Excel reads the °C and any non-ASCII names correctly.
    return (
      '﻿' + [head, ...body].map((row) => row.map(cell).join(',')).join('\r\n')
    );
  }
}
