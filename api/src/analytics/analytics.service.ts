import { Injectable } from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service';

@Injectable()
export class AnalyticsService {
  constructor(private readonly prisma: PrismaService) {}

  /** Headline counters for the dashboard. */
  async summary() {
    const since = new Date();
    since.setDate(since.getDate() - 30);

    const [
      patients,
      documents,
      facilities,
      visits,
      users,
      pendingUsers,
      openTasks,
      recentDocuments,
      recentVisits,
    ] = await Promise.all([
      this.prisma.patient.count(),
      this.prisma.document.count(),
      this.prisma.facility.count(),
      this.prisma.visit.count(),
      this.prisma.user.count({ where: { isVerified: true } }),
      this.prisma.user.count({ where: { isVerified: false } }),
      this.prisma.task.count({ where: { isDone: false } }),
      this.prisma.document.count({ where: { createdAt: { gte: since } } }),
      this.prisma.visit.count({ where: { visitedAt: { gte: since } } }),
    ]);

    return {
      patients,
      documents,
      facilities,
      visits,
      users,
      pendingUsers,
      openTasks,
      last30Days: { documents: recentDocuments, visits: recentVisits },
    };
  }

  /** Patient breakdowns — the old Analysis screen's bar charts. */
  async patientBreakdown() {
    const [byDistrict, byStatus, byPatientStatus] = await Promise.all([
      this.prisma.patient.groupBy({
        by: ['district'],
        _count: { _all: true },
        orderBy: { _count: { district: 'desc' } },
      }),
      this.prisma.patient.groupBy({
        by: ['status'],
        _count: { _all: true },
      }),
      this.prisma.patient.groupBy({
        by: ['patientStatus'],
        _count: { _all: true },
      }),
    ]);

    const shape = (rows: Record<string, unknown>[], key: string) =>
      rows.map((r) => ({
        label: (r[key] as string) ?? 'Unspecified',
        count: (r._count as { _all: number })._all,
      }));

    return {
      byDistrict: shape(byDistrict, 'district'),
      byStatus: shape(byStatus, 'status'),
      byPatientStatus: shape(byPatientStatus, 'patientStatus'),
    };
  }

  /**
   * The Nikshay follow-up columns are free-text statuses; the actionable signal is
   * simply whether each has been updated. "Not Updated" is the pending marker.
   */
  async followUpGaps() {
    const fields = ['dbt', 'dm', 'hiv', 'udst', 'contactTracing'] as const;
    const total = await this.prisma.patient.count();

    const pending = await Promise.all(
      fields.map((field) =>
        this.prisma.patient.count({
          where: { [field]: { contains: 'Not Updated', mode: 'insensitive' } },
        }),
      ),
    );

    return {
      total,
      gaps: fields.map((field, i) => ({
        field,
        pending: pending[i],
        done: total - pending[i],
      })),
    };
  }

  /** Upload activity per staff member and per region, for the given window. */
  async uploadActivity(days = 30) {
    const since = new Date();
    since.setDate(since.getDate() - days);

    const [byUploader, byRegion, byType] = await Promise.all([
      this.prisma.document.groupBy({
        by: ['uploaderId'],
        where: { createdAt: { gte: since } },
        _count: { _all: true },
      }),
      this.prisma.document.groupBy({
        by: ['regionId'],
        where: { createdAt: { gte: since } },
        _count: { _all: true },
      }),
      this.prisma.document.groupBy({
        by: ['fileType'],
        where: { createdAt: { gte: since } },
        _count: { _all: true },
      }),
    ]);

    const [users, regions] = await Promise.all([
      this.prisma.user.findMany({ select: { id: true, name: true } }),
      this.prisma.region.findMany({ select: { id: true, name: true } }),
    ]);
    const userName = new Map(users.map((u) => [u.id, u.name]));
    const regionName = new Map(regions.map((r) => [r.id, r.name]));

    return {
      days,
      byUploader: byUploader.map((r) => ({
        label: r.uploaderId ? (userName.get(r.uploaderId) ?? 'Unknown') : 'Unknown',
        count: r._count._all,
      })),
      byRegion: byRegion.map((r) => ({
        label: r.regionId ? (regionName.get(r.regionId) ?? 'Unknown') : 'Unassigned',
        count: r._count._all,
      })),
      byFileType: byType.map((r) => ({
        label: r.fileType,
        count: r._count._all,
      })),
    };
  }

  /** Daily counts for trend lines. Grouped in SQL so empty days stay cheap. */
  async timeline(days = 30) {
    const since = new Date();
    since.setDate(since.getDate() - days);

    const documents = await this.prisma.$queryRaw<
      { day: Date; count: bigint }[]
    >`SELECT date_trunc('day', "createdAt") AS day, COUNT(*) AS count
      FROM "Document" WHERE "createdAt" >= ${since}
      GROUP BY 1 ORDER BY 1`;

    const visits = await this.prisma.$queryRaw<{ day: Date; count: bigint }[]>`
      SELECT date_trunc('day', "visitedAt") AS day, COUNT(*) AS count
      FROM "Visit" WHERE "visitedAt" >= ${since}
      GROUP BY 1 ORDER BY 1`;

    const toSeries = (rows: { day: Date; count: bigint }[]) =>
      rows.map((r) => ({
        date: r.day.toISOString().slice(0, 10),
        count: Number(r.count),
      }));

    return { days, documents: toSeries(documents), visits: toSeries(visits) };
  }
}
