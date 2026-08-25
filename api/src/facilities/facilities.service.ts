import {
  BadRequestException,
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import * as ExcelJS from 'exceljs';
import { Readable } from 'node:stream';
import { PrismaService } from '../prisma/prisma.service';
import type { Prisma } from '../../generated/prisma/client';
import type {
  CreateFacilityDto,
  FacilityQueryDto,
  UpdateFacilityDto,
} from './dto/facility.dto';

const norm = (s: string) => s.toLowerCase().replace(/[^a-z0-9]/g, '');

/** Header aliases seen in the NGO's facility spreadsheets. */
const COLUMN_MAP: Record<string, string> = {
  hfid: 'hfid',
  facilityid: 'hfid',
  facilityname: 'name',
  name: 'name',
  facilityaddress: 'address',
  address: 'address',
  facilitycontact: 'contact',
  contact: 'contact',
  contactnumber: 'contact',
  type: 'type',
  facilitytype: 'type',
  state: 'state',
  statename: 'state',
  district: 'district',
  districtname: 'district',
  tbunitname: 'tbUnitName',
  tbunit: 'tbUnitName',
  tu: 'tbUnitName',
  hub: 'hub',
  hubname: 'hub',
  contactpersonname: 'contactPersonName',
  contactpersondesignation: 'contactPersonDesignation',
  staffemail: 'staffEmail',
};

export interface FacilityImportResult {
  totalRows: number;
  created: number;
  updated: number;
  skipped: number;
  errors: { row: number; reason: string }[];
  unmappedColumns: string[];
}

@Injectable()
export class FacilitiesService {
  constructor(private readonly prisma: PrismaService) {}

  async search(q: FacilityQueryDto) {
    const where: Prisma.FacilityWhereInput = {};

    if (q.search?.trim()) {
      const term = q.search.trim();
      const or: Prisma.FacilityWhereInput[] = [
        { name: { contains: term, mode: 'insensitive' } },
        { address: { contains: term, mode: 'insensitive' } },
        { tbUnitName: { contains: term, mode: 'insensitive' } },
        { hub: { contains: term, mode: 'insensitive' } },
      ];
      if (/^\d+$/.test(term)) or.push({ hfid: Number(term) });
      where.OR = or;
    }
    if (q.state) where.state = { equals: q.state, mode: 'insensitive' };
    if (q.district) where.district = { equals: q.district, mode: 'insensitive' };
    if (q.tbUnitName) {
      where.tbUnitName = { equals: q.tbUnitName, mode: 'insensitive' };
    }
    if (q.hub) where.hub = { equals: q.hub, mode: 'insensitive' };
    if (q.type) where.type = q.type;

    const [total, items] = await this.prisma.$transaction([
      this.prisma.facility.count({ where }),
      this.prisma.facility.findMany({
        where,
        orderBy: { name: 'asc' },
        skip: (q.page - 1) * q.limit,
        take: q.limit,
      }),
    ]);

    return {
      items,
      total,
      page: q.page,
      limit: q.limit,
      pages: Math.ceil(total / q.limit),
    };
  }

  async findOne(hfid: number) {
    const facility = await this.prisma.facility.findUnique({ where: { hfid } });
    if (!facility) throw new NotFoundException('Facility not found');
    return facility;
  }

  async create(dto: CreateFacilityDto, actorId: string) {
    const existing = await this.prisma.facility.findUnique({
      where: { hfid: dto.hfid },
    });
    if (existing) throw new ConflictException('Facility already exists');
    const facility = await this.prisma.facility.create({ data: dto });
    await this.audit(actorId, 'facility.create', String(dto.hfid));
    return facility;
  }

  async update(hfid: number, dto: UpdateFacilityDto, actorId: string) {
    await this.ensureExists(hfid);
    const facility = await this.prisma.facility.update({
      where: { hfid },
      data: dto,
    });
    await this.audit(actorId, 'facility.update', String(hfid), { ...dto });
    return facility;
  }

  async remove(hfid: number, actorId: string) {
    await this.ensureExists(hfid);

    // Transport runs point at this facility as a collection point or lab.
    // Deleting it would cut those records loose, so refuse and say what is in
    // the way.
    const [collected, forLab, legs] = await Promise.all([
      this.prisma.sample.count({ where: { collectionPointId: hfid } }),
      this.prisma.sample.count({ where: { labId: hfid } }),
      this.prisma.sampleLeg.count({ where: { facilityId: hfid } }),
    ]);
    const inUse = collected + forLab + legs;
    if (inUse > 0) {
      const parts = [
        collected + forLab &&
          `${collected + forLab} transport run${collected + forLab === 1 ? '' : 's'}`,
        legs && `${legs} run stage${legs === 1 ? '' : 's'}`,
      ].filter(Boolean);
      throw new ConflictException(
        `This facility is referenced by ${parts.join(', ')} and cannot be deleted. Edit it instead.`,
      );
    }

    await this.prisma.facility.delete({ where: { hfid } });
    await this.audit(actorId, 'facility.delete', String(hfid));
    return { deleted: true };
  }

  async filterOptions() {
    // state › district › TB unit › hub, plus type. One pass over the table and
    // dedupe here: five DISTINCT queries would cost more than reading a few
    // thousand short rows, and this keeps the shape obvious.
    const rows = await this.prisma.facility.findMany({
      select: {
        state: true,
        district: true,
        tbUnitName: true,
        hub: true,
        type: true,
      },
    });

    const collect = (pick: (r: (typeof rows)[number]) => string | null) =>
      [...new Set(rows.map(pick).filter((v): v is string => !!v))].sort();

    return {
      states: collect((r) => r.state),
      districts: collect((r) => r.district),
      tbUnits: collect((r) => r.tbUnitName),
      hubs: collect((r) => r.hub),
      types: collect((r) => r.type),
    };
  }

  async importFile(
    buffer: Buffer,
    filename: string,
    actorId: string,
  ): Promise<FacilityImportResult> {
    const wb = new ExcelJS.Workbook();
    const sheet = filename.toLowerCase().endsWith('.csv')
      ? await wb.csv.read(Readable.from(buffer.toString('utf8')))
      : ((await wb.xlsx.load(buffer as unknown as ArrayBuffer)).worksheets[0] ??
        undefined);
    if (!sheet) throw new BadRequestException('File has no readable sheet');

    const headers: string[] = [];
    sheet.getRow(1).eachCell({ includeEmpty: true }, (cell, col) => {
      headers[col] = String(cell.value ?? '').trim();
    });

    const result: FacilityImportResult = {
      totalRows: 0,
      created: 0,
      updated: 0,
      skipped: 0,
      errors: [],
      unmappedColumns: headers.filter((h) => h && !COLUMN_MAP[norm(h)]),
    };

    const rows: { data: Record<string, unknown>; rowNumber: number }[] = [];
    sheet.eachRow({ includeEmpty: false }, (row, rowNumber) => {
      if (rowNumber === 1) return;
      const data: Record<string, unknown> = {};
      row.eachCell({ includeEmpty: false }, (cell, col) => {
        const field = COLUMN_MAP[norm(headers[col] ?? '')];
        if (!field) return;
        const raw = cell.value;
        const value =
          raw && typeof raw === 'object' && 'text' in raw
            ? (raw as { text: string }).text
            : raw;
        if (value === null || value === undefined || value === '') return;
        data[field] =
          field === 'hfid' ? Number(value) : String(value).trim();
      });
      if (Object.keys(data).length) rows.push({ data, rowNumber });
    });

    result.totalRows = rows.length;

    for (const { data, rowNumber } of rows) {
      const hfid = data.hfid as number | undefined;
      if (!hfid || Number.isNaN(hfid)) {
        result.skipped++;
        result.errors.push({ row: rowNumber, reason: 'missing or invalid HFID' });
        continue;
      }
      const { hfid: _drop, ...fields } = data;
      if (!fields.name) {
        result.skipped++;
        result.errors.push({ row: rowNumber, reason: 'missing facility name' });
        continue;
      }
      try {
        const existing = await this.prisma.facility.findUnique({
          where: { hfid },
          select: { hfid: true },
        });
        await this.prisma.facility.upsert({
          where: { hfid },
          create: { hfid, name: String(fields.name), ...fields },
          update: fields,
        });
        existing ? result.updated++ : result.created++;
      } catch (err) {
        result.skipped++;
        result.errors.push({
          row: rowNumber,
          reason: err instanceof Error ? err.message : 'upsert failed',
        });
      }
    }

    if (result.errors.length > 50) result.errors = result.errors.slice(0, 50);
    await this.prisma.auditLog.create({
      data: {
        actorId,
        action: 'facility.import',
        entity: 'facility',
        detail: {
          filename,
          created: result.created,
          updated: result.updated,
          skipped: result.skipped,
        },
      },
    });
    return result;
  }

  private async ensureExists(hfid: number) {
    const facility = await this.prisma.facility.findUnique({
      where: { hfid },
      select: { hfid: true },
    });
    if (!facility) throw new NotFoundException('Facility not found');
  }

  private audit(
    actorId: string,
    action: string,
    entityId: string,
    detail?: object,
  ) {
    return this.prisma.auditLog.create({
      data: { actorId, action, entity: 'facility', entityId, detail },
    });
  }
}
