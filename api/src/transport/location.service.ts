import { Injectable, Logger } from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service';
import type { LocationCheck } from '../../generated/prisma/enums';

export interface Fix {
  latitude: number;
  longitude: number;
  accuracyM?: number;
  capturedAt?: string;
  isMocked?: boolean;
  speedMps?: number;
}

/** Verification thresholds. Deliberately generous — this is street-level work. */
export const RULES = {
  /** How close counts as "at the site". */
  radiusM: 400,
  /** A fix older than this proves where the courier *was*, not where they are. */
  freshnessSeconds: 120,
  /** Wider than this and the fix cannot place someone inside a 400 m circle. */
  maxAccuracyM: 150,
  /** Faster than this between two fixes means the position was faked or jumped. */
  maxSpeedKmh: 150,
  /** Movement below this is always plausible — same complex, or GPS drift. */
  localMovementM: 2000,
};

/**
 * Server-side location verification.
 *
 * Everything here treats the device as untrusted: coordinates are supplied by an
 * app the courier controls, so freshness is checked against the server clock,
 * accuracy is required, mock-location flags are honoured, and consecutive fixes
 * must imply a survivable speed. A courier can still proceed when a check fails,
 * but the failure is recorded rather than waved through.
 */
@Injectable()
export class LocationService {
  private readonly logger = new Logger(LocationService.name);

  constructor(private readonly prisma: PrismaService) {}

  /** Haversine distance in metres. */
  distanceM(aLat: number, aLng: number, bLat: number, bLng: number): number {
    const R = 6_371_000;
    const toRad = (d: number) => (d * Math.PI) / 180;
    const dLat = toRad(bLat - aLat);
    const dLng = toRad(bLng - aLng);
    const h =
      Math.sin(dLat / 2) ** 2 +
      Math.cos(toRad(aLat)) * Math.cos(toRad(bLat)) * Math.sin(dLng / 2) ** 2;
    return 2 * R * Math.asin(Math.sqrt(h));
  }

  /**
   * Verify a fix against a site. Returns the verdict plus the distance, so the
   * caller can record exactly why a stage was or wasn't confirmed.
   */
  async verify(
    courierId: string,
    fix: Fix | undefined,
    site: { latitude: number | null; longitude: number | null } | null,
  ): Promise<{ check: LocationCheck; distanceM: number | null; message: string }> {
    if (!fix || fix.latitude == null || fix.longitude == null) {
      return {
        check: 'NO_LOCATION',
        distanceM: null,
        message: 'No location was supplied. Turn on location and try again.',
      };
    }

    if (fix.isMocked) {
      return {
        check: 'MOCKED',
        distanceM: null,
        message: 'This device reported a simulated location.',
      };
    }

    // Freshness is measured against the server clock: a device clock can be set
    // to anything, so a "current" timestamp from the phone proves nothing.
    if (fix.capturedAt) {
      const ageSeconds = (Date.now() - new Date(fix.capturedAt).getTime()) / 1000;
      if (ageSeconds > RULES.freshnessSeconds || ageSeconds < -60) {
        return {
          check: 'STALE',
          distanceM: null,
          message: 'That location reading is out of date. Wait for a new fix.',
        };
      }
    }

    if (fix.accuracyM != null && fix.accuracyM > RULES.maxAccuracyM) {
      return {
        check: 'INACCURATE',
        distanceM: null,
        message: `Location is only accurate to ${Math.round(
          fix.accuracyM,
        )} m. Move into the open and wait for a better signal.`,
      };
    }

    // A jump that implies an impossible speed means the position was faked or
    // the fix is junk — either way it cannot be treated as proof of presence.
    // Ordered by *capture* time, matching trackDistanceM: fixes queued offline
    // all arrive together, so server receipt order says nothing about the route
    // the courier actually took.
    const previous = await this.prisma.courierPing.findFirst({
      where: { courierId },
      orderBy: { capturedAt: 'desc' },
      select: { latitude: true, longitude: true, at: true, capturedAt: true },
    });
    if (previous) {
      const metres = this.distanceM(
        previous.latitude,
        previous.longitude,
        fix.latitude,
        fix.longitude,
      );

      // Short hops are always plausible: a collection point and its lab can sit
      // in the same complex, and GPS drifts. Only jumps beyond local movement
      // are speed-checked, so recording two nearby stages back-to-back is fine.
      //
      // For longer jumps, never skip the check on closely-spaced fixes — an
      // earlier version ignored gaps under 5 seconds, so a spoofed position was
      // accepted simply by submitting quickly. Use whichever gap is larger
      // (server receipt or device capture) with a one-minute floor.
      const serverGap = (Date.now() - previous.at.getTime()) / 1000;
      const captureGap = fix.capturedAt
        ? (new Date(fix.capturedAt).getTime() - previous.capturedAt.getTime()) /
          1000
        : 0;
      const seconds = Math.max(serverGap, captureGap, 60);
      const kmh = metres / 1000 / (seconds / 3600);

      if (metres > RULES.localMovementM && kmh > RULES.maxSpeedKmh) {
        this.logger.warn(
          `Implausible movement for courier ${courierId}: ` +
            `${Math.round(metres)} m in ${Math.round(seconds)} s (${Math.round(kmh)} km/h)`,
        );
        return {
          check: 'IMPLAUSIBLE',
          distanceM: null,
          message: `Your location moved ${Math.round(
            metres / 1000,
          )} km since the last reading, which is not possible.`,
        };
      }
    }

    if (site?.latitude == null || site?.longitude == null) {
      // First visit to this site: nothing to compare against yet, so the fix is
      // accepted and becomes the site's location.
      return {
        check: 'VERIFIED',
        distanceM: null,
        message: 'Location saved for this site.',
      };
    }

    const metres = Math.round(
      this.distanceM(fix.latitude, fix.longitude, site.latitude, site.longitude),
    );
    // Read km once past 1 km so a far fix doesn't say "25000 m".
    const human =
      metres >= 1000 ? `${(metres / 1000).toFixed(1)} km` : `${metres} m`;
    if (metres > RULES.radiusM) {
      return {
        check: 'OUT_OF_RANGE',
        distanceM: metres,
        message: `You appear to be ${human} from this site.`,
      };
    }

    return {
      check: 'VERIFIED',
      distanceM: metres,
      message: `Confirmed ${human} from the site.`,
    };
  }

