import {
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { toUtcDateOnly } from '../common/date.util';
import { ScopeService } from '../common/scope.service';
import { PrismaService } from '../prisma/prisma.service';
import type { Actor } from '../documents/documents.service';
import type {
  CreatePatientDto,
  PatientQueryDto,
  UpdatePatientDto,
} from './dto/patient.dto';
import type { Prisma } from '../../generated/prisma/client';

@Injectable()
export class PatientsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly scope: ScopeService,
  ) {}

  async search(q: PatientQueryDto, actor: Actor) {
    // Staff only ever see patients in their assigned districts. The scope lives in
    // its own AND branch: writing user filters onto the same object would let
    // ?district=<other district> overwrite the restriction and leak records.
    const scope = await this.scope.patientWhere(actor);
    const filters: Prisma.PatientWhereInput = {};

    if (q.search?.trim()) {
      const term = q.search.trim();
      filters.OR = [
        { nikshayId: { startsWith: term } },
        { name: { contains: term, mode: 'insensitive' } },
        { phone: { contains: term } },
      ];
    }
    if (q.district) {
      filters.district = { equals: q.district, mode: 'insensitive' };
    }
    if (q.status) filters.status = q.status;
    if (q.patientStatus) filters.patientStatus = q.patientStatus;

    const where: Prisma.PatientWhereInput = { AND: [scope, filters] };

    const [total, items] = await this.prisma.$transaction([
      this.prisma.patient.count({ where }),
      this.prisma.patient.findMany({
        where,
        orderBy: [{ updatedAt: 'desc' }],
        skip: (q.page - 1) * q.limit,
        take: q.limit,
        select: {
          nikshayId: true,
          name: true,
          phone: true,
          district: true,
          status: true,
          patientStatus: true,
          diagnosisDate: true,
          _count: { select: { documents: true } },
        },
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

  async findOne(nikshayId: string, actor: Actor) {
    const patient = await this.prisma.patient.findUnique({
      where: { nikshayId },
      include: {
        documents: {
          orderBy: { createdAt: 'desc' },
          include: {
            type: { select: { id: true, name: true } },
            uploader: { select: { id: true, name: true } },
            region: { select: { id: true, name: true } },
          },
        },
        visitPatients: {
          include: {
            visit: {
              include: { facility: { select: { hfid: true, name: true } } },
            },
          },
        },
      },
    });
    if (!patient) throw new NotFoundException('Patient not found');
    await this.scope.assertCanAccessPatient(actor, patient.district);

    const { visitPatients, ...rest } = patient;
    return { ...rest, visits: visitPatients.map((vp) => vp.visit) };
  }

  async create(dto: CreatePatientDto, actorId: string) {
    const existing = await this.prisma.patient.findUnique({
      where: { nikshayId: dto.nikshayId },
    });
    if (existing) throw new ConflictException('Patient already exists');

    const { diagnosisDate, ...rest } = dto;
    const patient = await this.prisma.patient.create({
      data: {
        ...rest,
        episodeId: dto.nikshayId,
        diagnosisDate: toUtcDateOnly(diagnosisDate),
      },
    });
    await this.audit(actorId, 'patient.create', patient.nikshayId);
    return patient;
  }

  async update(nikshayId: string, dto: UpdatePatientDto, actorId: string) {
    await this.ensureExists(nikshayId);
    const { diagnosisDate, ...rest } = dto;
    const patient = await this.prisma.patient.update({
      where: { nikshayId },
      data: {
        ...rest,
        ...(diagnosisDate ? { diagnosisDate: toUtcDateOnly(diagnosisDate) } : {}),
      },
    });
    await this.audit(actorId, 'patient.update', nikshayId, { ...dto });
    return patient;
  }

  async remove(nikshayId: string, actorId: string) {
    await this.ensureExists(nikshayId);
    await this.prisma.patient.delete({ where: { nikshayId } });
    await this.audit(actorId, 'patient.delete', nikshayId);
    return { deleted: true };
  }

  /** Distinct values for the search filters, restricted to what the actor may see. */
  async filterOptions(actor: Actor) {
    const scope = await this.scope.patientWhere(actor);
    // Combine with AND, never a spread: `{ ...scope, district: {...} }` would let
    // the second `district` key silently overwrite the scope restriction.
    const scoped = (extra: Prisma.PatientWhereInput): Prisma.PatientWhereInput =>
      ({ AND: [scope, extra] });

    const [districts, statuses, patientStatuses] = await Promise.all([
      this.prisma.patient.findMany({
        distinct: ['district'],
        where: scoped({ district: { not: null } }),
        select: { district: true },
        orderBy: { district: 'asc' },
      }),
      this.prisma.patient.findMany({
        distinct: ['status'],
        where: scoped({ status: { not: null } }),
        select: { status: true },
      }),
      this.prisma.patient.findMany({
        distinct: ['patientStatus'],
        where: scoped({ patientStatus: { not: null } }),
        select: { patientStatus: true },
      }),
    ]);
    return {
      districts: districts.map((d) => d.district),
      statuses: statuses.map((s) => s.status),
      patientStatuses: patientStatuses.map((s) => s.patientStatus),
    };
  }

  private async ensureExists(nikshayId: string) {
    const patient = await this.prisma.patient.findUnique({
      where: { nikshayId },
      select: { nikshayId: true },
    });
    if (!patient) throw new NotFoundException('Patient not found');
  }

  private audit(
    actorId: string,
    action: string,
    entityId: string,
    detail?: object,
  ) {
    return this.prisma.auditLog.create({
      data: { actorId, action, entity: 'patient', entityId, detail },
    });
  }
}
