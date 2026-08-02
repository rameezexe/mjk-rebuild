import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { randomUUID } from 'node:crypto';
import { extname } from 'node:path';
import { LocationService, type Fix } from './location.service';
import { PrismaService } from '../prisma/prisma.service';
import { StorageService } from '../storage/storage.service';
import type { Actor } from '../documents/documents.service';
import type { Prisma } from '../../generated/prisma/client';
import type { SampleStage, SampleStatus } from '../../generated/prisma/enums';
import type {
  CreateSampleDto,
  RecordLegDto,
  SampleQueryDto,
} from './dto/sample.dto';

/** The journey is strictly ordered; each stage moves the sample to one status. */
const STAGE_ORDER: SampleStage[] = [
  'COLLECT_FROM_POINT',
  'SUBMIT_TO_LAB',
  'COLLECT_REPORT_FROM_LAB',
  'SUBMIT_REPORT_TO_POINT',
];

const STATUS_AFTER: Record<SampleStage, SampleStatus> = {
  COLLECT_FROM_POINT: 'COLLECTED',
  SUBMIT_TO_LAB: 'AT_LAB',
  COLLECT_REPORT_FROM_LAB: 'REPORT_COLLECTED',
  SUBMIT_REPORT_TO_POINT: 'COMPLETED',
};

/** How close a courier must be for the geofence to pass. */
const GEOFENCE_METRES = 300;

const SAMPLE_INCLUDE = {
  collectionPoint: { select: { hfid: true, name: true, district: true } },
  lab: { select: { hfid: true, name: true, district: true } },
  specimen: { select: { id: true, name: true } },
  testType: { select: { id: true, name: true } },
  courier: { select: { id: true, name: true } },
  legs: { orderBy: { occurredAt: 'asc' } },
} satisfies Prisma.SampleInclude;

