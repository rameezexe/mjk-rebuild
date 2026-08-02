import { BadRequestException, Injectable, Logger } from '@nestjs/common';
import * as ExcelJS from 'exceljs';
import { Readable } from 'node:stream';
import { toUtcDateOnly } from '../common/date.util';
import { PrismaService } from '../prisma/prisma.service';

/** Nikshay exports use human column headers. Normalize to a comparable key. */
const norm = (s: string) => s.toLowerCase().replace(/[^a-z0-9]/g, '');

/** normalized header -> Patient field */
const COLUMN_MAP: Record<string, string> = {
  episodeid: 'nikshayId',
  nikshayid: 'nikshayId',
  patientid: 'nikshayId',
  patientname: 'name',
  name: 'name',
  primaryphone: 'phone',
  phone: 'phone',
  mobilenumber: 'phone',
  patientstatus: 'patientStatus',
  status: 'status',
  diagnosisdate: 'diagnosisDate',
  currentdistrict: 'district',
  district: 'district',
  currentfacilityphi: 'facilityPhi',
  facilityphi: 'facilityPhi',
  dbt: 'dbt',
  dm: 'dm',
  hiv: 'hiv',
  udst: 'udst',
  contacttracing: 'contactTracing',
  diagnosis: 'diagnosis',
};

const DATE_FIELDS = new Set(['diagnosisDate']);

export interface ImportResult {
  totalRows: number;
  created: number;
  updated: number;
  skipped: number;
  errors: { row: number; reason: string }[];
  unmappedColumns: string[];
}

@Injectable()
export class PatientImportService {
  private readonly logger = new Logger(PatientImportService.name);

  constructor(private readonly prisma: PrismaService) {}

  async importFile(
    buffer: Buffer,
    filename: string,
    actorId: string,
  ): Promise<ImportResult> {
    const rows = filename.toLowerCase().endsWith('.csv')
      ? await this.readCsv(buffer)
      : await this.readXlsx(buffer);

    if (!rows.length) throw new BadRequestException('File has no data rows');

    const result = await this.upsertRows(rows);
    await this.prisma.auditLog.create({
      data: {
        actorId,
        action: 'patient.import',
        entity: 'patient',
        detail: {
          filename,
          totalRows: result.totalRows,
          created: result.created,
          updated: result.updated,
          skipped: result.skipped,
        },
      },
    });
    return result;
  }

  private async readXlsx(buffer: Buffer) {
    const wb = new ExcelJS.Workbook();
    await wb.xlsx.load(buffer as unknown as ArrayBuffer);
    const sheet = wb.worksheets[0];
    if (!sheet) throw new BadRequestException('Workbook has no sheets');
    return this.sheetToObjects(sheet);
  }

  private async readCsv(buffer: Buffer) {
    const wb = new ExcelJS.Workbook();
    const sheet = await wb.csv.read(Readable.from(buffer.toString('utf8')));
    return this.sheetToObjects(sheet);
  }

  private sheetToObjects(sheet: ExcelJS.Worksheet) {
    const headerRow = sheet.getRow(1);
    const headers: string[] = [];
    headerRow.eachCell({ includeEmpty: true }, (cell, col) => {
      headers[col] = String(cell.value ?? '').trim();
    });

    const rows: { raw: Record<string, unknown>; rowNumber: number }[] = [];
    sheet.eachRow({ includeEmpty: false }, (row, rowNumber) => {
      if (rowNumber === 1) return;
      const raw: Record<string, unknown> = {};
      row.eachCell({ includeEmpty: false }, (cell, col) => {
        const header = headers[col];
        if (header) raw[header] = this.cellValue(cell);
      });
      if (Object.keys(raw).length) rows.push({ raw, rowNumber });
    });
    return rows;
  }

  private cellValue(cell: ExcelJS.Cell): unknown {
    const v = cell.value;
    if (v && typeof v === 'object') {
      if (v instanceof Date) return v;
      if ('text' in v) return (v as { text: string }).text; // hyperlink/rich text
      if ('result' in v) return (v as { result: unknown }).result; // formula
    }
    return v;
  }

  private async upsertRows(
    rows: { raw: Record<string, unknown>; rowNumber: number }[],
  ): Promise<ImportResult> {
    const result: ImportResult = {
      totalRows: rows.length,
      created: 0,
      updated: 0,
      skipped: 0,
      errors: [],
      unmappedColumns: [],
    };

    const unmapped = new Set<string>();
    for (const header of Object.keys(rows[0].raw)) {
      if (!COLUMN_MAP[norm(header)]) unmapped.add(header);
    }
    result.unmappedColumns = [...unmapped];

    for (const { raw, rowNumber } of rows) {
      const data: Record<string, unknown> = {};
      for (const [header, value] of Object.entries(raw)) {
        const field = COLUMN_MAP[norm(header)];
        if (!field) continue;
        const parsed = this.coerce(field, value);
        if (parsed !== undefined) data[field] = parsed;
      }

      const nikshayId = data.nikshayId as string | undefined;
      if (!nikshayId) {
        result.skipped++;
        result.errors.push({ row: rowNumber, reason: 'missing Episode/Nikshay ID' });
        continue;
      }
      delete data.nikshayId;

      try {
        const existing = await this.prisma.patient.findUnique({
          where: { nikshayId },
          select: { nikshayId: true },
        });
        await this.prisma.patient.upsert({
          where: { nikshayId },
          create: { nikshayId, episodeId: nikshayId, ...data },
          update: data,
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
    this.logger.log(
      `import: ${result.created} created, ${result.updated} updated, ${result.skipped} skipped`,
    );
    return result;
  }

  private coerce(field: string, value: unknown): unknown {
    if (value === null || value === undefined || value === '') return undefined;
    if (field === 'nikshayId') return String(value).trim();
    if (DATE_FIELDS.has(field)) return toUtcDateOnly(value);
    return String(value).trim();
  }
}
