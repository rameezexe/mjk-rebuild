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
import type { Actor } from '../common/actor';
import { isMjkLabel, normaliseLabel } from './qr-label';
import {
  cityNameFor,
  isEtbicSerial,
  normaliseSpecimenKind,
  parseEtbic,
  sameSerial,
} from './etbic-label';
import type { Prisma } from '../../generated/prisma/client';
import type { SampleStage, SampleStatus } from '../../generated/prisma/enums';
import type {
  CreateSampleDto,
  OpenRoundDto,
  RequestRepeatDto,
  RecordLegDto,
  SampleQueryDto,
} from './dto/sample.dto';

/** The journey is strictly ordered; each stage moves the sample to one status. */
const STAGE_ORDER: SampleStage[] = ['COLLECT_FROM_POINT', 'SUBMIT_TO_LAB'];

// The rider's job is a two-stage round: collect, then hand over at the lab.
// Handing it over is the end of their work, so the sample is COMPLETED — there
// is no report round-trip in this programme.
const STATUS_AFTER: Partial<Record<SampleStage, SampleStatus>> = {
  COLLECT_FROM_POINT: 'COLLECTED',
  SUBMIT_TO_LAB: 'COMPLETED',
};

/**
 * Where each photo is filed. 'form' hangs off the sample; 'annexure' goes to
 * the latest trip's collect leg; the others belong to a single stage and need a
 * `stage` alongside them.
 */
export const PHOTO_SLOTS = [
  'box',
  'sample',
  'signature',
  'form',
  'annexure',
] as const;
export type PhotoSlot = (typeof PHOTO_SLOTS)[number];

/** How close a courier must be for the geofence to pass. */
const GEOFENCE_METRES = 300;

/** Pages the paper referral form runs to. */
export const FORM_PAGES_MIN = 4;
export const FORM_PAGES_MAX = 5;

/** Pages of the annexure kept per trip. The app asks for at least one. */
export const ANNEXURE_PAGES_MAX = 9;

/**
 * How close a rider must be to a remembered place for it to fill itself in.
 *
 * Wide enough to cover a hospital's whole compound and a GPS fix taken inside a
 * building; tight enough that two clinics on the same street do not swap
 * identities. A wrong auto-fill is worse than none — the rider would have to
 * notice and correct it — so this stays conservative.
 */
const PICKUP_MATCH_METRES = 120;

/**
 * How far out to offer facilities as suggestions. Deliberately much wider than
 * the auto-match: suggesting a hospital a kilometre away costs a rider one
 * glance, whereas auto-filling one would put the wrong name on a sample.
 */
const FACILITY_SUGGEST_METRES = 2000;

const SAMPLE_INCLUDE = {
  collectionPoint: {
    select: {
      hfid: true,
      name: true,
      state: true,
      district: true,
      tbUnitName: true,
      hub: true,
    },
  },
  lab: {
    select: {
      hfid: true,
      name: true,
      state: true,
      district: true,
      tbUnitName: true,
      hub: true,
    },
  },
  pickupLocation: { select: { id: true, name: true, kind: true } },
  irlLab: { select: { id: true, name: true } },
  specimen: { select: { id: true, name: true } },
  testType: { select: { id: true, name: true } },
  courier: { select: { id: true, name: true } },
  legs: { orderBy: { occurredAt: 'asc' } },
  // Which tubes of the sheet this patient has given, and on which trip. The
  // sample's flat `specimenKinds` says *what* was collected but not *when*, and
  // the app needs the difference to offer the tubes that are still unused.
  labels: {
    select: {
      code: true,
      specimenKind: true,
      round: true,
      claimedAt: true,
      claimedById: true,
      claimedBy: { select: { id: true, name: true } },
    },
    orderBy: { code: 'asc' },
  },
  // Tubes an admin asked to be collected again. `round` null = still to
  // collect; otherwise the trip that collected it.
  repeats: {
    select: {
      id: true,
      labelCode: true,
      label: { select: { specimenKind: true } },
      note: true,
      requestedAt: true,
      requestedBy: { select: { id: true, name: true } },
      round: true,
      collectedAt: true,
      collectedById: true,
      collectedBy: { select: { id: true, name: true } },
    },
    orderBy: { requestedAt: 'asc' },
  },
} satisfies Prisma.SampleInclude;

/** What the viewer's next-day buffer needs to trim a sample's trips. */
type ViewerTrimmable = {
  createdAt: Date;
  currentRound: number;
  status: SampleStatus;
  legs: { round: number; stage: SampleStage; occurredAt: Date }[];
  labels: { round: number | null; claimedAt: Date | null }[];
  repeats: { round: number | null; collectedAt: Date | null }[];
};

