import { BadRequestException, Injectable } from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service';
import type { InvoiceDto } from './dto/sample.dto';

/**
 * Rebuilds the old billing rules:
 *  - SAMPLE:    completed, not-yet-billed samples in a district × rate
 *  - KILOMETER: sum of every leg's odometer reading for those samples × rate
 *
 * Both mark what they billed (`invoicedAt` / invoice items) so a second run over
 * the same period cannot bill it twice — the old system tracked this with
 * `sample_invoice_status` / `kilometer_invoice_status` flags.
 */
@Injectable()
export class InvoicesService {
  constructor(private readonly prisma: PrismaService) {}

  private range(dto: InvoiceDto) {
    const from = new Date(dto.fromDate);
    const to = new Date(dto.toDate);
    if (Number.isNaN(from.getTime()) || Number.isNaN(to.getTime())) {
      throw new BadRequestException('Invalid date range');
    }
    if (from > to) throw new BadRequestException('fromDate is after toDate');
    // Include the whole of the final day.
    to.setHours(23, 59, 59, 999);
    return { from, to };
  }

  /** What would be billed, without writing anything. */
  async preview(dto: InvoiceDto) {
    const { from, to } = this.range(dto);

    const samples = await this.prisma.sample.findMany({
      where: {
        district: { equals: dto.district, mode: 'insensitive' },
        status: 'COMPLETED',
        invoicedAt: dto.kind === 'SAMPLE' ? null : undefined,
        updatedAt: { gte: from, lte: to },
      },
      select: {
        id: true,
        qrCode: true,
        patientName: true,
        updatedAt: true,
        gpsDistanceM: true,
        legs: {
          select: { id: true, stage: true, odometerKm: true, invoicedAt: true },
        },
      },
    });

    if (dto.kind === 'SAMPLE') {
      const total = samples.length;
      return {
        kind: dto.kind,
        district: dto.district,
        rate: dto.rate,
        total,
        amount: +(total * dto.rate).toFixed(2),
        samples: samples.map((s) => ({
          id: s.id,
          qrCode: s.qrCode,
          patientName: s.patientName,
        })),
      };
    }

    // Kilometres are billed from the **GPS track**, not from typed odometer
    // readings — a number typed into a form is not evidence, and the whole point
    // of verified live location is that distance can be proven.
    //
    // The odometer difference is still reported per sample as a cross-check, and
    // `legacyReadingTotal` shows what the old system would have billed (it summed
    // the four raw readings, charging ~6,500 km for a 23 km trip).
    let total = 0;
    let odometerTotal = 0;
    let legacyReadingTotal = 0;
    let withoutTrack = 0;
    const lines: {
      id: string;
      qrCode: string;
      kilometers: number;
      source: 'gps' | 'odometer';
      odometerKm: number | null;
    }[] = [];

    for (const s of samples) {
      const unbilled = s.legs.filter((l) => l.invoicedAt === null);
      if (!unbilled.length) continue;

      const readings = unbilled
        .map((l) => l.odometerKm)
        .filter((k): k is number => typeof k === 'number' && k > 0);
      const odometerKm =
        readings.length >= 2 ? Math.max(...readings) - Math.min(...readings) : null;
      legacyReadingTotal += readings.reduce((a, b) => a + b, 0);

      const gpsKm =
        s.gpsDistanceM != null ? Math.round(s.gpsDistanceM / 1000) : null;

      // Fall back to the odometer only when no usable track exists, and say so.
      const kilometers = gpsKm ?? odometerKm ?? 0;
      const source: 'gps' | 'odometer' = gpsKm != null ? 'gps' : 'odometer';
      if (gpsKm == null) withoutTrack++;

      if (kilometers > 0) {
        total += kilometers;
        odometerTotal += odometerKm ?? 0;
        lines.push({
          id: s.id,
          qrCode: s.qrCode,
          kilometers,
          source,
          odometerKm,
        });
      }
    }

    return {
      kind: dto.kind,
      district: dto.district,
      rate: dto.rate,
      total,
      amount: +(total * dto.rate).toFixed(2),
      /** Cross-checks, for the admin to eyeball before generating. */
      odometerTotal,
      legacyReadingTotal,
      samplesWithoutGpsTrack: withoutTrack,
      samples: lines,
    };
  }

  async generate(dto: InvoiceDto, actorId: string) {
    const { from, to } = this.range(dto);
    const preview = await this.preview(dto);

    if (preview.total === 0) {
      throw new BadRequestException(
        'Nothing to invoice for that district and period',
      );
    }

    const sampleIds = preview.samples.map((s) => s.id);

    return this.prisma.$transaction(async (tx) => {
      const invoice = await tx.transportInvoice.create({
        data: {
          kind: dto.kind,
          district: dto.district,
          fromDate: from,
          toDate: to,
          rate: dto.rate,
          total: preview.total,
          amount: preview.amount,
          createdById: actorId,
          items: {
            create: preview.samples.map((s) => ({
              sampleId: s.id,
              kilometers:
                'kilometers' in s ? (s.kilometers as number) : undefined,
            })),
          },
        },
        include: { items: true },
      });

      // Mark what was billed so it never appears on another invoice.
      if (dto.kind === 'SAMPLE') {
        await tx.sample.updateMany({
          where: { id: { in: sampleIds } },
          data: { invoicedAt: new Date() },
        });
      } else {
        await tx.sampleLeg.updateMany({
          where: { sampleId: { in: sampleIds }, invoicedAt: null },
          data: { invoicedAt: new Date() },
        });
      }

      await tx.auditLog.create({
        data: {
          actorId,
          action: `transport.invoice.${dto.kind.toLowerCase()}`,
          entity: 'invoice',
          entityId: invoice.id,
          detail: {
            district: dto.district,
            total: preview.total,
            amount: preview.amount,
          },
        },
      });

      return invoice;
    });
  }

  list(district?: string) {
    return this.prisma.transportInvoice.findMany({
      where: district
        ? { district: { equals: district, mode: 'insensitive' } }
        : undefined,
      orderBy: { createdAt: 'desc' },
      include: {
        createdBy: { select: { id: true, name: true } },
        _count: { select: { items: true } },
      },
    });
  }

  async findOne(id: string) {
    return this.prisma.transportInvoice.findUnique({
      where: { id },
      include: {
        createdBy: { select: { id: true, name: true } },
        items: {
          include: {
            sample: {
              select: { id: true, qrCode: true, patientName: true, district: true },
            },
          },
        },
      },
    });
  }
}
