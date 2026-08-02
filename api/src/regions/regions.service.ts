import {
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service';

/**
 * Damerau-Levenshtein: like Levenshtein but counts a swap of two adjacent
 * characters as a single edit. That is exactly the "Goregoan"/"GOREGAON" case —
 * plain Levenshtein scores it 2 and prefix matching misses it entirely.
 */
function editDistance(a: string, b: string): number {
  const d: number[][] = Array.from({ length: a.length + 1 }, (_, i) =>
    Array.from({ length: b.length + 1 }, (_, j) =>
      i === 0 ? j : j === 0 ? i : 0,
    ),
  );

  for (let i = 1; i <= a.length; i++) {
    for (let j = 1; j <= b.length; j++) {
      const cost = a[i - 1] === b[j - 1] ? 0 : 1;
      d[i][j] = Math.min(
        d[i - 1][j] + 1,
        d[i][j - 1] + 1,
        d[i - 1][j - 1] + cost,
      );
      if (i > 1 && j > 1 && a[i - 1] === b[j - 2] && a[i - 2] === b[j - 1]) {
        d[i][j] = Math.min(d[i][j], d[i - 2][j - 2] + 1); // transposition
      }
    }
  }
  return d[a.length][b.length];
}

@Injectable()
export class RegionsService {
  constructor(private readonly prisma: PrismaService) {}

  findAll() {
    return this.prisma.region.findMany({
      orderBy: { name: 'asc' },
      include: {
        emails: true,
        districts: { select: { id: true, district: true } },
        _count: { select: { users: true, documents: true } },
      },
    });
  }

  /**
   * Districts present on patients that no region claims. Staff can never see
   * these patients, so admins need them surfaced rather than silently hidden.
   */
  async unmappedDistricts() {
    const [used, mapped] = await Promise.all([
      this.prisma.patient.findMany({
        distinct: ['district'],
        where: { district: { not: null } },
        select: { district: true },
        orderBy: { district: 'asc' },
      }),
      this.prisma.regionDistrict.findMany({ select: { district: true } }),
    ]);
    const claimed = new Set(mapped.map((m) => m.district));
    return used
      .map((u) => u.district as string)
      .filter((d) => !claimed.has(d));
  }

  async addDistrict(regionId: number, district: string) {
    await this.ensureExists(regionId);
    const existing = await this.prisma.regionDistrict.findUnique({
      where: { district },
      include: { region: { select: { name: true } } },
    });
    if (existing) {
      throw new ConflictException(
        `District already assigned to ${existing.region.name}`,
      );
    }
    return this.prisma.regionDistrict.create({
      data: { regionId, district },
    });
  }

  async removeDistrict(regionId: number, id: number) {
    const row = await this.prisma.regionDistrict.findFirst({
      where: { id, regionId },
    });
    if (!row) throw new NotFoundException('District mapping not found');
    await this.prisma.regionDistrict.delete({ where: { id } });
    return { deleted: true };
  }

  /**
   * Seed mappings by comparing names ignoring case, spaces and punctuation
   * (Goregoan/GOREGAON, Grant-Road/GRANT ROAD). Only fills gaps — never
   * reassigns a district an admin has already mapped by hand.
   */
  async autoMapDistricts() {
    const norm = (v: string) => v.toLowerCase().replace(/[^a-z0-9]/g, '');
    const [regions, unmapped] = await Promise.all([
      this.prisma.region.findMany({
        select: { id: true, name: true, _count: { select: { users: true } } },
      }),
      this.unmappedDistricts(),
    ]);
    const staffCount = (regionId: number) =>
      regions.find((r) => r.id === regionId)?._count.users ?? 0;

    const created: { district: string; region: string }[] = [];
    for (const district of unmapped) {
      const b = norm(district);

      // Exact match always wins. Otherwise take the LONGEST prefix match: real
      // data contains truncated duplicates ("Goreg" alongside "Goregoan",
      // "Dad" alongside "Dadar"), and picking arbitrarily hands a district to a
      // near-empty region while the real one — with dozens of staff — sees
      // nothing. Longest match is the most specific, so it is the safe choice.
      const exact = regions.find((r) => norm(r.name) === b);

      // Prefix match, longest first. Then a near-miss pass: region names are
      // hand-typed and contain transpositions ("Goregoan" for GOREGAON), which
      // no prefix rule can catch. Damerau-Levenshtein ≤ 2 does, and staff count
      // breaks ties so a well-used region wins over a stray typo entry.
      const prefix = regions
        .filter((r) => b.startsWith(norm(r.name)))
        .sort((x, y) => norm(y.name).length - norm(x.name).length)[0];

      const fuzzy = regions
        .map((r) => ({ r, d: editDistance(b, norm(r.name)) }))
        .filter(({ d, r }) => d <= 2 && Math.abs(norm(r.name).length - b.length) <= 2)
        .sort(
          (x, y) => x.d - y.d || staffCount(y.r.id) - staffCount(x.r.id),
        )[0]?.r;

      const match = exact ?? fuzzy ?? prefix;
      if (!match) continue;
      await this.prisma.regionDistrict.create({
        data: { regionId: match.id, district },
      });
      created.push({ district, region: match.name });
    }

    return {
      created,
      stillUnmapped: await this.unmappedDistricts(),
      review: await this.reviewSuspiciousMappings(created),
    };
  }

  /**
   * The live data contains truncated and misspelled duplicates — "Goreg" beside
   * "Goregoan", "Dad" beside "Dadar". Name matching cannot tell which one a
   * district belongs to, and guessing wrong silently locks dozens of staff out
   * of their own patients. So where a mapping went to a near-empty region while
   * a similarly-named one is well staffed, say so and let an admin decide.
   */
  private async reviewSuspiciousMappings(
    created: { district: string; region: string }[],
  ) {
    if (!created.length) return [];

    const norm = (v: string) => v.toLowerCase().replace(/[^a-z0-9]/g, '');
    const regions = await this.prisma.region.findMany({
      select: { name: true, _count: { select: { users: true } } },
    });
    const staffOf = new Map(regions.map((r) => [r.name, r._count.users]));

    const review: {
      district: string;
      mappedTo: string;
      mappedToStaff: number;
      similar: { name: string; staff: number }[];
    }[] = [];

    for (const c of created) {
      const mappedStaff = staffOf.get(c.region) ?? 0;
      const stem = norm(c.region).slice(0, 5);
      const similar = regions
        .filter(
          (r) =>
            r.name !== c.region &&
            stem.length >= 3 &&
            norm(r.name).startsWith(stem) &&
            r._count.users > mappedStaff,
        )
        .map((r) => ({ name: r.name, staff: r._count.users }));

      if (similar.length) {
        review.push({
          district: c.district,
          mappedTo: c.region,
          mappedToStaff: mappedStaff,
          similar,
        });
      }
    }
    return review;
  }

  async create(name: string) {
    const existing = await this.prisma.region.findUnique({ where: { name } });
    if (existing) throw new ConflictException('Region already exists');
    return this.prisma.region.create({ data: { name } });
  }

  async rename(id: number, name: string) {
    await this.ensureExists(id);
    return this.prisma.region.update({ where: { id }, data: { name } });
  }

  async remove(id: number) {
    await this.ensureExists(id);
    await this.prisma.region.delete({ where: { id } });
    return { deleted: true };
  }

  async addEmail(regionId: number, email: string) {
    await this.ensureExists(regionId);
    return this.prisma.regionEmail.upsert({
      where: { regionId_email: { regionId, email } },
      update: {},
      create: { regionId, email },
    });
  }

  async removeEmail(regionId: number, emailId: number) {
    const row = await this.prisma.regionEmail.findFirst({
      where: { id: emailId, regionId },
    });
    if (!row) throw new NotFoundException('Email not found for region');
    await this.prisma.regionEmail.delete({ where: { id: emailId } });
    return { deleted: true };
  }

  private async ensureExists(id: number) {
    const region = await this.prisma.region.findUnique({ where: { id } });
    if (!region) throw new NotFoundException('Region not found');
  }
}
