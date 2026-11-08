import {
  BadRequestException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { randomUUID } from 'node:crypto';
import { extname } from 'node:path';
import { PrismaService } from '../prisma/prisma.service';
import { StorageService } from '../storage/storage.service';
import type { SampleStage } from '../../generated/prisma/enums';
// Type-only import: erased at compile time, so there is no runtime cycle even
// though the controller imports this service back.
import type { UpdateSampleDto, UpsertLegDto } from './dev.controller';

/** The three per-leg photos, plus the two sample-level ones. */
export const DEV_PHOTO_SLOTS = [
  'box',
  'sample',
  'signature',
  'form',
  'annexure',
] as const;
export type DevPhotoSlot = (typeof DEV_PHOTO_SLOTS)[number];

/**
 * The "ground truth" console behind the DEVELOPER-only Dev Team page. Everything
 * here is a deliberate escape hatch: it writes fields the normal app flow guards,
 * so it can correct a rider's mistake or force a status after the fact. Every
 * change is written to the audit log with the actor, because this is exactly the
 * surface someone would want a paper trail for.
 */
@Injectable()
export class DevService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly storage: StorageService,
  ) {}

  private audit(
    actorId: string,
    action: string,
    entity: string,
    entityId: string,
    detail?: object,
  ) {
    return this.prisma.auditLog.create({
      data: { actorId, action, entity, entityId, detail },
    });
  }

  /* ---------------------------------------------------------------- samples */

  /** Newest samples first, with just enough relation names to identify each row. */
  async samples(q?: string) {
    return this.prisma.sample.findMany({
      where: q
        ? {
            OR: [
              { qrCode: { contains: q, mode: 'insensitive' } },
              { patientName: { contains: q, mode: 'insensitive' } },
              { nikshayId: { contains: q, mode: 'insensitive' } },
              { city: { contains: q, mode: 'insensitive' } },
              { tbDistrict: { contains: q, mode: 'insensitive' } },
            ],
          }
        : undefined,
      orderBy: { createdAt: 'desc' },
      take: 200,
      include: {
        courier: { select: { id: true, name: true, email: true } },
        irlLab: { select: { id: true, name: true } },
        collectionPoint: { select: { hfid: true, name: true } },
        _count: { select: { legs: true } },
      },
    });
  }

  async updateSample(id: string, dto: UpdateSampleDto, actorId: string) {
    const sample = await this.prisma.sample.findUnique({ where: { id } });
    if (!sample) throw new NotFoundException('Sample not found');

    // Only the fields the console is allowed to touch — never id, qrCode,
    // courierId, timestamps or invoice markers, which would corrupt history.
    const data: Record<string, unknown> = {};
    const assign = <T>(key: keyof UpdateSampleDto, value: T | undefined) => {
      if (value !== undefined) data[key as string] = value;
    };
    assign('status', dto.status);
    assign('patientName', dto.patientName);
    assign('nikshayId', dto.nikshayId);
    assign('projectId', dto.projectId);
    assign('patientType', dto.patientType);
    assign('testFor', dto.testFor);
    assign('sex', dto.sex);
    assign('ageYears', dto.ageYears);
    assign('ageMonths', dto.ageMonths);
    assign('sampleCount', dto.sampleCount);
    assign('city', dto.city);
    assign('tbDistrict', dto.tbDistrict);
    assign('district', dto.district);
    assign('treatmentUnit', dto.treatmentUnit);
    assign('specimenKinds', dto.specimenKinds);
    assign('specimenOther', dto.specimenOther);
    assign('pickupKind', dto.pickupKind);
    assign('pickupName', dto.pickupName);
    assign('fatherName', dto.fatherName);
    assign('fatherMobile', dto.fatherMobile);
    assign('motherName', dto.motherName);
    assign('motherMobile', dto.motherMobile);
    assign('guardianName', dto.guardianName);
    assign('guardianMobile', dto.guardianMobile);
    assign('irlLabId', dto.irlLabId);

    if (Object.keys(data).length === 0) {
      throw new BadRequestException('Nothing to update');
    }

    const updated = await this.prisma.sample.update({ where: { id }, data });
    await this.audit(actorId, 'dev.sample.update', 'sample', id, {
      fields: Object.keys(data),
    });
    return updated;
  }

  async deleteSample(id: string, actorId: string) {
    const sample = await this.prisma.sample.findUnique({ where: { id } });
    if (!sample) throw new NotFoundException('Sample not found');
    // Legs cascade on sample delete (schema onDelete: Cascade). Invoice items do
    // not, so refuse if this sample has already been billed — deleting it would
    // leave an invoice pointing at nothing.
    const billed = await this.prisma.transportInvoiceItem.count({
      where: { sampleId: id },
    });
    if (billed > 0) {
      throw new BadRequestException(
        'This sample is on an invoice and cannot be deleted.',
      );
    }
    await this.prisma.sample.delete({ where: { id } });
    await this.audit(actorId, 'dev.sample.delete', 'sample', id, {
      qrCode: sample.qrCode,
    });
    return { deleted: true };
  }

  /** Undo a single recorded leg — e.g. a submit logged at the wrong place. */
  async deleteLeg(id: string, actorId: string) {
    const leg = await this.prisma.sampleLeg.findUnique({ where: { id } });
    if (!leg) throw new NotFoundException('Leg not found');
    await this.prisma.sampleLeg.delete({ where: { id } });
    await this.audit(actorId, 'dev.leg.delete', 'sampleLeg', id, {
      sampleId: leg.sampleId,
      stage: leg.stage,
    });
    return { deleted: true };
  }

  /* ------------------------------------------------------- legs & photos */

  private sign(key: string | null | undefined) {
    return key ? this.storage.getSignedUrl(key) : Promise.resolve(null);
  }

  /** Every leg of a sample with signed URLs for its photos (a collect leg's
   *  annexure pages among them), plus the sample-level form pages and the
   *  legacy single annexure. This is the "second stage
   *  verification" surface: the dev console can see and replace all of it. */
  async legs(sampleId: string) {
    const sample = await this.prisma.sample.findUnique({
      where: { id: sampleId },
      select: {
        id: true,
        qrCode: true,
        courierId: true,
        formPhotoKeys: true,
        annexurePhotoKey: true,
      },
    });
    if (!sample) throw new NotFoundException('Sample not found');

    const legs = await this.prisma.sampleLeg.findMany({
      where: { sampleId },
      orderBy: { occurredAt: 'asc' },
      include: { courier: { select: { id: true, name: true } } },
    });

    const legsOut = await Promise.all(
      legs.map(async (l) => ({
        ...l,
        boxPhotoUrl: await this.sign(l.boxPhotoKey),
        samplePhotoUrl: await this.sign(l.samplePhotoKey),
        ackSignatureUrl: await this.sign(l.ackSignatureKey),
        annexurePhotos: await Promise.all(
          l.annexurePhotoKeys.map(async (key) => ({
            key,
            url: await this.sign(key),
          })),
        ),
      })),
    );

    const formPhotos = await Promise.all(
      sample.formPhotoKeys.map(async (key) => ({
        key,
        url: await this.sign(key),
      })),
    );

    return {
      sampleId: sample.id,
      qrCode: sample.qrCode,
      legs: legsOut,
      formPhotos,
      // LEGACY — the one annexure a sample carried before Nov 2026.
      annexure: sample.annexurePhotoKey
        ? { key: sample.annexurePhotoKey, url: await this.sign(sample.annexurePhotoKey) }
        : null,
    };
  }

  /** Create the leg for a stage if it does not exist, or edit it in place.
   *  This is how a missing stage (e.g. SUBMIT_TO_LAB) gets added after the fact. */
  async upsertLeg(
    sampleId: string,
    stage: SampleStage,
    dto: UpsertLegDto,
    actorId: string,
  ) {
    const sample = await this.prisma.sample.findUnique({
      where: { id: sampleId },
      select: { id: true, courierId: true, currentRound: true },
    });
    if (!sample) throw new NotFoundException('Sample not found');

    const data: Record<string, unknown> = {};
    const assign = (key: keyof UpsertLegDto) => {
      if (dto[key] !== undefined) data[key] = dto[key];
    };
    assign('occurredAt');
    assign('temperatureC');
    assign('latitude');
    assign('longitude');
    assign('accuracyM');
    assign('address');
    assign('locationCheck');
    assign('distanceM');
    assign('geofenceOverridden');
    assign('ackName');
    assign('ackDesignation');
    assign('ackMobile');

    const leg = await this.prisma.sampleLeg.upsert({
      // Legs are per round now. The console acts on the trip the sample is
      // currently on; a finished earlier round is history and is left alone.
      where: {
        sampleId_stage_round: { sampleId, stage, round: sample.currentRound },
      },
      update: data,
      // A new leg needs a courier; inherit the sample's unless one was given.
      create: {
        sampleId,
        stage,
        round: sample.currentRound,
        courierId: sample.courierId,
        ...data,
      },
    });
    await this.audit(actorId, 'dev.leg.upsert', 'sampleLeg', leg.id, {
      sampleId,
      stage,
      fields: Object.keys(data),
    });
    return leg;
  }

  /** Upload (or replace) a verification photo. box/sample/signature belong to a
   *  stage's leg — that leg is created if missing. form pages accumulate, and
   *  so do annexure pages, on the current trip's collect leg. The old object
   *  is deleted from storage on replace. */
  async attachPhoto(
    sampleId: string,
    slot: DevPhotoSlot,
    stage: SampleStage | undefined,
    file: Express.Multer.File,
    actorId: string,
  ) {
    const sample = await this.prisma.sample.findUnique({
      where: { id: sampleId },
      select: {
        id: true,
        courierId: true,
        currentRound: true,
        formPhotoKeys: true,
      },
    });
    if (!sample) throw new NotFoundException('Sample not found');
    if (!file) throw new BadRequestException('No file uploaded');
    if (!/\.(jpe?g|png|webp|heic)$/i.test(file.originalname)) {
      throw new BadRequestException('Only image files are allowed');
    }

    const key = `samples/${sampleId}/${slot}-${randomUUID()}${extname(
      file.originalname,
    ).toLowerCase()}`;
    await this.storage.put(key, file.buffer, file.mimetype);
    let replaced: string | null = null;

    if (slot === 'form') {
      await this.prisma.sample.update({
        where: { id: sampleId },
        data: { formPhotoKeys: { push: key } },
      });
    } else {
      // An annexure only ever belongs to a collection, whatever stage was sent.
      const legStage: SampleStage | undefined =
        slot === 'annexure' ? 'COLLECT_FROM_POINT' : stage;
      if (!legStage)
        throw new BadRequestException('stage is required for this photo');
      // Create the leg on the fly so a photo can be added even before the stage
      // was ever recorded — the whole point of the dev override.
      const leg = await this.prisma.sampleLeg.upsert({
        where: {
          sampleId_stage_round: {
            sampleId,
            stage: legStage,
            round: sample.currentRound,
          },
        },
        update: {},
        create: {
          sampleId,
          stage: legStage,
          round: sample.currentRound,
          courierId: sample.courierId,
        },
      });
      if (slot === 'annexure') {
        await this.prisma.sampleLeg.update({
          where: { id: leg.id },
          data: { annexurePhotoKeys: { push: key } },
        });
        await this.audit(actorId, 'dev.photo.attach', 'sample', sampleId, {
          slot,
          stage: legStage,
          key,
        });
        return { key, url: await this.sign(key) };
      }
      replaced =
        slot === 'box'
          ? leg.boxPhotoKey
          : slot === 'sample'
            ? leg.samplePhotoKey
            : leg.ackSignatureKey;
      await this.prisma.sampleLeg.update({
        where: { id: leg.id },
        data: {
          boxPhotoKey: slot === 'box' ? key : undefined,
          samplePhotoKey: slot === 'sample' ? key : undefined,
          ackSignatureKey: slot === 'signature' ? key : undefined,
        },
      });
    }

    if (replaced) {
      // Best-effort: a dangling object is harmless, a failed request is not.
      await this.storage.delete(replaced).catch(() => undefined);
    }
    await this.audit(actorId, 'dev.photo.attach', 'sample', sampleId, {
      slot,
      stage,
      key,
    });
    return { key, url: await this.sign(key) };
  }

  /* ------------------------------------------------------------------ users */

  /** Everyone, including unverified signups the Users page hides. */
  users() {
    return this.prisma.user.findMany({
      orderBy: { createdAt: 'desc' },
      select: {
        id: true,
        name: true,
        email: true,
        role: true,
        emailVerified: true,
        isVerified: true,
        createdAt: true,
        _count: { select: { samples: true } },
      },
    });
  }

  async updateUser(
    id: string,
    dto: { role?: string; isVerified?: boolean; emailVerified?: boolean },
    actorId: string,
  ) {
    const user = await this.prisma.user.findUnique({ where: { id } });
    if (!user) throw new NotFoundException('User not found');
    if (id === actorId && dto.role && dto.role !== 'DEVELOPER') {
      throw new BadRequestException(
        'You cannot change your own developer account out of the DEVELOPER role.',
      );
    }
    const data: Record<string, unknown> = {};
    if (dto.role !== undefined) data.role = dto.role;
    if (dto.isVerified !== undefined) data.isVerified = dto.isVerified;
    if (dto.emailVerified !== undefined) data.emailVerified = dto.emailVerified;
    if (Object.keys(data).length === 0) {
      throw new BadRequestException('Nothing to update');
    }
    const updated = await this.prisma.user.update({
      where: { id },
      data,
      select: {
        id: true,
        name: true,
        email: true,
        role: true,
        emailVerified: true,
        isVerified: true,
        createdAt: true,
        _count: { select: { samples: true } },
      },
    });
    await this.audit(actorId, 'dev.user.update', 'user', id, data);
    return updated;
  }

  async deleteUser(id: string, actorId: string) {
    if (id === actorId) {
      throw new BadRequestException('You cannot delete your own account.');
    }
    const user = await this.prisma.user.findUnique({
      where: { id },
      include: { _count: { select: { samples: true } } },
    });
    if (!user) throw new NotFoundException('User not found');
    if (user._count.samples > 0) {
      throw new BadRequestException(
        `${user.name} is the courier on ${user._count.samples} sample(s) and cannot be deleted — reassign or delete those first.`,
      );
    }
    await this.prisma.user.delete({ where: { id } });
    await this.audit(actorId, 'dev.user.delete', 'user', id, {
      email: user.email,
    });
    return { deleted: true };
  }

  /* ------------------------------------------------------------------- labs */

  /** Cities with their labs, so coordinates can be fixed inline. */
  labs() {
    return this.prisma.programmeCity.findMany({
      orderBy: { name: 'asc' },
      select: {
        id: true,
        name: true,
        labs: {
          orderBy: { name: 'asc' },
          select: {
            id: true,
            name: true,
            address: true,
            latitude: true,
            longitude: true,
          },
        },
      },
    });
  }

  async updateLab(
    id: number,
    dto: { latitude?: number; longitude?: number; address?: string },
    actorId: string,
  ) {
    const lab = await this.prisma.irlLab.findUnique({ where: { id } });
    if (!lab) throw new NotFoundException('Lab not found');
    const data: Record<string, unknown> = {};
    if (dto.latitude !== undefined) data.latitude = dto.latitude;
    if (dto.longitude !== undefined) data.longitude = dto.longitude;
    if (dto.address !== undefined) data.address = dto.address.trim() || null;
    if (Object.keys(data).length === 0) {
      throw new BadRequestException('Nothing to update');
    }
    const updated = await this.prisma.irlLab.update({ where: { id }, data });
    await this.audit(actorId, 'dev.lab.update', 'irlLab', String(id), data);
    return updated;
  }
}
