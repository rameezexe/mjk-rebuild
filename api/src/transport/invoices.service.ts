import { BadRequestException, Injectable } from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service';
import type { InvoiceDto } from './dto/sample.dto';

/**
 * Per-sample billing: completed, not-yet-billed samples in a district × rate.
 *
 * Billing marks what it billed (`invoicedAt`) so a second run over the same
 * period cannot bill it twice — the old system tracked this with a
 * `sample_invoice_status` flag.
 *
 * Kilometre invoicing was removed when riders moved to a fixed salary. The
 * KILOMETER enum value and the `kilometers` column stay so invoices already
 * raised under the old scheme still open; nothing generates them any more.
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
        invoicedAt: null,
        updatedAt: { gte: from, lte: to },
      },
      select: { id: true, qrCode: true, patientName: true },
    });

    const total = samples.length;
    return {
      kind: dto.kind,
      district: dto.district,
      rate: dto.rate,
      total,
      amount: +(total * dto.rate).toFixed(2),
      samples,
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
          items: { create: preview.samples.map((s) => ({ sampleId: s.id })) },
        },
        include: { items: true },
      });

      // Mark what was billed so it never appears on another invoice.
      await tx.sample.updateMany({
        where: { id: { in: sampleIds } },
        data: { invoicedAt: new Date() },
      });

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
