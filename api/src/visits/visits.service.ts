import {
  BadRequestException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { randomUUID } from 'node:crypto';
import { extname } from 'node:path';
import { PrismaService } from '../prisma/prisma.service';
import { StorageService } from '../storage/storage.service';
import type { Actor } from '../documents/documents.service';
import type { Prisma } from '../../generated/prisma/client';
import type {
  CreateVisitDto,
  UpdateVisitDto,
  VisitQueryDto,
} from './dto/visit.dto';

const ALLOWED_IMAGE = /\.(jpe?g|png|gif|webp|heic)$/i;

const VISIT_INCLUDE = {
  staff: { select: { id: true, name: true } },
  facility: { select: { hfid: true, name: true, district: true } },
  images: { select: { id: true, s3Key: true } },
  patients: { select: { nikshayId: true } },
} satisfies Prisma.VisitInclude;

@Injectable()
export class VisitsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly storage: StorageService,
  ) {}

  async list(q: VisitQueryDto, actor: Actor) {
    const where: Prisma.VisitWhereInput = {};

    // Staff see only their own visits; admins may filter by any staff member.
    where.staffId = actor.role === 'ADMIN' ? q.staffId : actor.id;
    if (where.staffId === undefined) delete where.staffId;

    if (q.facilityId) where.facilityId = q.facilityId;
    if (q.from || q.to) {
      where.visitedAt = {
        ...(q.from ? { gte: new Date(q.from) } : {}),
        ...(q.to ? { lte: new Date(q.to) } : {}),
      };
    }

    const [total, items] = await this.prisma.$transaction([
      this.prisma.visit.count({ where }),
      this.prisma.visit.findMany({
        where,
        orderBy: { visitedAt: 'desc' },
        skip: (q.page - 1) * q.limit,
        take: q.limit,
        include: VISIT_INCLUDE,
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

  async findOne(id: string, actor: Actor) {
    const visit = await this.prisma.visit.findUnique({
      where: { id },
      include: VISIT_INCLUDE,
    });
    if (!visit) throw new NotFoundException('Visit not found');
    this.assertCanTouch(visit.staffId, actor);
    return visit;
  }

  async create(dto: CreateVisitDto, actor: Actor) {
    if (dto.facilityId) await this.ensureFacility(dto.facilityId);
    const nikshayIds = await this.validPatientIds(dto.nikshayIds, actor.id);

    const visit = await this.prisma.visit.create({
      data: {
        staffId: actor.id,
        facilityId: dto.facilityId,
        doctorName: dto.doctorName,
        reason: dto.reason,
        isVisited: dto.isVisited ?? false,
        isPresent: dto.isPresent ?? false,
        visitedAt: dto.visitedAt ? new Date(dto.visitedAt) : undefined,
        patients: {
          create: nikshayIds.map((nikshayId) => ({ nikshayId })),
        },
      },
      include: VISIT_INCLUDE,
    });

    await this.audit(actor.id, 'visit.create', visit.id, {
      facilityId: dto.facilityId,
    });
    return visit;
  }

  async update(id: string, dto: UpdateVisitDto, actor: Actor) {
    const visit = await this.prisma.visit.findUnique({ where: { id } });
    if (!visit) throw new NotFoundException('Visit not found');
    this.assertCanTouch(visit.staffId, actor);

    const { nikshayIds, ...fields } = dto;
    if (nikshayIds) {
      const valid = await this.validPatientIds(nikshayIds, actor.id);
      await this.prisma.$transaction([
        this.prisma.visitPatient.deleteMany({ where: { visitId: id } }),
        this.prisma.visitPatient.createMany({
          data: valid.map((nikshayId) => ({ visitId: id, nikshayId })),
        }),
      ]);
    }

    const updated = await this.prisma.visit.update({
      where: { id },
      data: fields,
      include: VISIT_INCLUDE,
    });
    await this.audit(actor.id, 'visit.update', id, { ...dto });
    return updated;
  }

  async addImages(
    id: string,
    files: Express.Multer.File[],
    actor: Actor,
  ) {
    const visit = await this.prisma.visit.findUnique({ where: { id } });
    if (!visit) throw new NotFoundException('Visit not found');
    this.assertCanTouch(visit.staffId, actor);
    if (!files?.length) throw new BadRequestException('No images uploaded');

    const created: { id: number; s3Key: string | null }[] = [];
    for (const file of files) {
      if (!ALLOWED_IMAGE.test(file.originalname)) {
        throw new BadRequestException(
          `${file.originalname}: only image files are allowed`,
        );
      }
      const key = `visits/${id}/${randomUUID()}${extname(file.originalname).toLowerCase()}`;
      await this.storage.put(key, file.buffer, file.mimetype);
      const row = await this.prisma.visitImage.create({
        data: { visitId: id, s3Key: key },
        select: { id: true, s3Key: true },
      });
      created.push(row);
    }

    await this.audit(actor.id, 'visit.images.add', id, {
      count: created.length,
    });
    return created;
  }

  /** Short-lived URL for one visit image. */
  async imageUrl(visitId: string, imageId: number, actor: Actor) {
    const image = await this.prisma.visitImage.findFirst({
      where: { id: imageId, visitId },
      include: { visit: { select: { staffId: true } } },
    });
    if (!image) throw new NotFoundException('Image not found');
    this.assertCanTouch(image.visit.staffId, actor);

    if (!image.s3Key) {
      if (!image.legacyUrl) {
        throw new NotFoundException('This image has no stored file');
      }
      return { url: image.legacyUrl, legacy: true, expiresIn: null };
    }
    return {
      url: await this.storage.getSignedUrl(image.s3Key),
      legacy: false,
      expiresIn: 900,
    };
  }

  async remove(id: string, actor: Actor) {
    const visit = await this.prisma.visit.findUnique({
      where: { id },
      include: { images: true },
    });
    if (!visit) throw new NotFoundException('Visit not found');
    this.assertCanTouch(visit.staffId, actor);

    await this.prisma.visit.delete({ where: { id } });
    await Promise.all(
      visit.images
        .filter((img) => img.s3Key)
        .map((img) => this.storage.delete(img.s3Key!).catch(() => undefined)),
    );
    await this.audit(actor.id, 'visit.delete', id);
    return { deleted: true };
  }

  /** Staff may only read/modify their own visits. */
  private assertCanTouch(staffId: string, actor: Actor) {
    if (actor.role !== 'ADMIN' && staffId !== actor.id) {
      throw new ForbiddenException('Not your visit');
    }
  }

  /**
   * Field staff meet patients before the Nikshay export catches up, so unknown ids
   * create a stub patient rather than blocking the visit. The id format is still
   * enforced (a typo must not silently become a new patient record) and every
   * auto-creation is audited so stubs can be reconciled with the next import.
   */
  private async validPatientIds(
    ids: string[] | undefined,
    actorId: string,
  ): Promise<string[]> {
    if (!ids?.length) return [];
    const unique = [...new Set(ids.map((id) => id.trim()))].filter(Boolean);

    const malformed = unique.filter((id) => !/^\d{6,12}$/.test(id));
    if (malformed.length) {
      throw new BadRequestException(
        `Invalid Nikshay ids (must be 6-12 digits): ${malformed.join(', ')}`,
      );
    }

    const found = await this.prisma.patient.findMany({
      where: { nikshayId: { in: unique } },
      select: { nikshayId: true },
    });
    const missing = unique.filter(
      (id) => !found.some((f) => f.nikshayId === id),
    );

    for (const nikshayId of missing) {
      await this.prisma.patient.create({ data: { nikshayId } });
      await this.audit(actorId, 'patient.autocreate', nikshayId, {
        source: 'visit',
      });
    }
    return unique;
  }

  private async ensureFacility(hfid: number) {
    const facility = await this.prisma.facility.findUnique({ where: { hfid } });
    if (!facility) throw new BadRequestException('Facility not found');
  }

  private audit(
    actorId: string,
    action: string,
    entityId: string,
    detail?: object,
  ) {
    return this.prisma.auditLog.create({
      data: {
        actorId,
        action,
        entity: action.startsWith('patient.') ? 'patient' : 'visit',
        entityId,
        detail,
      },
    });
  }
}
