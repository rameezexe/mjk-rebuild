import {
  BadRequestException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { extname } from 'node:path';
import { randomUUID } from 'node:crypto';
import { ScopeService } from '../common/scope.service';
import { PrismaService } from '../prisma/prisma.service';
import { StorageService } from '../storage/storage.service';
import type { FileType } from '../../generated/prisma/enums';

const MIME_TO_TYPE: { test: RegExp; type: FileType }[] = [
  { test: /^image\//, type: 'IMAGE' },
  { test: /^application\/pdf$/, type: 'PDF' },
  { test: /^audio\//, type: 'AUDIO' },
];

/** Clients frequently send application/octet-stream, so fall back to extension. */
const EXT_TO_TYPE: { test: RegExp; type: FileType }[] = [
  { test: /\.(jpe?g|png|gif|webp|heic)$/i, type: 'IMAGE' },
  { test: /\.pdf$/i, type: 'PDF' },
  { test: /\.(mp3|m4a|aac|wav|ogg)$/i, type: 'AUDIO' },
];

/** Extensions we accept — patient documents are images, scans and voice notes. */
const ALLOWED_EXT = /\.(jpe?g|png|gif|webp|heic|pdf|mp3|m4a|aac|wav|ogg)$/i;

export interface Actor {
  id: string;
  role: string;
}

@Injectable()
export class DocumentsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly storage: StorageService,
    private readonly scope: ScopeService,
  ) {}

  async upload(
    nikshayId: string,
    file: Express.Multer.File,
    opts: { typeId?: number; regionId?: number },
    actor: Actor,
  ) {
    if (!ALLOWED_EXT.test(file.originalname)) {
      throw new BadRequestException(
        'Unsupported file type (allowed: images, pdf, audio)',
      );
    }
    const patient = await this.prisma.patient.findUnique({
      where: { nikshayId },
      select: { nikshayId: true, district: true },
    });
    if (!patient) throw new NotFoundException('Patient not found');
    await this.scope.assertCanAccessPatient(actor, patient.district);

    const regionId = await this.resolveRegion(opts.regionId, actor);
    if (opts.typeId) await this.ensureType(opts.typeId);

    const key = `patients/${nikshayId}/${randomUUID()}${extname(file.originalname).toLowerCase()}`;
    await this.storage.put(key, file.buffer, file.mimetype);

    const doc = await this.prisma.document.create({
      data: {
        patientId: nikshayId,
        uploaderId: actor.id,
        regionId,
        typeId: opts.typeId,
        fileType: this.detectType(file.mimetype, file.originalname),
        s3Key: key,
      },
      include: {
        type: { select: { id: true, name: true } },
        uploader: { select: { id: true, name: true } },
      },
    });

    await this.prisma.auditLog.create({
      data: {
        actorId: actor.id,
        action: 'document.upload',
        entity: 'document',
        entityId: doc.id,
        detail: { nikshayId, filename: file.originalname, key },
      },
    });
    return doc;
  }

  async listForPatient(nikshayId: string, actor: Actor) {
    const patient = await this.prisma.patient.findUnique({
      where: { nikshayId },
      select: { district: true },
    });
    if (!patient) throw new NotFoundException('Patient not found');
    await this.scope.assertCanAccessPatient(actor, patient.district);

    return this.prisma.document.findMany({
      where: { patientId: nikshayId },
      orderBy: { createdAt: 'desc' },
      include: {
        type: { select: { id: true, name: true } },
        uploader: { select: { id: true, name: true } },
        region: { select: { id: true, name: true } },
      },
    });
  }

  /** Short-lived link the browser can load directly (img/audio/pdf viewer). */
  async getAccessUrl(id: string, actor: Actor) {
    const doc = await this.prisma.document.findUnique({
      where: { id },
      include: { patient: { select: { district: true } } },
    });
    if (!doc) throw new NotFoundException('Document not found');
    await this.scope.assertCanAccessPatient(actor, doc.patient.district);

    // Historical rows were never copied into S3 (the NGO kept the files where
    // they are), so the original URL is the only locator we have for them.
    if (!doc.s3Key) {
      if (!doc.legacyUrl) {
        throw new NotFoundException('This document has no stored file');
      }
      return {
        url: doc.legacyUrl,
        fileType: doc.fileType,
        legacy: true,
        expiresIn: null,
      };
    }

    return {
      url: await this.storage.getSignedUrl(doc.s3Key),
      fileType: doc.fileType,
      legacy: false,
      expiresIn: 900,
    };
  }

  async remove(id: string, actor: Actor) {
    const doc = await this.prisma.document.findUnique({
      where: { id },
      include: { patient: { select: { district: true } } },
    });
    if (!doc) throw new NotFoundException('Document not found');
    await this.scope.assertCanAccessPatient(actor, doc.patient.district);
    if (actor.role !== 'ADMIN' && doc.uploaderId !== actor.id) {
      throw new ForbiddenException('You can only delete your own uploads');
    }

    await this.prisma.document.delete({ where: { id } });
    if (doc.s3Key) await this.storage.delete(doc.s3Key).catch(() => undefined);
    await this.prisma.auditLog.create({
      data: {
        actorId: actor.id,
        action: 'document.delete',
        entity: 'document',
        entityId: id,
        detail: { key: doc.s3Key, patientId: doc.patientId },
      },
    });
    return { deleted: true };
  }

  private detectType(mimetype: string, filename: string): FileType {
    return (
      MIME_TO_TYPE.find((m) => m.test.test(mimetype))?.type ??
      EXT_TO_TYPE.find((e) => e.test.test(filename))?.type ??
      'OTHER'
    );
  }

  /**
   * Staff may only tag uploads with a region they are assigned to; if they have
   * exactly one, it is implied. Admins may use any region.
   */
  private async resolveRegion(
    regionId: number | undefined,
    actor: Actor,
  ): Promise<number | undefined> {
    if (actor.role === 'ADMIN') {
      if (regionId) await this.ensureRegion(regionId);
      return regionId;
    }

    const assigned = await this.prisma.userRegion.findMany({
      where: { userId: actor.id },
      select: { regionId: true },
    });
    const ids = assigned.map((a) => a.regionId);

    if (regionId === undefined) {
      return ids.length === 1 ? ids[0] : undefined;
    }
    if (!ids.includes(regionId)) {
      throw new ForbiddenException('You are not assigned to that region');
    }
    return regionId;
  }

  private async ensureRegion(id: number) {
    const region = await this.prisma.region.findUnique({ where: { id } });
    if (!region) throw new BadRequestException('Region not found');
  }

  private async ensureType(id: number) {
    const type = await this.prisma.documentType.findUnique({ where: { id } });
    if (!type) throw new BadRequestException('Document type not found');
  }
}