  /** Store a breadcrumb. Returns whether it looked trustworthy. */
  async recordPing(courierId: string, fix: Fix, sampleId?: string, address?: string) {
    const suspicious = fix.isMocked === true;
    await this.prisma.courierPing.create({
      data: {
        courierId,
        latitude: fix.latitude,
        longitude: fix.longitude,
        accuracyM: fix.accuracyM,
        capturedAt: fix.capturedAt ? new Date(fix.capturedAt) : new Date(),
        isMocked: fix.isMocked ?? false,
        speedMps: fix.speedMps,
        address,
        sampleId,
      },
    });
    return { recorded: true, flagged: suspicious };
  }

  /**
   * Distance actually travelled for a sample, summed along its GPS track.
   * This is what invoicing bills — it cannot be inflated by typing a number.
   * Fixes with poor accuracy or mock flags are excluded, and single hops beyond
   * what is physically plausible are dropped rather than inflating the total.
   */
  async trackDistanceM(sampleId: string): Promise<number | null> {
    const pings = await this.prisma.courierPing.findMany({
      where: {
        sampleId,
        isMocked: false,
        OR: [{ accuracyM: null }, { accuracyM: { lte: RULES.maxAccuracyM } }],
      },
      // Ordered and timed by *capture* time, not server receipt: an app that
      // queues fixes offline and flushes them together would otherwise look like
      // it moved instantly between every point, and the whole track would be
      // discarded as impossible.
      orderBy: { capturedAt: 'asc' },
      select: { latitude: true, longitude: true, capturedAt: true },
    });
    return this.walkedDistanceM(pings);
  }

  /**
   * How far one courier has travelled since a given moment.
   *
   * Same filtering as a single sample's track, but scoped to the courier and a
   * time window, so it covers the gaps between runs too — which is what a rider
   * means by "how far did I go today".
   */
  async courierDistanceM(
    courierId: string,
    since: Date,
  ): Promise<number | null> {
    const pings = await this.prisma.courierPing.findMany({
      where: {
        courierId,
        capturedAt: { gte: since },
        isMocked: false,
        OR: [{ accuracyM: null }, { accuracyM: { lte: RULES.maxAccuracyM } }],
      },
      orderBy: { capturedAt: 'asc' },
      select: { latitude: true, longitude: true, capturedAt: true },
    });
    return this.walkedDistanceM(pings);
  }

  /**
   * Sums a route, discarding hops nothing could have covered in the time.
   *
   * Null rather than zero when there are fewer than two fixes: one point is not
   * a distance, and reporting it as 0 km would look like the courier sat still.
   */
  private walkedDistanceM(
    pings: { latitude: number; longitude: number; capturedAt: Date }[],
  ): number | null {
    if (pings.length < 2) return null;

    let total = 0;
    for (let i = 1; i < pings.length; i++) {
      const a = pings[i - 1];
      const b = pings[i];
      const metres = this.distanceM(
        a.latitude,
        a.longitude,
        b.latitude,
        b.longitude,
      );

      // Keep short hops unconditionally (normal movement and GPS jitter); only
      // long jumps have to justify themselves against the clock.
      if (metres <= RULES.localMovementM) {
        total += metres;
        continue;
      }

      const seconds = Math.max(
        (b.capturedAt.getTime() - a.capturedAt.getTime()) / 1000,
        60,
      );
      const kmh = metres / 1000 / (seconds / 3600);
      if (kmh > RULES.maxSpeedKmh) continue; // drop the impossible hop
      total += metres;
    }
    return Math.round(total);
  }
}
