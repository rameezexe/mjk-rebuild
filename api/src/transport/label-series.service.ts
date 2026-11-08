import { BadRequestException, Injectable } from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service';
import { parseEtbic, type EtbicLabel } from './etbic-label';

/**
 * The NGO's spreadsheets print one stool label per patient, `…/ST/2026`, but
 * since CHG-1 a patient has four: `ST-1`..`ST-4`. Importing the sheet as it
 * stands must give the four, never the retired single code -- which would
 * otherwise come back as valid stock on every re-import.
 */
const expandLegacyStool = (label: EtbicLabel): EtbicLabel[] => {
  if (label.specimenKind !== 'STOOL') return [label];
  return [1, 2, 3, 4].map((n) => ({
    ...label,
    code: label.code.replace('/ST/', `/ST-${n}/`),
    specimenKind: `STOOL_${n}`,
  }));
};

/**
 * The NGO's pre-printed label inventory.
 *
 * The series is finite and issued in advance — 1,850 serials across Mumbai,
 * Delhi and Chennai, nine tube labels each — so unlike the MJK codes it replaces,
 * a label's validity is a database question, not an arithmetic one. This service
 * owns getting them in, reporting what is left, and handing a city's list to a
 * rider's device so the app can still judge a scan with no signal.
 *
 * See docs/qr-label-series.md for the format and the decisions behind it.
 */
@Injectable()
export class LabelSeriesService {
  constructor(private readonly prisma: PrismaService) {}

  /**
   * Takes the codes parsed out of the NGO's spreadsheet and stores the ones we
   * do not already have.
   *
   * Idempotent on purpose. Re-importing the same file is not an error — it is
   * the normal way to confirm a city landed completely, and an import of 11,100
   * rows is exactly the kind of thing someone runs twice because they are not
   * sure the first one finished. `skipDuplicates` makes the second run a no-op
   * that reports honestly rather than a constraint violation.
   */
  async importCodes(codes: string[]) {
    if (!codes.length) throw new BadRequestException('No codes supplied');

    const parsed: EtbicLabel[] = [];
    const invalid: string[] = [];
    // A code appearing twice in one paste would make createMany's own duplicate
    // handling ambiguous, so collapse within the batch first.
    const seen = new Set<string>();

    for (const raw of codes) {
      if (!raw?.trim()) continue;
      const label = parseEtbic(raw);
      if (!label) {
        invalid.push(raw.trim());
        continue;
      }
      for (const l of expandLegacyStool(label)) {
        if (seen.has(l.code)) continue;
        seen.add(l.code);
        parsed.push(l);
      }
    }

    // Refuse the whole batch if anything failed to parse. A partial import of a
    // label series is worse than none: the gaps are invisible in a stock count,
    // and the rider only finds out when a tube in their hand is rejected.
    if (invalid.length) {
      throw new BadRequestException({
        message: `${invalid.length} code(s) are not valid ETBIC labels; nothing was imported`,
        invalid: invalid.slice(0, 20),
      });
    }

    // A serial whose old `ST` tube was already collected has had its first
    // stool: an `ST-1` beside it would let the patient give five.
    const claimedSt = await this.prisma.sampleLabel.findMany({
      where: {
        serial: { in: [...new Set(parsed.map((l) => l.serial))] },
        specimenKind: 'STOOL',
        sampleId: { not: null },
      },
      select: { serial: true },
    });
    const hadStool = new Set(claimedSt.map((l) => l.serial));
    const toAdd = parsed.filter(
      (l) => !(l.specimenKind === 'STOOL_1' && hadStool.has(l.serial)),
    );

    const { count } = await this.prisma.sampleLabel.createMany({
      data: toAdd.map((l) => ({
        code: l.code,
        serial: l.serial,
        cityCode: l.cityCode,
        specimenKind: l.specimenKind,
        year: l.year,
      })),
      skipDuplicates: true,
    });

    return {
      seen: parsed.length,
      added: count,
      alreadyPresent: parsed.length - count,
    };
  }

  /**
   * Per-city stock: how many serials exist, how many have been used, how many
   * are left. Counted over serials rather than codes because a serial is one
   * patient — "612 left in Mumbai" means 612 more children can be registered,
   * which is the number someone actually needs.
   */
  async stock() {
    const rows = await this.prisma.sampleLabel.groupBy({
      by: ['cityCode', 'serial'],
      _count: { sampleId: true },
    });

    const byCity = new Map<string, { total: number; used: number }>();
    for (const r of rows) {
      const city = byCity.get(r.cityCode) ?? { total: 0, used: 0 };
      city.total += 1;
      // _count on a nullable column counts non-nulls, so any claimed tube marks
      // the serial as in use.
      if (r._count.sampleId > 0) city.used += 1;
      byCity.set(r.cityCode, city);
    }

    return [...byCity.entries()]
      .map(([cityCode, c]) => ({
        cityCode,
        serials: c.total,
        used: c.used,
        remaining: c.total - c.used,
      }))
      .sort((a, b) => a.cityCode.localeCompare(b.cityCode));
  }

  /**
   * The label pool for one city, for the rider's device to cache.
   *
   * Serials only, not all nine codes: the suffixes are fixed, so the app can
   * rebuild every valid code from a serial and the payload stays a ninth of the
   * size. Mumbai is 850 entries — small enough to hold offline, which is the
   * whole point. Without this the app cannot tell an unissued label from a real
   * one until it reaches the server, by which time the rider has left the
   * patient.
   *
   * Claimed tubes are included, flagged. The app warns "already collected" on
   * the spot instead of letting the rider fill in a whole form first.
   *
   * Flagged **per tube**, not per serial. A patient gives stool on one visit and
   * a swab on another, so a serial with one tube gone is not a used-up serial --
   * it is a patient with eight tubes still to give. Flagging the whole serial, as
   * this once did, told the rider on the second visit that the sheet belonged to
   * somebody else.
   */
  async pool(cityCode: string) {
    const city = cityCode?.trim().toUpperCase();
    if (!city || !/^[A-Z]{3}$/.test(city)) {
      throw new BadRequestException('cityCode must be three letters, e.g. MUM');
    }

    const rows = await this.prisma.sampleLabel.findMany({
      where: { cityCode: city },
      select: { code: true, serial: true, sampleId: true },
      orderBy: { code: 'asc' },
    });

    const bySerial = new Map<string, string[]>();
    for (const r of rows) {
      if (r.sampleId == null) continue;
      const taken = bySerial.get(r.serial);
      if (taken) taken.push(r.code);
      else bySerial.set(r.serial, [r.code]);
    }

    const serials = [...new Set(rows.map((r) => r.serial))].sort((a, b) =>
      a.localeCompare(b),
    );

    return {
      cityCode: city,
      updatedAt: new Date().toISOString(),
      serials: serials.map((serial) => {
        const taken = bySerial.get(serial) ?? [];
        return {
          serial,
          /// The tubes of this sheet already collected, by full printed code.
          takenCodes: taken,
          /// Retained for APKs that predate per-tube flags: to them a serial
          /// with any tube gone still reads as unavailable, which is the old
          /// behaviour and is safe -- it refuses a second collection offline
          /// rather than mis-filing one.
          used: taken.length > 0,
        };
      }),
    };
  }
}