/** Enough of a sample's repeats for the access check. */
const REPEAT_ACCESS = {
  select: { round: true, collectedById: true },
} as const;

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

    // Couriers see their own runs -- including patients whose later rounds they
    // ran but whose first collection was someone else's. Kept in AND because
    // `where.OR` below belongs to the search box; one OR would swallow the other.
    const scope = this.courierScope(actor);
    if (scope.length) where.AND = scope;
    if (q.status) where.status = q.status as SampleStatus;
    if (q.district)
      where.district = { equals: q.district, mode: 'insensitive' };
    // Share India's next-day buffer: a patient first collected today is not
    // listed until tomorrow. Later trips made today are trimmed per sample
    // below, since the patient themselves is not new.
    if (actor.role === 'VIEWER') {
      where.createdAt = { lt: this.istMidnight() };
    }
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
      items:
        actor.role === 'VIEWER'
          ? items.map((s) => this.withoutToday(s, this.istMidnight()))
          : items,
      total,
      page: q.page,
      limit: q.limit,
      pages: Math.ceil(total / q.limit),
    };
  }

  /**
   * The city → TB district → treatment unit tree, plus each city's IRL labs.
   *
   * Sent whole rather than a request per level: it is a few dozen rows, the
   * rider needs it while standing in a house with one bar of signal, and three
   * chained round trips there is three chances to fail.
   */
  async irlLabs(lat: number, lng: number) {
    const labs = await this.prisma.irlLab.findMany({
      include: { city: { select: { name: true } } },
      orderBy: { name: 'asc' },
    });
    return labs.map((l) => ({
      id: l.id,
      name: l.name,
      city: l.city.name,
      latitude: l.latitude,
      longitude: l.longitude,
      distanceM:
        l.latitude != null && l.longitude != null
          ? this.haversineM(lat, lng, l.latitude, l.longitude)
          : null,
    }));
  }

  private haversineM(lat1: number, lon1: number, lat2: number, lon2: number) {
    const R = 6_371_000;
    const φ1 = (lat1 * Math.PI) / 180;
    const φ2 = (lat2 * Math.PI) / 180;
    const Δφ = ((lat2 - lat1) * Math.PI) / 180;
    const Δλ = ((lon2 - lon1) * Math.PI) / 180;
    const a =
      Math.sin(Δφ / 2) ** 2 +
      Math.cos(φ1) * Math.cos(φ2) * Math.sin(Δλ / 2) ** 2;
    return R * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
  }

  async programmeGeography() {
    const cities = await this.prisma.programmeCity.findMany({
      orderBy: { name: 'asc' },
      include: {
        districts: {
          orderBy: { name: 'asc' },
          include: { units: { orderBy: { name: 'asc' } } },
        },
        labs: { orderBy: { name: 'asc' } },
      },
    });

    return cities.map((c) => ({
      id: c.id,
      name: c.name,
      districts: c.districts.map((d) => ({
        id: d.id,
        name: d.name,
        units: d.units.map((u) => ({ id: u.id, name: u.name })),
      })),
      labs: c.labs.map((l) => ({ id: l.id, name: l.name })),
    }));
  }

  /** Counts behind the four home-screen tiles. */
  async queueCounts(actor: Actor) {
    const scope: Prisma.SampleWhereInput =
      actor.role === 'ADMIN' ? {} : { AND: this.courierScope(actor) };

    const [collected, atLab, completed] = await Promise.all([
      this.prisma.sample.count({ where: { ...scope, status: 'COLLECTED' } }),
      this.prisma.sample.count({ where: { ...scope, status: 'AT_LAB' } }),
      this.prisma.sample.count({ where: { ...scope, status: 'COMPLETED' } }),
    ]);

    const [pending, today, samples] = await Promise.all([
      this.pendingPile(actor),
      this.todaysRun(actor),
      this.sampleCounts(actor, scope),
    ]);

    return {
      toSubmitToLab: collected,
      awaitingReport: atLab,
      reportsToDeliver: 0,
      completed,
      pending,
      today,
      samples,
    };
  }

  /**
   * The home tile "Collected, not at lab" in the NGO's sense of a sample: a
   * tube, not a patient (A5, Dec 2026). `inBag` is the tubes on the trip in
   * progress of every sample still COLLECTED; `collectedToday` is tubes
   * claimed since midnight in India by this rider (every rider, for an admin).
   *
   * A sample with no tube rows (legacy MJK sticker, or before rounds) counts
   * its specimens, or one -- the same fallback the app uses.
   */
  private async sampleCounts(actor: Actor, scope: Prisma.SampleWhereInput) {
    const [inBagRows, labelsToday, repeatsToday] = await Promise.all([
      this.prisma.sample.findMany({
        where: { ...scope, status: 'COLLECTED' },
        select: {
          currentRound: true,
          specimenKinds: true,
          labels: { select: { round: true } },
          repeats: { select: { round: true } },
        },
      }),
      this.prisma.sampleLabel.count({
        where: {
          claimedAt: { gte: this.istMidnight() },
          ...(actor.role === 'ADMIN' ? {} : { claimedById: actor.id }),
        },
      }),
      // A repeat is a tube collected too, though no label was claimed for it.
      this.prisma.tubeRepeat.count({
        where: {
          collectedAt: { gte: this.istMidnight() },
          ...(actor.role === 'ADMIN' ? {} : { collectedById: actor.id }),
        },
      }),
    ]);
    const inBag = inBagRows.reduce((n, s) => {
      if (s.labels.length === 0) return n + Math.max(1, s.specimenKinds.length);
      const thisTrip =
        s.labels.filter((l) => (l.round ?? 1) === s.currentRound).length +
        s.repeats.filter((r) => r.round === s.currentRound).length;
      return n + (thisTrip || Math.max(1, s.specimenKinds.length));
    }, 0);
    return { inBag, collectedToday: labelsToday + repeatsToday };
  }

  /** Midnight today in India. The box runs on UTC, so `setHours(0)` there is
   *  5:30 am IST and put anything before it on the previous day. */
  private istMidnight(): Date {
    const day = new Date(Date.now() + 330 * 60_000).toISOString().slice(0, 10);
    return new Date(`${day}T00:00:00.000+05:30`);
  }

  /**
   * The samples still in the courier's bag, oldest first.
   *
   * Held time is measured from the collection leg rather than the row's
   * createdAt: a sample entered in the morning and actually picked up at noon
   * has been in the bag for however long since noon, and that is the number the
   * courier is being asked about.
   */
  private async pendingPile(actor: Actor) {
    const rows = await this.prisma.sample.findMany({
      where: {
        status: 'COLLECTED',
        ...(actor.role === 'ADMIN' ? {} : { AND: this.courierScope(actor) }),
      },
      select: {
        id: true,
        qrCode: true,
        collectionPoint: { select: { name: true } },
        // Newest first: a patient on their second round was picked up again
        // today, and "how long in the bag" is about that trip, not the one
        // finished a fortnight ago.
        legs: {
          where: { stage: 'COLLECT_FROM_POINT' },
          select: { occurredAt: true },
          orderBy: { occurredAt: 'desc' },
          take: 1,
        },
      },
    });

    return (
      rows
        .map((s) => ({
          id: s.id,
          qrCode: s.qrCode,
          site: s.collectionPoint?.name ?? null,
          collectedAt: s.legs[0]?.occurredAt ?? null,
        }))
        // Nulls last: a sample with no collection leg is a data oddity, not the
        // most urgent thing in the bag.
        .sort(
          (a, b) =>
            (a.collectedAt?.getTime() ?? Infinity) -
            (b.collectedAt?.getTime() ?? Infinity),
        )
        .slice(0, 3)
    );
  }

  /**
   * What the courier has done since midnight — the figures they are asked for
   * at the end of a shift.
   *
   * Distance comes from the recorded GPS track. Riders are salaried, so this is
   * shown for their own information and is not billed against anything.
   */
  private async todaysRun(actor: Actor) {
    const since = this.istMidnight();

    const legs = await this.prisma.sampleLeg.findMany({
      where: {
        occurredAt: { gte: since },
        ...(actor.role === 'ADMIN' ? {} : { courierId: actor.id }),
      },
      select: { stage: true, occurredAt: true },
      orderBy: { occurredAt: 'asc' },
    });

    // An admin's "today" spans every courier, and summing their separate routes
    // into one distance would be meaningless, so it is left off.
    const metres =
      actor.role === 'ADMIN'
        ? null
        : await this.location.courierDistanceM(actor.id, since);

    return {
      collected: legs.filter((l) => l.stage === 'COLLECT_FROM_POINT').length,
      submitted: legs.filter((l) => l.stage === 'SUBMIT_TO_LAB').length,
      kilometers: metres == null ? 0 : Math.round(metres / 1000),
      firstAt: legs.at(0)?.occurredAt ?? null,
      lastAt: legs.at(-1)?.occurredAt ?? null,
    };
  }

  async findOne(id: string, actor: Actor) {
    const sample = await this.prisma.sample.findUnique({
      where: { id },
      include: SAMPLE_INCLUDE,
    });
    if (!sample) throw new NotFoundException('Sample not found');
    this.assertAccess(sample, actor);
    return this.forViewer(sample, actor);
  }

  /**
   * Share India's next-day buffer (owner, 2026-12-09). The VIEWER account
   * sees a collection only from the next Indian calendar day, which gives MJK
   * the rest of the day to correct it. Applies to the transport pages only:
   * the dashboard and its CSV are deliberately not delayed.
   *
   * A patient first collected today does not exist for the viewer yet (404,
   * the same as a code never issued). An older patient with a trip today is
   * shown without that trip.
   */
  private forViewer<T extends ViewerTrimmable>(sample: T, actor: Actor): T {
    if (actor.role !== 'VIEWER') return sample;
    const midnight = this.istMidnight();
    if (sample.createdAt >= midnight) {
      throw new NotFoundException('Sample not found');
    }
    return this.withoutToday(sample, midnight);
  }

  /**
   * The sample as it stood before today's trips. A trip is "today's" when
   * its collection was recorded today -- or, with no collect leg yet, when
   * its tubes were claimed today. Trip 1 is never trimmed here: a patient
   * created before today had their first trip before today.
   */
  private withoutToday<T extends ViewerTrimmable>(
    sample: T,
    midnight: Date,
  ): T {
    const today = new Set<number>();
    const rounds = new Set<number>([
      ...sample.legs.map((l) => l.round),
      ...sample.labels.map((l) => l.round ?? 1),
    ]);
    for (const round of rounds) {
      if (round === 1) continue;
      const collect = sample.legs.find(
        (l) => l.round === round && l.stage === 'COLLECT_FROM_POINT',
      );
      const claimed = sample.labels
        .filter((l) => (l.round ?? 1) === round)
        .map((l) => l.claimedAt)
        .filter((d): d is Date => d != null);
      const startedAt =
        collect?.occurredAt ??
        (claimed.length
          ? new Date(Math.min(...claimed.map((d) => d.getTime())))
          : null);
      if (startedAt && startedAt >= midnight) today.add(round);
    }
    for (const r of sample.repeats) {
      if (r.round != null && r.collectedAt && r.collectedAt >= midnight) {
        today.add(r.round);
      }
    }
    if (today.size === 0) return sample;

    const legs = sample.legs.filter((l) => !today.has(l.round));
    const currentRound = Math.max(
      1,
      ...[...rounds].filter((r) => !today.has(r)),
    );
    const done = legs.some(
      (l) => l.round === currentRound && l.stage === 'SUBMIT_TO_LAB',
    );
    return {
      ...sample,
      legs,
      labels: sample.labels.filter((l) => !today.has(l.round ?? 1)),
      // A request still waiting is shown; one collected today is not yet.
      repeats: sample.repeats.filter(
        (r) => r.round == null || !today.has(r.round),
      ),
      currentRound,
      status: done ? 'COMPLETED' : 'COLLECTED',
    };
  }

  async findByQr(qrCode: string, actor: Actor) {
    // Scanners differ on case and some append whitespace; the stored form is
    // upper case, so normalise before looking anything up.
    const code = normaliseLabel(qrCode);

    // A sample is stored under its serial, but at the lab the rider scans
    // whichever tube is on top of the box -- so a tube code has to resolve to
    // the patient it belongs to. Accepts a tube label, a bare serial, or a
    // legacy MJK code.
    const tube = parseEtbic(code);
    const lookup = tube ? tube.serial : code;
    if (!tube && !isEtbicSerial(code) && !isMjkLabel(code)) {
      throw new BadRequestException('Not a sample label');
    }

    const sample = await this.prisma.sample.findUnique({
      where: { qrCode: lookup },
      include: SAMPLE_INCLUDE,
    });
    if (!sample) throw new NotFoundException('No sample with that QR code');

    // A rider holding an uncollected tube of this patient's sheet is the rider
    // sent to collect it, even if someone else ran every previous trip. Without
    // this they cannot reach the patient at all and the second collection is
    // impossible. An already-claimed tube proves nothing -- the label has been
    // on a box through a lab -- so that still falls through to the normal check.
    const holdsFreshTube =
      tube != null &&
      (await this.prisma.sampleLabel.count({
        where: { code: tube.code, serial: sample.qrCode, sampleId: null },
      })) > 0;
    if (!holdsFreshTube) this.assertAccess(sample, actor);
    return this.forViewer(sample, actor);
  }

  /**
   * What is at this spot: the place we already know, plus nearby facilities.
   *
   * Called the moment a rider's position is fixed, before they choose anything.
   * A remembered match means they tap once instead of typing "Hinduja" again;
   * no match means they name it, and that name is what teaches the next rider.
   */
  async nearbyPickup(lat: number, lng: number) {
    // A degree of latitude is ~111 km everywhere; longitude shrinks with the
    // cosine of latitude. Boxing the query this way lets Postgres use the index
    // instead of computing a distance for every row we have ever seen.
    const dLat = PICKUP_MATCH_METRES / 111_000;
    const dLng = dLat / Math.max(Math.cos((lat * Math.PI) / 180), 0.01);

    const candidates = await this.prisma.pickupLocation.findMany({
      where: {
        latitude: { gte: lat - dLat, lte: lat + dLat },
        longitude: { gte: lng - dLng, lte: lng + dLng },
      },
      select: {
        id: true,
        name: true,
        kind: true,
        latitude: true,
        longitude: true,
        useCount: true,
      },
    });

    const withDistance = candidates
      .map((c) => ({
        ...c,
        distanceM: this.location.distanceM(lat, lng, c.latitude, c.longitude),
      }))
      .filter((c) => c.distanceM <= PICKUP_MATCH_METRES)
      // Closest first, and on a tie the better-known name — two entries for the
      // same building should settle on the one everyone else has been using.
      .sort((a, b) => a.distanceM - b.distanceM || b.useCount - a.useCount);

    // Facilities are the programme's own list, so they are worth offering as
    // suggestions even where nobody has collected before.
    const fLat = FACILITY_SUGGEST_METRES / 111_000;
    const fLng = fLat / Math.max(Math.cos((lat * Math.PI) / 180), 0.01);
    const facilities = await this.prisma.facility.findMany({
      where: {
        latitude: { gte: lat - fLat, lte: lat + fLat },
        longitude: { gte: lng - fLng, lte: lng + fLng },
      },
      select: { hfid: true, name: true, latitude: true, longitude: true },
      take: 25,
    });

    return {
      match: withDistance[0] ?? null,
      nearby: withDistance.slice(1, 5),
      facilities: facilities
        .map((f) => ({
          hfid: f.hfid,
          name: f.name,
          distanceM: this.location.distanceM(
            lat,
            lng,
            f.latitude!,
            f.longitude!,
          ),
        }))
        .filter((f) => f.distanceM <= FACILITY_SUGGEST_METRES)
        .sort((a, b) => a.distanceM - b.distanceM)
        .slice(0, 5),
    };
  }

  /**
   * Specimen columns for the dashboard, in the order the app lists them. Keep
   * this in step with `_specimenOptions` in the app's sample_form_screen.dart —
   * it is the full set of specimens a rider can record.
   *
   * No column for the legacy single `STOOL`: it counts as Stool 1, see
   * `normaliseSpecimenKind`.
   */
  private static readonly SPECIMEN_COLUMNS = [
    { key: 'STOOL_1', label: 'Stool 1' },
    { key: 'STOOL_2', label: 'Stool 2' },
    { key: 'STOOL_3', label: 'Stool 3' },
    { key: 'STOOL_4', label: 'Stool 4' },
    { key: 'SWAB_1', label: 'Swab 1' },
    { key: 'SWAB_2', label: 'Swab 2' },
    { key: 'SWAB_3', label: 'Swab 3' },
    { key: 'SWAB_4', label: 'Swab 4' },
    { key: 'SPUTUM', label: 'Sputum' },
    { key: 'OTHER', label: 'Other' },
  ];

  /** Age bands for the demographics sheet, in display order. */
  private static readonly AGE_BANDS = [
    '0–2',
    '3–5',
    '6–10',
    '11–14',
    '15+',
    'Unknown',
  ];

  private static ageBand(years: number | null): string {
    if (years == null) return 'Unknown';
    if (years <= 2) return '0–2';
    if (years <= 5) return '3–5';
    if (years <= 10) return '6–10';
    if (years <= 14) return '11–14';
    return '15+';
  }

  /**
   * The full admin dashboard report, all scoped to the same collection-date
   * range: per-city and per-district breakdowns, an IRL-lab breakdown, a
   * demographics summary, a trip-level list, and a per-day trend.
   *
   * Every sheet counts collection trips, each kept or dropped by its own
   * collect date: a patient whose stool was collected on the 1st and swab on
   * the 5th is two trips -- a new participant and a follow-up -- and a
   * follow-up inside the range counts even when the first visit was before
   * it. Submitted means that trip reached the lab. Specimen columns count
   * tubes. Demographics count each patient with a trip in range once.
   *
   * `from`/`to` are plain `YYYY-MM-DD` days in Indian time (the programme's
   * day, whatever zone the server runs in); the whole of the `to` day counts.
   * A trip can carry more than one tube, so specimen counts do not sum to
   * the collected total.
   */
  async dashboardReport(from?: string, to?: string) {
    const range: { gte?: Date; lte?: Date } = {};
    if (from) range.gte = new Date(`${from}T00:00:00.000+05:30`);
    if (to) range.lte = new Date(`${to}T23:59:59.999+05:30`);
    const filtered = Boolean(range.gte || range.lte);
    const inRange = (d: Date) =>
      (!range.gte || d >= range.gte) && (!range.lte || d <= range.lte);
    // Any patient with *some* activity in a range: first visit, a later trip's
    // collect leg or tube claim (a trip whose leg never landed), or a lab
    // handover (the trend's Submitted line, and today's submitted tiles).
    const touching = (r: { gte?: Date; lte?: Date }) => ({
      OR: [
        { createdAt: r },
        {
          legs: {
            some: { stage: 'COLLECT_FROM_POINT' as const, occurredAt: r },
          },
        },
        { labels: { some: { claimedAt: r } } },
        { repeats: { some: { collectedAt: r } } },
        { legs: { some: { stage: 'SUBMIT_TO_LAB' as const, occurredAt: r } } },
      ],
    });
    const where = filtered ? touching(range) : {};
    // Today in Indian time, for the Today's status tiles -- whatever the filter.
    const todayIst = new Date(Date.now() + 330 * 60_000)
      .toISOString()
      .slice(0, 10);
    const today = {
      gte: new Date(`${todayIst}T00:00:00.000+05:30`),
      lte: new Date(`${todayIst}T23:59:59.999+05:30`),
    };

    const select = {
      qrCode: true,
      patientName: true,
      nikshayId: true,
      projectId: true,
      city: true,
      district: true,
      tbDistrict: true,
      status: true,
      specimenKinds: true,
      specimenOther: true,
      sex: true,
      ageYears: true,
      ageMonths: true,
      patientType: true,
      testFor: true,
      pickupKind: true,
      pickupName: true,
      createdAt: true,
      courier: { select: { name: true } },
      irlLab: { select: { name: true } },
      collectionPoint: { select: { name: true } },
      // The patient sheet reports when the sample reached the lab, and
      // where a house pickup happened. Both live on the legs: there is no
      // submitted-at column on the sample, and a patient's house has no
      // address anywhere — only the coordinates the rider collected at.
      currentRound: true,
      legs: {
        select: {
          stage: true,
          round: true,
          occurredAt: true,
          temperatureC: true,
          latitude: true,
          longitude: true,
          courier: { select: { name: true } },
        },
        orderBy: { occurredAt: 'asc' },
      },
      // Which tubes each trip claimed; the sample's flat specimenKinds is
      // the union across every trip and cannot tell them apart.
      labels: {
        select: {
          code: true,
          specimenKind: true,
          round: true,
          claimedAt: true,
          claimedBy: { select: { name: true } },
        },
      },
      // Tubes collected again on a later trip. Only collected ones matter to
      // a report; a pending request is not a collection.
      repeats: {
        where: { round: { not: null } },
        select: {
          labelCode: true,
          round: true,
          collectedAt: true,
          collectedBy: { select: { name: true } },
          label: { select: { specimenKind: true } },
        },
      },
    } satisfies Prisma.SampleSelect;

    const [cities, allSamples, todaySamples] = await Promise.all([
      this.prisma.programmeCity.findMany({
        orderBy: { name: 'asc' },
        select: { name: true },
      }),
      this.prisma.sample.findMany({
        where,
        orderBy: { createdAt: 'desc' },
        select,
      }),
      this.prisma.sample.findMany({ where: touching(today), select }),
    ]);

    // Every sheet counts collection *trips*, each kept or dropped by its own
    // collect date, so a patient's follow-up visit inside the range counts
    // even when the first visit was before it. Trip 1 is the patient's first
    // visit; trips 2+ are follow-ups.
    const specimens = SamplesService.SPECIMEN_COLUMNS;
    const specimenOrder = (k: string) => {
      const i = specimens.findIndex((c) => c.key === k);
      return i < 0 ? specimens.length : i;
    };
    const buildTrips = (list: typeof allSamples) =>
      list.flatMap((s) => {
        const count = Math.max(
          s.currentRound,
          ...s.legs.map((l) => l.round),
          ...s.labels.map((l) => l.round ?? 1),
          ...s.repeats.map((r) => r.round ?? 1),
        );
        return Array.from({ length: count }, (_, i) => i + 1).map((round) => {
          const legs = s.legs.filter((l) => l.round === round);
          const collectLeg = legs.find((l) => l.stage === 'COLLECT_FROM_POINT');
          const submitLeg = legs.find((l) => l.stage === 'SUBMIT_TO_LAB');
          const tubes = s.labels.filter((l) => (l.round ?? 1) === round);
          const repeats = s.repeats.filter((r) => r.round === round);
          const claimed = [
            ...tubes.map((l) => l.claimedAt),
            ...repeats.map((r) => r.collectedAt),
          ]
            .filter((d): d is Date => d != null)
            .sort((a, b) => a.getTime() - b.getTime())[0];
          // Trip 1 is the first visit, so the sample's own record stands in
          // where a leg is missing. A later trip with no collect leg yet (the
          // rider claimed tubes, then lost the app) is dated by its tube claim.
          const collectedOn =
            collectLeg?.occurredAt ??
            (round === 1 ? s.createdAt : (claimed ?? s.createdAt));
          // One entry per tube this trip collected. MJK-minted codes carry no
          // tube labels; their single trip has one entry per specimen the
          // sample recorded, with no tube code.
          // A repeat is its own row, marked, so the sheet shows the tube was
          // collected twice without the specimen tally counting it twice.
          const rows: {
            tube: string | null;
            specimen: string;
            repeat: boolean;
          }[] =
            tubes.length || repeats.length
              ? [
                  ...tubes.map((l) => ({
                    tube: l.code,
                    specimen: normaliseSpecimenKind(l.specimenKind),
                    repeat: false,
                  })),
                  ...repeats.map((r) => ({
                    tube: r.labelCode,
                    specimen: normaliseSpecimenKind(r.label.specimenKind),
                    repeat: true,
                  })),
                ]
              : round === 1
                ? [...new Set(s.specimenKinds.map(normaliseSpecimenKind))].map(
                    (k) => ({ tube: null, specimen: k, repeat: false }),
                  )
                : [];
          return {
            s,
            round,
            count,
            collectLeg,
            submitLeg,
            tubes,
            collectedOn,
            rows,
          };
        });
      });
    const allTrips = buildTrips(allSamples);
    type Trip = (typeof allTrips)[number];
    const trips = filtered
      ? allTrips.filter((t) => inRange(t.collectedOn))
      : allTrips;

    /** Collected / first visits / follow-ups / submitted / specimen tubes. */
    const tally = (subset: Trip[]) => {
      const counts: Record<string, number> = {};
      for (const col of specimens) counts[col.key] = 0;
      for (const t of subset) {
        for (const r of t.rows) {
          if (r.repeat) continue;
          if (r.specimen in counts) counts[r.specimen] += 1;
        }
      }
      const newParticipants = subset.filter((t) => t.round === 1).length;
      return {
        collected: subset.length,
        newParticipants,
        followUps: subset.length - newParticipants,
        submitted: subset.filter((t) => t.submitLeg).length,
        specimens: counts,
      };
    };
    const cityOf = (t: Trip) => t.s.city?.trim() ?? '';
    const celsius = (v: unknown) => (v == null ? null : Number(v));
    const districtOf = (t: Trip) =>
      t.s.tbDistrict?.trim() || t.s.district?.trim() || '—';

    // Programme cities always show; any stray city typed on a sample is added.
    const names = cities.map((c) => c.name);
    for (const t of trips) {
      const c = cityOf(t);
      if (c && !names.includes(c)) names.push(c);
    }

    // Sheet 1 — city-wise.
    const cityRows = names.map((city) => ({
      city,
      ...tally(trips.filter((t) => cityOf(t) === city)),
    }));

    // Sheet 2 — city + district.
    const districtRows: ({ city: string; district: string } & ReturnType<
      typeof tally
    >)[] = [];
    for (const city of names) {
      const mine = trips.filter((t) => cityOf(t) === city);
      if (mine.length === 0) continue;
      const districts = Array.from(new Set(mine.map(districtOf))).sort();
      for (const district of districts) {
        districtRows.push({
          city,
          district,
          ...tally(mine.filter((t) => districtOf(t) === district)),
        });
      }
    }

    // Sheet — IRL lab-wise.
    const labNames = Array.from(
      new Set(trips.filter((t) => t.s.irlLab).map((t) => t.s.irlLab!.name)),
    ).sort();
    const labRows = labNames.map((lab) => {
      const ll = trips.filter((t) => t.s.irlLab?.name === lab);
      const { collected, newParticipants, followUps, submitted } = tally(ll);
      return {
        lab,
        city: ll[0]?.s.city ?? '—',
        collected,
        newParticipants,
        followUps,
        submitted,
      };
    });

    // Sheet — tube-level list: one row per scanned tube, newest trip first.
    // A patient with 6 of 9 tubes scanned has 6 rows. Each row carries its
    // trip's times and rider.
    const patients = trips
      .flatMap((t) => {
        const { s, round, collectLeg, submitLeg, tubes } = t;
        const trip = {
          qrCode: s.qrCode,
          trip: round,
          trips: t.count,
          patientName: s.patientName,
          nikshayId: s.nikshayId,
          projectId: s.projectId,
          city: s.city,
          district: s.tbDistrict ?? s.district,
          sex: s.sex,
          ageYears: s.ageYears,
          ageMonths: s.ageMonths,
          patientType: s.patientType,
          testFor: s.testFor,
          specimenOther: s.specimenOther,
          /// This trip's own state: at the lab once its handover is recorded.
          status: submitLeg ? 'AT_LAB' : 'COLLECTED',
          collectedOn: t.collectedOn,
          /// Null until this trip reaches the lab; the sheet leaves it blank.
          submittedOn: submitLeg?.occurredAt ?? null,
          /// Whoever ran this trip -- not always the first visit's rider.
          courier:
            collectLeg?.courier.name ??
            tubes.find((l) => l.claimedBy)?.claimedBy?.name ??
            s.repeats.find((r) => r.round === round && r.collectedBy)
              ?.collectedBy?.name ??
            (round === 1 ? (s.courier?.name ?? null) : null),
          lab: s.irlLab?.name ?? null,
          pickup: s.pickupName ?? s.collectionPoint?.name ?? null,
          pickupKind: s.pickupKind,
          /// Where the rider stood to collect on this trip. Only meaningful
          /// for house pickups, which have no address on file — the sheet
          /// turns these into a map link.
          collectLatitude: collectLeg?.latitude ?? null,
          collectLongitude: collectLeg?.longitude ?? null,
          /// Box temperature the rider logged at pickup and at the lab.
          collectTempC: celsius(collectLeg?.temperatureC),
          labTempC: celsius(submitLeg?.temperatureC),
        };
        return [...t.rows]
          .sort(
            (a, b) =>
              specimenOrder(a.specimen) - specimenOrder(b.specimen) ||
              (a.tube ?? '').localeCompare(b.tube ?? ''),
          )
          .map((r) => ({ ...trip, ...r }));
      })
      // Newest trip first; a trip's tubes stay together, in specimen order.
      .sort(
        (a, b) =>
          b.collectedOn.getTime() - a.collectedOn.getTime() ||
          a.qrCode.localeCompare(b.qrCode),
      );

    // Sheet — demographics: each patient once, if any of their trips is in
    // range.
    const samples = [...new Map(trips.map((t) => [t.s.qrCode, t.s])).values()];
    const ageSex = SamplesService.AGE_BANDS.map((band) => {
      const bb = samples.filter(
        (s) => SamplesService.ageBand(s.ageYears) === band,
      );
      return {
        band,
        male: bb.filter((s) => s.sex === 'MALE').length,
        female: bb.filter((s) => s.sex === 'FEMALE').length,
        other: bb.filter((s) => s.sex === 'OTHER').length,
      };
    }).filter((r) => r.male || r.female || r.other);
    const demographics = {
      ageSex,
      patientType: {
        PUBLIC: samples.filter((s) => s.patientType === 'PUBLIC').length,
        PRIVATE: samples.filter((s) => s.patientType === 'PRIVATE').length,
        unknown: samples.filter((s) => !s.patientType).length,
      },
      testFor: {
        DIAGNOSIS: samples.filter((s) => s.testFor === 'DIAGNOSIS').length,
        TREATMENT: samples.filter((s) => s.testFor === 'TREATMENT').length,
        unknown: samples.filter((s) => !s.testFor).length,
      },
    };

    // Per-day trend. A trip counts as collected on its collect day and as
    // submitted on the day it reached the lab, each only when that day is in
    // range. Indian day, so a 2 am collection is not filed under yesterday.
    const istDay = (d: Date) =>
      new Date(d.getTime() + 330 * 60_000).toISOString().slice(0, 10);
    const trendMap = new Map<
      string,
      { collected: number; submitted: number }
    >();
    const bump = (day: string, key: 'collected' | 'submitted') => {
      const e = trendMap.get(day) ?? { collected: 0, submitted: 0 };
      e[key] += 1;
      trendMap.set(day, e);
    };
    for (const t of trips) bump(istDay(t.collectedOn), 'collected');
    for (const t of allTrips) {
      const at = t.submitLeg?.occurredAt;
      if (at && (!filtered || inRange(at))) bump(istDay(at), 'submitted');
    }
    const trend = Array.from(trendMap.entries())
      .sort((a, b) => (a[0] < b[0] ? -1 : 1))
      .map(([date, v]) => ({ date, ...v }));

    // Today's status: tubes collected and submitted today, per city.
    const inToday = (d?: Date | null) =>
      d != null && d >= today.gte && d <= today.lte;
    const todayTrips = buildTrips(todaySamples);
    const tubesOf = (subset: Trip[]) =>
      subset.reduce((n, t) => n + t.rows.length, 0);
    const todayNames = [...names];
    for (const t of todayTrips) {
      const c = cityOf(t);
      if (c && !todayNames.includes(c)) todayNames.push(c);
    }
    const todayStatus = {
      date: todayIst,
      rows: todayNames.map((city) => {
        const mine = todayTrips.filter((t) => cityOf(t) === city);
        return {
          city,
          collected: tubesOf(mine.filter((t) => inToday(t.collectedOn))),
          submitted: tubesOf(
            mine.filter((t) => inToday(t.submitLeg?.occurredAt)),
          ),
        };
      }),
    };

    // Transport: hours from the collect leg to the lab leg, for trips in range
    // that have both, and the box temperatures logged on their legs. A
    // negative or over-a-week gap can only be a clock or data slip; those are
    // left out and counted.
    const MAX_TRANSIT_HOURS = 24 * 7;
    const timed = trips.flatMap((t) => {
      const a = t.collectLeg?.occurredAt;
      const b = t.submitLeg?.occurredAt;
      return a && b
        ? [{ t, hours: (b.getTime() - a.getTime()) / 3_600_000 }]
        : [];
    });
    const valid = timed.filter(
      (x) => x.hours >= 0 && x.hours <= MAX_TRANSIT_HOURS,
    );
    const oneDp = (n: number) => Math.round(n * 10) / 10;
    const hourStats = (hs: number[]) => {
      if (hs.length === 0) {
        return { trips: 0, avgHours: null, medianHours: null };
      }
      const sorted = [...hs].sort((a, b) => a - b);
      const mid = sorted.length >> 1;
      const median =
        sorted.length % 2 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2;
      return {
        trips: hs.length,
        avgHours: oneDp(hs.reduce((n, h) => n + h, 0) / hs.length),
        medianHours: oneDp(median),
      };
    };
    const tempStats = (subset: Trip[]) => {
      const readings = subset
        .flatMap((t) => [t.collectLeg?.temperatureC, t.submitLeg?.temperatureC])
        .map(celsius)
        .filter((v): v is number => v != null);
      return {
        readings: readings.length,
        avgTempC: readings.length
          ? oneDp(readings.reduce((n, v) => n + v, 0) / readings.length)
          : null,
      };
    };
    const siteOf = (t: Trip) =>
      t.s.pickupKind === 'HOUSE'
        ? "Patient's house"
        : t.s.pickupName?.trim() || t.s.collectionPoint?.name || '—';
    const transportFor = (subset: Trip[]) => ({
      ...hourStats(
        valid.filter((x) => subset.includes(x.t)).map((x) => x.hours),
      ),
      ...tempStats(subset),
    });
    const transportSites: ({ city: string; site: string } & ReturnType<
      typeof hourStats
    >)[] = [];
    for (const city of names) {
      const mine = valid.filter((x) => cityOf(x.t) === city);
      for (const site of Array.from(
        new Set(mine.map((x) => siteOf(x.t))),
      ).sort()) {
        transportSites.push({
          city,
          site,
          ...hourStats(
            mine.filter((x) => siteOf(x.t) === site).map((x) => x.hours),
          ),
        });
      }
    }
    const transport = {
      overall: transportFor(trips),
      cities: names.map((city) => ({
        city,
        ...transportFor(trips.filter((t) => cityOf(t) === city)),
      })),
      sites: transportSites,
      /// Trips with both legs whose gap was negative or over a week.
      excluded: timed.length - valid.length,
    };

    return {
      specimens,
      cityRows,
      districtRows,
      labRows,
      patients,
      demographics,
      trend,
      today: todayStatus,
      transport,
    };
  }

  /**
   * Resolves a hospital pickup to a facility in the master list, so rider-named
   * hospitals become real Facilities instead of living only as free text.
   *
   * - If the rider already picked a facility (`collectionPointId`), keep it.
   * - If a facility with the same name already exists, link to that one rather
   *   than making a duplicate.
   * - Otherwise create a new facility flagged `addedByRider`, carrying the GPS
   *   fix and the programme TB district, and return its id.
   *
   * Houses are never turned into facilities. Returns the facility id to store as
   * the sample's collection point, or the caller's original value.
   */
  private async linkHospitalFacility(
    dto: CreateSampleDto,
    actorId: string,
  ): Promise<number | null> {
    if (dto.collectionPointId) return dto.collectionPointId;
    const name = dto.pickupName?.trim();
    if (dto.pickupKind !== 'HOSPITAL' || !name) return null;

    const existing = await this.prisma.facility.findFirst({
      where: { name: { equals: name, mode: 'insensitive' } },
      select: { hfid: true },
    });
    if (existing) return existing.hfid;

    // Rider-added facilities take negative hfids: the imported Nikshay list is
    // all positive, so the two ranges can never collide.
    const min = await this.prisma.facility.aggregate({ _min: { hfid: true } });
    const hfid = Math.min(0, min._min.hfid ?? 0) - 1;
    const hasFix = dto.latitude != null && dto.longitude != null;

    const facility = await this.prisma.facility.create({
      data: {
        hfid,
        name,
        type: 'HOSPITAL',
        district: dto.tbDistrict ?? null,
        latitude: dto.latitude ?? null,
        longitude: dto.longitude ?? null,
        locationSetAt: hasFix ? new Date() : null,
        locationSetById: hasFix ? actorId : null,
        addedByRider: true,
      },
      select: { hfid: true },
    });
    await this.audit(actorId, 'facility.create', String(facility.hfid), {
      name,
      addedByRider: true,
    });
    return facility.hfid;
  }

  /**
   * Records where this sample was picked up, remembering the place if it is new.
   *
   * Returns the id of the remembered location so the sample can point at it.
   */
  private async rememberPickup(
    dto: CreateSampleDto,
    actorId: string,
  ): Promise<string | null> {
    if (!dto.pickupKind || dto.latitude == null || dto.longitude == null) {
      return null;
    }

    // The rider tapped a place we already knew.
    if (dto.pickupLocationId) {
      const known = await this.prisma.pickupLocation.update({
        where: { id: dto.pickupLocationId },
        data: { useCount: { increment: 1 } },
        select: { id: true },
      });
      return known.id;
    }

    // A patient's house is not a landmark — remembering every one would fill
    // the list with addresses no other rider will ever return to, and would
    // quietly build a map of where patients live. Only hospitals are kept.
    if (dto.pickupKind !== 'HOSPITAL' || !dto.pickupName?.trim()) return null;

    const created = await this.prisma.pickupLocation.create({
      data: {
        name: dto.pickupName.trim(),
        kind: 'HOSPITAL',
        latitude: dto.latitude,
        longitude: dto.longitude,
        createdById: actorId,
      },
      select: { id: true },
    });
    return created.id;
  }

  /**
   * Checks the scanned NGO tube labels and works out what they say.
   *
   * Everything here must hold before a sample exists, because each failure means
   * the rider is holding something we cannot safely record:
   *
   * - **Mixed serials** — two patients' label sets got shuffled. Recording it
   *   would attach one child's results to another's record, so it is refused
   *   outright rather than resolved by guessing.
   * - **Not in the inventory** — the code parses but was never issued. Since the
   *   format has no checksum, the inventory is the only thing that can say so.
   * - **Wrong city** — a Mumbai rider using a Delhi label means the label sheets
   *   have been mixed up between teams, and the stock counts for both cities
   *   would drift.
   */
  private async resolveEtbicLabels(codes: string[], city?: string) {
    const parsed = codes.map(parseEtbic);
    if (parsed.some((l) => l === null)) {
      throw new BadRequestException('Not a label from the NGO series');
    }
    const labels = parsed as NonNullable<(typeof parsed)[number]>[];

    if (!sameSerial(labels)) {
      throw new BadRequestException(
        'Those labels belong to different patients — check the serial numbers match',
      );
    }

    // A rider double-scanning the same tube is normal, not a second specimen.
    const byCode = new Map(labels.map((l) => [l.code, l]));
    const unique = [...byCode.values()];
    const { serial, cityCode } = unique[0];

    const issued = await this.prisma.sampleLabel.findMany({
      where: { code: { in: [...byCode.keys()] } },
      select: { code: true },
    });
    if (issued.length !== unique.length) {
      const known = new Set(issued.map((l) => l.code));
      throw new BadRequestException({
        message: 'Those labels are not part of the issued series',
        unknown: unique.filter((l) => !known.has(l.code)).map((l) => l.code),
      });
    }

    const expectedCity = cityNameFor(cityCode);
    if (
      expectedCity &&
      city &&
      city.trim().toLowerCase() !== expectedCity.toLowerCase()
    ) {
      throw new BadRequestException(
        `That is a ${expectedCity} label but the sample is recorded in ${city.trim()}`,
      );
    }

    return {
      serial,
      codes: unique.map((l) => l.code),
      // Derived, never taken from the client: the label says what it is, so
      // there is no second answer to disagree with.
      specimenKinds: [...new Set(unique.map((l) => l.specimenKind))],
    };
  }

  async create(dto: CreateSampleDto, actor: Actor) {
    if (dto.qrCode && dto.labelCodes?.length) {
      throw new BadRequestException(
        'Send either an MJK label or NGO labels, not both',
      );
    }

    const scanned = dto.labelCodes?.length
      ? await this.resolveEtbicLabels(dto.labelCodes, dto.city)
      : null;

    // The DTO checks the shape; this checks the label is really ours. Without
    // it a hand-typed code one character off would open a brand new run rather
    // than the sample the courier is holding.
    let qrCode: string;
    if (scanned) {
      qrCode = scanned.serial;
    } else {
      if (!dto.qrCode) {
        throw new BadRequestException('A scanned label is required');
      }
      qrCode = normaliseLabel(dto.qrCode);
      if (!isMjkLabel(qrCode)) {
        throw new BadRequestException('Not an MJK sample label');
      }
    }

    const existing = await this.prisma.sample.findUnique({
      where: { qrCode },
    });
    if (existing) {
      throw new ConflictException('That QR code is already in use');
    }

    const point = dto.collectionPointId
      ? await this.prisma.facility.findUnique({
          where: { hfid: dto.collectionPointId },
          select: { hfid: true, district: true },
        })
      : null;
    if (dto.collectionPointId && !point) {
      throw new BadRequestException('Collection point not found');
    }

    if (dto.labId) {
      const lab = await this.prisma.facility.findUnique({
        where: { hfid: dto.labId },
      });
      if (!lab) throw new BadRequestException('Lab not found');
    }

    // nikshayId is stored on the sample as free text — Transport keeps the
    // patient's identity without owning a patient record.
    const pickupLocationId = await this.rememberPickup(dto, actor.id);
    // A rider-named hospital becomes (or links to) a real facility, so it shows
    // up in the Facilities list and geofences future arrivals.
    const collectionPointId = await this.linkHospitalFacility(dto, actor.id);

    const sample = await this.prisma
      .$transaction(async (tx) => {
        const created = await tx.sample.create({
          data: {
            qrCode,
            pickupKind: dto.pickupKind,
            pickupName: dto.pickupName?.trim(),
            pickupLocationId,
            consentBy: dto.consentBy,
            sex: dto.sex,
            ageYears: dto.ageYears,
            ageMonths: dto.ageMonths,
            projectId: dto.projectId?.trim(),
            city: dto.city,
            tbDistrict: dto.tbDistrict,
            treatmentUnit: dto.treatmentUnit,
            fatherName: dto.fatherName?.trim(),
            fatherMobile: dto.fatherMobile?.trim(),
            motherName: dto.motherName?.trim(),
            motherMobile: dto.motherMobile?.trim(),
            guardianName: dto.guardianName?.trim(),
            guardianMobile: dto.guardianMobile?.trim(),
            specimenKinds: scanned?.specimenKinds ?? dto.specimenKinds ?? [],
            specimenOther: dto.specimenOther?.trim(),
            irlLabId: dto.irlLabId,
            nikshayId: dto.nikshayId,
            patientName: dto.patientName,
            patientType: dto.patientType,
            testFor: dto.testFor,
            sampleCount: dto.sampleCount ?? 1,
            specimenId: dto.specimenId,
            testTypeId: dto.testTypeId,
            collectionPointId,
            labId: dto.labId,
            // The programme's TB district is the one staff filter by. A facility's
            // own district is only a fallback for samples recorded the old way.
            district: dto.tbDistrict ?? point?.district,
            courierId: actor.id,
          },
        });

        if (scanned) {
          // Claim the tubes. `sampleId: null` is the whole guard: if another
          // sample already took one of these labels -- a duplicate print, or a
          // sticker peeled off one tube and reused on another -- fewer rows match
          // than we asked for and the transaction rolls the sample back. Without
          // the count check both samples would succeed and one child's results
          // would be filed under the other's name.
          const { count } = await tx.sampleLabel.updateMany({
            where: { code: { in: scanned.codes }, sampleId: null },
            data: {
              sampleId: created.id,
              claimedAt: new Date(),
              round: 1,
              claimedById: actor.id,
            },
          });
          if (count !== scanned.codes.length) {
            throw new ConflictException(
              'One of those labels has already been used for another sample',
            );
          }
        }

        return tx.sample.findUniqueOrThrow({
          where: { id: created.id },
          include: SAMPLE_INCLUDE,
        });
      })
      // The findUnique above is not a lock: two riders submitting the same
      // patient at once both pass it and race to insert. The unique index is
      // what settles it, and the loser must hear "already in use" rather than a
      // database error — this is a normal thing to happen on a flaky connection
      // where the rider taps submit twice.
      .catch((e: unknown) => {
        if (
          e instanceof Error &&
          'code' in e &&
          (e as { code?: string }).code === 'P2002'
        ) {
          throw new ConflictException('That QR code is already in use');
        }
        throw e;
      });

    await this.audit(actor.id, 'sample.create', sample.id, { qrCode });
    return sample;
  }

  /**
   * Start a later collection trip for a patient already in the system.
   *
   * A patient's sheet holds nine tubes and they are not all filled on one visit:
   * stool today, a tongue swab when the programme asks for one a fortnight
   * later. That second tube is a separate journey -- its own pickup, cold-chain
   * reading and lab handover -- but it belongs to the **same patient record**,
   * extending the list rather than starting a parallel one.
   *
   * Deliberately not part of `create()`. The patient's details were captured on
   * the first visit and are not asked for again in front of the family, so there
   * is no `CreateSampleDto` to send; overloading creation would mean the server
   * deciding which of forty submitted fields to ignore.
   *
   * The tube labels do all the work here: `specimenKinds` grows from what was
   * scanned, so a mismatch between what the rider ticked and what they are
   * holding stays structurally impossible.
   */
  async openRound(sampleId: string, dto: OpenRoundDto, actor: Actor) {
    const labelCodes = dto.labelCodes ?? [];
    const repeatIds = [...new Set(dto.repeatIds ?? [])];
    if (labelCodes.length === 0 && repeatIds.length === 0) {
      throw new BadRequestException(
        'Scan a sample, or choose a repeat to collect',
      );
    }

    const sample = await this.prisma.sample.findUnique({
      where: { id: sampleId },
      include: {
        legs: { select: { stage: true, round: true, courierId: true } },
        labels: { select: { code: true, round: true } },
        repeats: {
          select: { id: true, round: true, collectedById: true },
        },
      },
    });
    if (!sample) throw new NotFoundException('Sample not found');

    // A repeat trip retried after a lost response: this rider's own earlier
    // attempt already opened the round and collected these repeats. Hand back
    // the record instead of a conflict, so the app carries on to the leg.
    const asked = sample.repeats.filter((r) => repeatIds.includes(r.id));
    if (asked.length !== repeatIds.length) {
      throw new BadRequestException('That repeat is not on this patient');
    }
    if (
      labelCodes.length === 0 &&
      asked.every(
        (r) => r.round === sample.currentRound && r.collectedById === actor.id,
      )
    ) {
      return this.prisma.sample.findUniqueOrThrow({
        where: { id: sampleId },
        include: SAMPLE_INCLUDE,
      });
    }
    const done = asked.filter((r) => r.round != null);
    if (done.length) {
      throw new ConflictException(
        'That repeat has already been collected — refresh the patient',
      );
    }

    // Deliberately **not** `assertAccess`. A later tube is collected by whoever
    // is on shift, who may never have met this patient -- gating on prior
    // involvement would refuse the very rider the trip was assigned to. What
    // authorises them is the sheet in their hand: the labels must be unclaimed
    // tubes of this patient's serial, which `resolveEtbicLabels` and the claim
    // guard below both enforce. A rider cannot open a patient they are not
    // holding a fresh tube for, so this is possession, not an open door.

    // Only the NGO series has a sheet of nine to come back to. An MJK code is one
    // tube and nothing else was ever printed alongside it.
    if (!isEtbicSerial(sample.qrCode)) {
      throw new BadRequestException(
        'This patient was recorded with a legacy MJK label, which has no second tube to collect',
      );
    }

    // One trip at a time. Opening a new round while the last tube is still in a
    // bag would leave two rounds both expecting a handover at the lab, and the
    // rider's screen can only show them one.
    const open = STAGE_ORDER.filter(
      (stage) =>
        !sample.legs.some(
          (l) => l.round === sample.currentRound && l.stage === stage,
        ),
    );
    if (open.length) {
      throw new ConflictException(
        `Finish the collection already in progress first — "${open[0]
          .replaceAll('_', ' ')
          .toLowerCase()}" is still to be recorded`,
      );
    }

    const scanned = labelCodes.length
      ? await this.resolveEtbicLabels(labelCodes, sample.city ?? undefined)
      : null;

    // The serial is the patient. A different one means the rider has picked up
    // another child's sheet, which is the one mistake that must never be
    // absorbed quietly.
    if (scanned && scanned.serial !== sample.qrCode) {
      throw new BadRequestException(
        'Those labels belong to a different patient — check the serial matches',
      );
    }

    // Looked up for the message only; the claim below is what actually decides.
    // Worth the extra query: "you already collected the stool on trip 1" and
    // "that tube is on another child's record" need very different reactions
    // from the rider, and a single count mismatch cannot tell them apart.
    const taken = scanned
      ? sample.labels.filter((l) => scanned.codes.includes(l.code))
      : [];
    if (taken.length) {
      throw new ConflictException(
        `Already collected for this patient: ${taken
          .map((l) => `${l.code} (trip ${l.round ?? 1})`)
          .join(', ')}`,
      );
    }

    const round = sample.currentRound + 1;

    const updated = await this.prisma.$transaction(async (tx) => {
      if (scanned) {
        // The same guard the first collection uses, and for the same reason:
        // a duplicate print or a sticker peeled off one tube and stuck on
        // another must not file one child's results under a second child's
        // name.
        const { count } = await tx.sampleLabel.updateMany({
          where: { code: { in: scanned.codes }, sampleId: null },
          data: {
            sampleId,
            claimedAt: new Date(),
            round,
            claimedById: actor.id,
          },
        });
        if (count !== scanned.codes.length) {
          throw new ConflictException(
            'One of those labels has already been used for another sample',
          );
        }
      }

      if (repeatIds.length) {
        // Guarded on `round: null` the way a label claim is guarded on
        // `sampleId: null`: two riders picking the same repeat cannot both
        // collect it.
        const { count } = await tx.tubeRepeat.updateMany({
          where: { id: { in: repeatIds }, sampleId, round: null },
          data: { round, collectedAt: new Date(), collectedById: actor.id },
        });
        if (count !== repeatIds.length) {
          throw new ConflictException(
            'That repeat has already been collected — refresh the patient',
          );
        }
      }

      await tx.sample.update({
        where: { id: sampleId },
        data: {
          currentRound: round,
          // Union, not replace: the list is everything this patient has given
          // across every trip. A repeat adds nothing: its tube is already on
          // the list from the trip that first collected it.
          specimenKinds: [
            ...new Set([
              ...sample.specimenKinds,
              ...(scanned?.specimenKinds ?? []),
            ]),
          ],
        },
      });

      return tx.sample.findUniqueOrThrow({
        where: { id: sampleId },
        include: SAMPLE_INCLUDE,
      });
    });

    await this.audit(actor.id, 'sample.round.open', sampleId, {
      round,
      codes: scanned?.codes ?? [],
      specimenKinds: scanned?.specimenKinds ?? [],
      repeatIds,
    });
    return updated;
  }

  /**
   * An admin asks for one of this patient's tubes to be collected again --
   * the lab rejected it, it leaked. Nothing about the first collection
   * changes; the request waits until a rider collects it on a new trip.
   */
  async requestRepeat(sampleId: string, dto: RequestRepeatDto, actor: Actor) {
    const code = normaliseLabel(dto.labelCode);
    const label = await this.prisma.sampleLabel.findUnique({
      where: { code },
      select: { sampleId: true },
    });
    if (!label || label.sampleId !== sampleId) {
      throw new BadRequestException('That sample is not on this patient');
    }
    const pending = await this.prisma.tubeRepeat.count({
      where: { labelCode: code, round: null },
    });
    if (pending) {
      throw new ConflictException(
        'A repeat is already waiting to be collected for that sample',
      );
    }

    const note = dto.note?.trim() || null;
    const repeat = await this.prisma.tubeRepeat.create({
      data: { sampleId, labelCode: code, note, requestedById: actor.id },
    });
    await this.audit(actor.id, 'sample.repeat.request', sampleId, {
      repeatId: repeat.id,
      labelCode: code,
      note,
    });
    return this.prisma.sample.findUniqueOrThrow({
      where: { id: sampleId },
      include: SAMPLE_INCLUDE,
    });
  }

  /**
   * Withdraws a repeat asked for by mistake. Only while it is still to
   * collect: once a rider has collected it, it is part of the record.
   */
  async cancelRepeat(sampleId: string, repeatId: string, actor: Actor) {
    const repeat = await this.prisma.tubeRepeat.findFirst({
      where: { id: repeatId, sampleId },
    });
    if (!repeat) throw new NotFoundException('Repeat not found');
    const { count } = await this.prisma.tubeRepeat.deleteMany({
      where: { id: repeatId, round: null },
    });
    if (!count) {
      throw new ConflictException(
        'That repeat has already been collected, so it stays on the record',
      );
    }
    await this.audit(actor.id, 'sample.repeat.cancel', sampleId, {
      repeatId,
      labelCode: repeat.labelCode,
      note: repeat.note,
    });
    return this.prisma.sample.findUniqueOrThrow({
      where: { id: sampleId },
      include: SAMPLE_INCLUDE,
    });
  }

  /**
   * Every repeat still to collect, oldest first: the riders' list of patients
   * to go back to. Not scoped to the rider -- a repeat is collected by
   * whoever is on shift, as any later trip is.
   */
  async pendingRepeats() {
    const rows = await this.prisma.tubeRepeat.findMany({
      where: { round: null },
      orderBy: { requestedAt: 'asc' },
      select: {
        id: true,
        labelCode: true,
        note: true,
        requestedAt: true,
        label: { select: { specimenKind: true } },
        sample: {
          select: {
            id: true,
            qrCode: true,
            patientName: true,
            city: true,
            status: true,
          },
        },
      },
    });
    return rows.map((r) => ({
      id: r.id,
      labelCode: r.labelCode,
      specimenKind: r.label.specimenKind,
      note: r.note,
      requestedAt: r.requestedAt,
      sampleId: r.sample.id,
      qrCode: r.sample.qrCode,
      patientName: r.sample.patientName,
      city: r.sample.city,
    }));
  }

  /**
   * Adds tubes to the trip already in the rider's bag.
   *
   * A rider scans one tube, continues, saves the patient -- and only then
   * reaches for the child's other tubes. `openRound` rightly refuses, because
   * the trip is not finished, and before this existed the remaining tubes rode
   * to the lab unrecorded. They are not a second visit: they were handed over
   * at the same door, in the same box, under the same signature. So they join
   * the **current** round and its collect leg stands as their evidence; no new
   * leg, photo or signature is asked for.
   *
   * Open only between the collect leg and the lab leg. Before the collect leg
   * there is no evidence for the tubes to share; after the lab leg the box has
   * been handed over and counted, and a tube appearing in it afterwards would
   * be a record the lab never acknowledged.
   */
  async addTubes(sampleId: string, dto: OpenRoundDto, actor: Actor) {
    const labelCodes = dto.labelCodes ?? [];
    if (labelCodes.length === 0) {
      throw new BadRequestException('Scan the samples to add');
    }
    const sample = await this.prisma.sample.findUnique({
      where: { id: sampleId },
      include: {
        legs: { select: { stage: true, round: true, courierId: true } },
        labels: { select: { code: true, round: true } },
      },
    });
    if (!sample) throw new NotFoundException('Sample not found');

    if (!isEtbicSerial(sample.qrCode)) {
      throw new BadRequestException(
        'This patient was recorded with a legacy MJK label, which has no second tube to collect',
      );
    }

    const round = sample.currentRound;
    const thisRound = sample.legs.filter((l) => l.round === round);
    const collect = thisRound.find((l) => l.stage === 'COLLECT_FROM_POINT');
    if (!collect) {
      throw new ConflictException(
        'Record the collection first — there is nothing to add these tubes to yet',
      );
    }
    if (thisRound.some((l) => l.stage === 'SUBMIT_TO_LAB')) {
      throw new ConflictException(
        'This collection has already been handed over at the lab — collect these tubes as a new visit',
      );
    }

    // The tubes join a box that is in one rider's hands. Unlike `openRound`,
    // possession of a fresh label is not enough here: someone else adding to
    // it would put a tube on a handover they will not be making.
    if (actor.role !== 'ADMIN' && collect.courierId !== actor.id) {
      throw new ForbiddenException(
        'Another courier collected this round — it is in their bag',
      );
    }

    const scanned = await this.resolveEtbicLabels(
      labelCodes,
      sample.city ?? undefined,
    );
    if (scanned.serial !== sample.qrCode) {
      throw new BadRequestException(
        'Those labels belong to a different patient — check the serial matches',
      );
    }

    // A retried request after a lost response must not read as a failure: the
    // tubes it carries are already on this patient. Only the rest are claimed.
    const mine = new Set(sample.labels.map((l) => l.code));
    const fresh = scanned.codes.filter((c) => !mine.has(c));

    const updated = await this.prisma.$transaction(async (tx) => {
      if (fresh.length) {
        // Same guard as the first collection: a label already on another
        // child's record must never be absorbed quietly.
        const { count } = await tx.sampleLabel.updateMany({
          where: { code: { in: fresh }, sampleId: null },
          data: {
            sampleId,
            claimedAt: new Date(),
            round,
            claimedById: actor.id,
          },
        });
        if (count !== fresh.length) {
          throw new ConflictException(
            'One of those labels has already been used for another sample',
          );
        }

        await tx.sample.update({
          where: { id: sampleId },
          data: {
            specimenKinds: [
              ...new Set([...sample.specimenKinds, ...scanned.specimenKinds]),
            ],
          },
        });
      }

      return tx.sample.findUniqueOrThrow({
        where: { id: sampleId },
        include: SAMPLE_INCLUDE,
      });
    });

    if (fresh.length) {
      await this.audit(actor.id, 'sample.tubes.add', sampleId, {
        round,
        codes: fresh,
        specimenKinds: scanned.specimenKinds,
      });
    }
    return updated;
  }

  /**
   * Record one stage. Stages must happen in order — accepting them out of order
   * would corrupt both the status and the kilometre totals used for invoicing.
   */
  async recordLeg(sampleId: string, dto: RecordLegDto, actor: Actor) {
    const sample = await this.prisma.sample.findUnique({
      where: { id: sampleId },
      include: {
        legs: { select: { stage: true, round: true, courierId: true } },
        labels: { select: { claimedById: true } },
        repeats: REPEAT_ACCESS,
      },
    });
    if (!sample) throw new NotFoundException('Sample not found');
    this.assertAccess(sample, actor);

    // Legs are recorded against the trip the sample is currently on. Earlier
    // rounds are finished history: their stages must not block this one, and
    // this one must not reopen them.
    const round = sample.currentRound;
    const thisRound = sample.legs.filter((l) => l.round === round);

    // A later round is collected by whoever is on shift, but once someone has
    // picked the tube up it is in *their* bag -- the handover at the lab has to
    // be recorded by the same rider.
    const holder = thisRound.find(
      (l) => l.stage === 'COLLECT_FROM_POINT',
    )?.courierId;
    if (
      actor.role !== 'ADMIN' &&
      holder != null &&
      holder !== actor.id &&
      dto.stage !== 'COLLECT_FROM_POINT'
    ) {
      throw new ForbiddenException(
        'Another courier collected this round — it is in their bag',
      );
    }

    const done = new Set(thisRound.map((l) => l.stage));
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

    // Verify the position against the site before trusting the arrival.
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

    // A failed check is only allowed through when the courier explicitly says
    // so. The code is what the app keys its "Record anyway" on; the message is
    // for the rider and says what went wrong, not which button to press, since
    // an APK that predates the button would otherwise point at nothing.
    if (verdict.check !== 'VERIFIED' && !dto.geofenceOverridden) {
      throw new BadRequestException({
        message: verdict.message,
        code: 'LOCATION_UNVERIFIED',
        check: verdict.check,
      });
    }

    if (fix) {
      await this.location.recordPing(actor.id, fix, sampleId, dto.address);
    }

    // The leg and the status it implies are one fact, written together
    // (BUG-13). Apart, a restart between them -- a deploy reloading pm2 -- left
    // a sample whose collect leg existed while its status still said
    // otherwise: listed for the lab, then refused there.
    const nextStatus = STATUS_AFTER[dto.stage];
    await this.prisma
      .$transaction(async (tx) => {
        await tx.sampleLeg.create({
          data: {
            sampleId,
            stage: dto.stage,
            round,
            facilityId: dto.facilityId,
            courierId: actor.id,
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
            ackMobile: dto.ackMobile,
            occurredAt: dto.occurredAt ? new Date(dto.occurredAt) : undefined,
          },
        });
        if (nextStatus) {
          await tx.sample.update({
            where: { id: sampleId },
            data: { status: nextStatus },
          });
        }
      })
      // The `done` check above is not a lock: a double tap on a slow
      // connection sends two requests that both pass it, and the unique index
      // on (sampleId, stage, round) settles the race. The loser must hear the
      // same 409 as a later retry -- which the app now treats as "already
      // recorded" (BUG-9) -- not a 500.
      .catch((e: unknown) => {
        if (
          e instanceof Error &&
          'code' in e &&
          (e as { code?: string }).code === 'P2002'
        ) {
          throw new ConflictException('That stage is already recorded');
        }
        throw e;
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

    await this.audit(
      actor.id,
      `sample.leg.${dto.stage.toLowerCase()}`,
      sampleId,
      {
        round,
        temperatureC: dto.temperatureC,
        locationCheck: verdict.check,
        distanceM: verdict.distanceM,
        geofenceOverridden: dto.geofenceOverridden ?? false,
      },
    );

    return this.findOne(sampleId, actor);
  }

  /**
   * Photos. The referral form is filed against the sample as a whole; the
   * patient's Annexure against the trip it was signed on; the rest against one
   * stage of the journey.
   */
  async attachPhoto(
    sampleId: string,
    slot: PhotoSlot,
    stage: SampleStage | undefined,
    file: Express.Multer.File,
    actor: Actor,
  ) {
    const sample = await this.prisma.sample.findUnique({
      where: { id: sampleId },
      select: {
        id: true,
        courierId: true,
        formPhotoKeys: true,
        legs: { select: { courierId: true } },
        labels: { select: { claimedById: true } },
        repeats: REPEAT_ACCESS,
      },
    });
    if (!sample) throw new NotFoundException('Sample not found');
    // The same rule as recording a stage. This was once creator-only, which
    // let a second rider on a repeat trip record the leg and then lost every
    // photo and signature they took for it to "Not your sample".
    this.assertAccess(sample, actor);
    if (!file) throw new BadRequestException('No file uploaded');
    if (!/\.(jpe?g|png|webp|heic)$/i.test(file.originalname)) {
      throw new BadRequestException('Only image files are allowed');
    }

    const key = `samples/${sampleId}/${slot}-${randomUUID()}${extname(
      file.originalname,
    ).toLowerCase()}`;
    await this.storage.put(key, file.buffer, file.mimetype);

    if (slot === 'form') {
      // The referral form runs to several pages, so these accumulate rather
      // than replace. Five is the ceiling the programme's form runs to; the app
      // asks for at least four, which cannot be enforced here because the pages
      // arrive one request at a time.
      if (sample.formPhotoKeys.length >= FORM_PAGES_MAX) {
        throw new BadRequestException(
          `A form can have at most ${FORM_PAGES_MAX} pages`,
        );
      }
      await this.prisma.sample.update({
        where: { id: sampleId },
        data: { formPhotoKeys: { push: key } },
      });
    } else if (slot === 'annexure') {
      // Every trip records its own annexure, so the pages go on the newest
      // round's collect leg and accumulate like form pages. No `stage` is read:
      // APKs up to 1.0.9 send none, and an annexure only ever belongs to a
      // collection. Those older builds meant "replace" by a second upload; it
      // now adds a page, which loses nothing.
      const leg = await this.prisma.sampleLeg.findFirst({
        where: { sampleId, stage: 'COLLECT_FROM_POINT' },
        orderBy: { round: 'desc' },
        select: { id: true, annexurePhotoKeys: true },
      });
      if (!leg) throw new BadRequestException('Record the collection first');
      if (leg.annexurePhotoKeys.length >= ANNEXURE_PAGES_MAX) {
        throw new BadRequestException(
          `An annexure can have at most ${ANNEXURE_PAGES_MAX} pages per trip`,
        );
      }
      await this.prisma.sampleLeg.update({
        where: { id: leg.id },
        data: { annexurePhotoKeys: { push: key } },
      });
    } else {
      if (!stage) {
        throw new BadRequestException('stage is required for this photo');
      }
      // The newest round's leg: photos are uploaded immediately after the leg
      // is recorded, so the trip in progress is the one being photographed. An
      // earlier round's evidence is finished and must not be overwritten by a
      // later visit's box photo.
      const leg = await this.prisma.sampleLeg.findFirst({
        where: { sampleId, stage },
        orderBy: { round: 'desc' },
      });
      if (!leg) throw new BadRequestException('Record that stage first');

      await this.prisma.sampleLeg.update({
        where: { id: leg.id },
        data: {
          boxPhotoKey: slot === 'box' ? key : undefined,
          samplePhotoKey: slot === 'sample' ? key : undefined,
          ackSignatureKey: slot === 'signature' ? key : undefined,
        },
      });
    }

    return { key };
  }

  /**
   * A short-lived link to one photo, for someone entitled to see it (SEC-1).
   *
   * This once signed any key it was given, and the same bucket holds the
   * database dumps under predictable names -- so any courier account could
   * have fetched every patient record. Now the key must be a photo of a sample
   * (`samples/<id>/<file>`, exactly as `attachPhoto` writes them) and the
   * caller must be able to see that sample, by the same rule as reading it.
   * The shape check is strict on purpose: no `..`, no extra segments, nothing
   * that could reach outside the sample's own folder.
   */
  async photoUrl(key: string, actor: Actor) {
    const m = /^samples\/([A-Za-z0-9-]+)\/[A-Za-z0-9_-]+\.[a-z]+$/.exec(
      key ?? '',
    );
    if (!m) throw new BadRequestException('Not a sample photo');

    const sample = await this.prisma.sample.findUnique({
      where: { id: m[1] },
      select: {
        createdAt: true,
        courierId: true,
        legs: { select: { courierId: true } },
        labels: { select: { claimedById: true } },
        repeats: REPEAT_ACCESS,
      },
    });
    if (!sample) throw new NotFoundException('Sample not found');
    this.assertAccess(sample, actor);
    // Next-day buffer: the viewer cannot see this patient yet at all.
    if (actor.role === 'VIEWER' && sample.createdAt >= this.istMidnight()) {
      throw new NotFoundException('Sample not found');
    }

    return { url: await this.storage.getSignedUrl(key), expiresIn: 900 };
  }

  async recordPing(
    actor: Actor,
    data: Fix & { address?: string; sampleId?: string },
  ) {
    const { address, sampleId, ...fix } = data;

    // SEC-4: a ping filed against a sample moves that sample's billed
    // distance, so only someone on the sample may file one. The app drops a
    // refused ping silently, which is right for a stray one.
    if (sampleId) {
      const sample = await this.prisma.sample.findUnique({
        where: { id: sampleId },
        select: {
          courierId: true,
          legs: { select: { courierId: true } },
          labels: { select: { claimedById: true } },
          repeats: REPEAT_ACCESS,
        },
      });
      if (!sample) throw new NotFoundException('Sample not found');
      this.assertAccess(sample, actor);
    }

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

  /**
   * Which samples a courier may see.
   *
   * Not just the ones they created. A patient's later tubes can be collected by
   * whoever is on shift that day, so a rider who ran *any* round of a sample has
   * to be able to open it -- otherwise the second trip is invisible to the
   * person making it. The original collector stays on `Sample.courierId`, which
   * is why this is a widening and not a reassignment: handing the record to the
   * newest rider would erase who did the first trip.
   */
  private courierScope(actor: Actor): Prisma.SampleWhereInput[] {
    // VIEWER sees every sample; the controller lets it reach read routes only.
    if (actor.role === 'ADMIN' || actor.role === 'VIEWER') return [];
    return [
      {
        OR: [
          { courierId: actor.id },
          { legs: { some: { courierId: actor.id } } },
          { labels: { some: { claimedById: actor.id } } },
          { repeats: { some: { collectedById: actor.id } } },
        ],
      },
    ];
  }

  /** The same test as {@link courierScope}, applied to a sample already loaded. */
  private assertAccess(
    sample: {
      courierId: string;
      legs: { courierId: string }[];
      labels?: { claimedById: string | null }[];
      repeats?: { round: number | null; collectedById: string | null }[];
    },
    actor: Actor,
  ) {
    if (actor.role === 'ADMIN' || actor.role === 'VIEWER') return;
    if (sample.courierId === actor.id) return;
    if (sample.legs.some((l) => l.courierId === actor.id)) return;
    // Claiming the tube comes before recording the leg. A rider whose app died
    // in between has opened a trip they could otherwise never return to --
    // exactly the orphan this backlog already has an item about.
    if (sample.labels?.some((l) => l.claimedById === actor.id)) return;
    // A repeat this rider collected, or one still waiting to be collected. The
    // second is the same reasoning as a fresh tube in `findByQr`: a repeat is
    // collected by whoever is on shift, and with no new sticker to scan the
    // pending request is what sends them to this patient.
    if (
      sample.repeats?.some(
        (r) => r.round == null || r.collectedById === actor.id,
      )
    ) {
      return;
    }
    throw new ForbiddenException('Not your sample');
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