@Injectable()
export class SamplesService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly storage: StorageService,
    private readonly location: LocationService,
  ) {}

  /**
   * Live arrival check. The device sends its current fix; the server decides.
   * Advisory by design — a courier at a site with a bad signal must still be
   * able to work — but every verdict is recorded on the leg.
   */
  async checkArrival(facilityId: number, fix: Fix, actor: Actor) {
    const facility = await this.prisma.facility.findUnique({
      where: { hfid: facilityId },
      select: { hfid: true, name: true, latitude: true, longitude: true },
    });
    if (!facility) throw new NotFoundException('Site not found');

    const result = await this.location.verify(actor.id, fix, facility);
    return {
      site: facility.name,
      siteHasLocation: facility.latitude != null,
      ...result,
      withinRange: result.check === 'VERIFIED',
    };
  }

  async list(q: SampleQueryDto, actor: Actor) {
    const where: Prisma.SampleWhereInput = {};

    // Couriers see their own runs; admins see everything.
    if (actor.role !== 'ADMIN') where.courierId = actor.id;
    if (q.status) where.status = q.status as SampleStatus;
    if (q.district) where.district = { equals: q.district, mode: 'insensitive' };
    if (q.search?.trim()) {
      const term = q.search.trim();
      where.OR = [
        { qrCode: { contains: term, mode: 'insensitive' } },
        { nikshayId: { startsWith: term } },
        { patientName: { contains: term, mode: 'insensitive' } },
      ];
    }

    const [total, items] = await this.prisma.$transaction([
      this.prisma.sample.count({ where }),
      this.prisma.sample.findMany({
        where,
        orderBy: { updatedAt: 'desc' },
        skip: (q.page - 1) * q.limit,
        take: q.limit,
        include: SAMPLE_INCLUDE,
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

  /** Counts behind the four home-screen tiles. */
  async queueCounts(actor: Actor) {
    const scope: Prisma.SampleWhereInput =
      actor.role === 'ADMIN' ? {} : { courierId: actor.id };

    const [collected, atLab, reportCollected, completed] = await Promise.all([
      this.prisma.sample.count({ where: { ...scope, status: 'COLLECTED' } }),
      this.prisma.sample.count({ where: { ...scope, status: 'AT_LAB' } }),
      this.prisma.sample.count({
        where: { ...scope, status: 'REPORT_COLLECTED' },
      }),
      this.prisma.sample.count({ where: { ...scope, status: 'COMPLETED' } }),
    ]);

    return {
      toSubmitToLab: collected,
      awaitingReport: atLab,
      reportsToDeliver: reportCollected,
      completed,
    };
  }

  async findOne(id: string, actor: Actor) {
    const sample = await this.prisma.sample.findUnique({
      where: { id },
      include: SAMPLE_INCLUDE,
    });
    if (!sample) throw new NotFoundException('Sample not found');
    this.assertOwnership(sample.courierId, actor);
    return sample;
  }

  async findByQr(qrCode: string, actor: Actor) {
    const sample = await this.prisma.sample.findUnique({
      where: { qrCode },
      include: SAMPLE_INCLUDE,
    });
    if (!sample) throw new NotFoundException('No sample with that QR code');
    this.assertOwnership(sample.courierId, actor);
    return sample;
  }

  async create(dto: CreateSampleDto, actor: Actor) {
    const existing = await this.prisma.sample.findUnique({
      where: { qrCode: dto.qrCode },
    });
    if (existing) {
      throw new ConflictException('That QR code is already in use');
    }

    const point = await this.prisma.facility.findUnique({
      where: { hfid: dto.collectionPointId },
      select: { hfid: true, district: true },
    });
    if (!point) throw new BadRequestException('Collection point not found');

    if (dto.labId) {
      const lab = await this.prisma.facility.findUnique({
        where: { hfid: dto.labId },
      });
      if (!lab) throw new BadRequestException('Lab not found');
    }

    // A courier meets patients before the Nikshay export catches up, so an
    // unknown id creates a stub rather than blocking the pickup — same rule the
    // visits feature uses.
    if (dto.nikshayId) {
      const patient = await this.prisma.patient.findUnique({
        where: { nikshayId: dto.nikshayId },
      });
      if (!patient) {
        await this.prisma.patient.create({
          data: { nikshayId: dto.nikshayId, name: dto.patientName },
        });
        await this.audit(actor.id, 'patient.autocreate', dto.nikshayId, {
          source: 'transport',
        });
      }
    }

    const sample = await this.prisma.sample.create({
      data: {
        qrCode: dto.qrCode,
        nikshayId: dto.nikshayId,
        patientName: dto.patientName,
        patientType: dto.patientType,
        testFor: dto.testFor,
        sampleCount: dto.sampleCount ?? 1,
        specimenId: dto.specimenId,
        testTypeId: dto.testTypeId,
        collectionPointId: dto.collectionPointId,
        labId: dto.labId,
        district: point.district,
        courierId: actor.id,
      },
      include: SAMPLE_INCLUDE,
    });

    await this.audit(actor.id, 'sample.create', sample.id, {
      qrCode: dto.qrCode,
    });
    return sample;
  }

  /**
   * Record one stage. Stages must happen in order — accepting them out of order
   * would corrupt both the status and the kilometre totals used for invoicing.
   */
  async recordLeg(sampleId: string, dto: RecordLegDto, actor: Actor) {
    const sample = await this.prisma.sample.findUnique({
      where: { id: sampleId },
      include: { legs: { select: { stage: true } } },
    });
    if (!sample) throw new NotFoundException('Sample not found');
    this.assertOwnership(sample.courierId, actor);

    const done = new Set(sample.legs.map((l) => l.stage));
    if (done.has(dto.stage)) {
      throw new ConflictException('That stage is already recorded');
    }

    const index = STAGE_ORDER.indexOf(dto.stage);
    const previous = STAGE_ORDER[index - 1];
    if (previous && !done.has(previous)) {
      throw new BadRequestException(
        `Record "${previous.replaceAll('_', ' ').toLowerCase()}" first`,
      );
    }

    // Verify the position against the site before trusting the arrival. The
    // odometer is typed by hand, so it is evidence of nothing on its own.
    const site = dto.facilityId
      ? await this.prisma.facility.findUnique({
          where: { hfid: dto.facilityId },
          select: { latitude: true, longitude: true },
        })
      : null;

    const fix: Fix | undefined =
      dto.latitude != null && dto.longitude != null
        ? {
            latitude: dto.latitude,
            longitude: dto.longitude,
            accuracyM: dto.accuracyM,
            capturedAt: dto.capturedAt,
            isMocked: dto.isMocked,
          }
        : undefined;

    const verdict = await this.location.verify(actor.id, fix, site);

    // A failed check is only allowed through when the courier explicitly says so.
    if (verdict.check !== 'VERIFIED' && !dto.geofenceOverridden) {
      throw new BadRequestException(
        `${verdict.message} Tap "Record anyway" if you are certain you are here.`,
      );
    }

    if (fix) {
      await this.location.recordPing(actor.id, fix, sampleId, dto.address);
    }

    const leg = await this.prisma.sampleLeg.create({
      data: {
        sampleId,
        stage: dto.stage,
        facilityId: dto.facilityId,
        courierId: actor.id,
        odometerKm: dto.odometerKm,
        temperatureC: dto.temperatureC,
        latitude: dto.latitude,
        longitude: dto.longitude,
        accuracyM: dto.accuracyM,
        locationCheck: verdict.check,
        distanceM: verdict.distanceM,
        address: dto.address,
        geofenceOverridden: dto.geofenceOverridden ?? false,
        ackName: dto.ackName,
        ackDesignation: dto.ackDesignation,
        occurredAt: dto.occurredAt ? new Date(dto.occurredAt) : undefined,
      },
    });

    await this.prisma.sample.update({
      where: { id: sampleId },
      data: { status: STATUS_AFTER[dto.stage] },
    });

    // First confirmed arrival fixes the site's coordinates — but only from a fix
    // that passed verification, or a spoofed one would poison the registry.
    if (
      dto.facilityId &&
      verdict.check === 'VERIFIED' &&
      dto.latitude != null &&
      dto.longitude != null
    ) {
      await this.prisma.facility.updateMany({
        where: { hfid: dto.facilityId, latitude: null },
        data: {
          latitude: dto.latitude,
          longitude: dto.longitude,
          locationSetAt: new Date(),
          locationSetById: actor.id,
        },
      });
    }

    const gpsDistanceM = await this.location.trackDistanceM(sampleId);
    if (gpsDistanceM != null) {
      await this.prisma.sample.update({
        where: { id: sampleId },
        data: { gpsDistanceM },
      });
    }

    await this.audit(actor.id, `sample.leg.${dto.stage.toLowerCase()}`, sampleId, {
      odometerKm: dto.odometerKm,
      temperatureC: dto.temperatureC,
      locationCheck: verdict.check,
      distanceM: verdict.distanceM,
      geofenceOverridden: dto.geofenceOverridden ?? false,
    });

    return this.findOne(sampleId, actor);
  }

  /** Photos: odometer, sample box, signature, and the referral form. */
  async attachPhoto(
    sampleId: string,
    slot: 'odometer' | 'box' | 'signature' | 'form',
    stage: SampleStage | undefined,
    file: Express.Multer.File,
    actor: Actor,
  ) {
    const sample = await this.prisma.sample.findUnique({
      where: { id: sampleId },
      select: { id: true, courierId: true },
    });
    if (!sample) throw new NotFoundException('Sample not found');
    this.assertOwnership(sample.courierId, actor);
    if (!file) throw new BadRequestException('No file uploaded');
    if (!/\.(jpe?g|png|webp|heic)$/i.test(file.originalname)) {
      throw new BadRequestException('Only image files are allowed');
    }

    const key = `samples/${sampleId}/${slot}-${randomUUID()}${extname(
      file.originalname,
    ).toLowerCase()}`;
    await this.storage.put(key, file.buffer, file.mimetype);

    if (slot === 'form') {
      await this.prisma.sample.update({
        where: { id: sampleId },
        data: { formPhotoKey: key },
      });
    } else {
      if (!stage) {
        throw new BadRequestException('stage is required for this photo');
      }
      const leg = await this.prisma.sampleLeg.findUnique({
        where: { sampleId_stage: { sampleId, stage } },
      });
      if (!leg) throw new BadRequestException('Record that stage first');

      await this.prisma.sampleLeg.update({
        where: { id: leg.id },
        data: {
          odometerPhotoKey: slot === 'odometer' ? key : undefined,
          boxPhotoKey: slot === 'box' ? key : undefined,
          ackSignatureKey: slot === 'signature' ? key : undefined,
        },
      });
    }

    return { key };
  }

  async photoUrl(key: string) {
    return { url: await this.storage.getSignedUrl(key), expiresIn: 900 };
  }

  async recordPing(
    actor: Actor,
    data: Fix & { address?: string; sampleId?: string },
  ) {
    const { address, sampleId, ...fix } = data;
    const result = await this.location.recordPing(
      actor.id,
      fix,
      sampleId,
      address,
    );

    // Keep the billed distance current as the run progresses.
    if (sampleId) {
      const gpsDistanceM = await this.location.trackDistanceM(sampleId);
      if (gpsDistanceM != null) {
        await this.prisma.sample
          .update({ where: { id: sampleId }, data: { gpsDistanceM } })
          .catch(() => undefined);
      }
    }
    return result;
  }

  private assertOwnership(courierId: string, actor: Actor) {
    if (actor.role !== 'ADMIN' && courierId !== actor.id) {
      throw new ForbiddenException('Not your sample');
    }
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
        entity: action.startsWith('patient.') ? 'patient' : 'sample',
        entityId,
        detail,
      },
    });
  }
}
