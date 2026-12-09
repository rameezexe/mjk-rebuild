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

/** One file to put in the ZIP: where it goes, and the stored object behind it. */
export type ZipPhoto = { name: string; key: string };

/** One month's share of a ZIP. */
export type MonthPart = { month: string; csv: string; photos: ZipPhoto[] };

/** The most months one download may span: about a year of photos. */
export const MAX_MONTHS = 12;

type Row = Awaited<
  ReturnType<SamplesService['dashboardReport']>
>['patients'][number];

/**
 * One month in a single download (owner, 2026-12-09): the patient sheet as CSV
 * plus every photo of the trips collected that month, a folder per patient.
 * Replaces opening each sample and saving its pictures one by one.
 *
 * Built as it streams. The box has under 2 GB of RAM shared with Postgres,
 * so nothing is held whole: each photo is read from storage and written into
 * the ZIP before the next is opened. Photos are stored, not compressed -- a
 * JPEG does not shrink, and deflating it only costs CPU.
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

  /** "0001-ETBIC-MUM/2026" → "0001-ETBIC-MUM-2026": safe as a folder name. */
  static folder(qrCode: string): string {
    return qrCode.replace(/[^A-Za-z0-9-]+/g, '-').replace(/^-+|-+$/g, '');
  }

  /** Everything that goes in the ZIP for this month, before any byte is read. */
  async plan(month: string): Promise<{ csv: string; photos: ZipPhoto[] }> {
    const { from, to } = MonthExportService.range(month);
    const report = await this.samples.dashboardReport(from, to);
    const rows = report.patients;

    // Which trips of which patient fall in the month: only their photos go in.
    const trips = new Map<string, Set<number>>();
    for (const r of rows) {
      (
        trips.get(r.qrCode) ?? trips.set(r.qrCode, new Set()).get(r.qrCode)!
      ).add(r.trip);
    }
    const samples = trips.size
      ? await this.prisma.sample.findMany({
          where: { qrCode: { in: [...trips.keys()] } },
          orderBy: { qrCode: 'asc' },
          select: {
            qrCode: true,
            formPhotoKey: true,
            formPhotoKeys: true,
            annexurePhotoKey: true,
            legs: {
              orderBy: { occurredAt: 'asc' },
              select: {
                round: true,
                stage: true,
                boxPhotoKey: true,
                samplePhotoKey: true,
                ackSignatureKey: true,
                annexurePhotoKeys: true,
              },
            },
          },
        })
      : [];

    const photos: ZipPhoto[] = [];
    const ext = (key: string) => /\.[a-z]+$/.exec(key)?.[0] ?? '.jpg';
    for (const s of samples) {
      const dir = MonthExportService.folder(s.qrCode);
      const wanted = trips.get(s.qrCode)!;
      const add = (path: string, key: string | null) => {
        if (key) photos.push({ name: `${dir}/${path}${ext(key)}`, key });
      };
      // The referral form and the old single annexure belong to the first
      // visit, so they come with it.
      if (wanted.has(1)) {
        s.formPhotoKeys.forEach((k, i) => add(`referral-form-${i + 1}`, k));
        if (!s.formPhotoKeys.length) add('referral-form', s.formPhotoKey);
        add('annexure', s.annexurePhotoKey);
      }
      for (const leg of s.legs) {
        if (!wanted.has(leg.round)) continue;
        const where = leg.stage === 'SUBMIT_TO_LAB' ? 'lab' : 'collection';
        const trip = `trip-${leg.round}`;
        add(`${trip}/${where}-box`, leg.boxPhotoKey);
        add(`${trip}/${where}-sample`, leg.samplePhotoKey);
        add(`${trip}/${where}-signature`, leg.ackSignatureKey);
        leg.annexurePhotoKeys.forEach((k, i) =>
          add(`${trip}/annexure-${i + 1}`, k),
        );
      }
    }

    const labels = new Map(report.specimens.map((s) => [s.key, s.label]));
    return { csv: MonthExportService.csv(rows, labels), photos };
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
    for (const { month, csv, photos } of parts) {
      const dir = nested ? `${month}/` : '';
      zip.append(csv, { name: `${dir}MJK-samples-${month}.csv` });
      for (const p of photos) {
        if (signal?.aborted) {
          zip.abort();
          return;
        }
        try {
          const body = await this.storage.getStream(p.key);
          zip.append(body, { name: `${dir}${p.name}` });
          // One at a time: wait until this photo is in the ZIP before opening
          // the next, so at most one storage stream is ever open.
          await once(zip, 'entry', { signal });
        } catch (e) {
          if (signal?.aborted) {
            zip.abort();
            return;
          }
          missing.push(
            `${dir}${p.name}\t${e instanceof Error ? e.message : 'error'}`,
          );
        }
      }
    }
    if (missing.length) {
      zip.append(
        `These photos could not be read and are not in this file:\n\n${missing.join('\n')}\n`,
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
      'Photos folder',
    ];
    const body = rows.map((r, i) => {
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
        `${MonthExportService.folder(r.qrCode)}/trip-${r.trip}`,
      ];
    });
    // BOM so Excel reads the °C and any non-ASCII names correctly.
    return (
      '﻿' + [head, ...body].map((row) => row.map(cell).join(',')).join('\r\n')
    );
  }
}
