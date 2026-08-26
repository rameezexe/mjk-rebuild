import {
  BadRequestException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service';
import type { Role } from '../../generated/prisma/enums';

const USER_SELECT = {
  id: true,
  name: true,
  email: true,
  photoUrl: true,
  role: true,
  isVerified: true,
  createdAt: true,
  passwordHash: true, // selected only so present() can strip it; never returned raw
  regions: { select: { region: { select: { id: true, name: true } } } },
  // Assigned programme geography (account metadata only — never gates visibility).
  tbDistricts: {
    select: {
      tbDistrict: {
        select: {
          id: true,
          name: true,
          city: { select: { id: true, name: true } },
        },
      },
    },
  },
} as const;

/** Strip the hash and flatten the geography join rows into plain lists. */
function present<
  T extends {
    passwordHash: string | null;
    regions: unknown[];
    tbDistricts: unknown[];
  },
>(user: T) {
  const { passwordHash: _passwordHash, regions, tbDistricts, ...rest } = user;
  return {
    ...rest,
    regions: (regions as { region: { id: number; name: string } }[]).map(
      (r) => r.region,
    ),
    tbDistricts: (
      tbDistricts as {
        tbDistrict: { id: number; name: string; city: { id: number; name: string } };
      }[]
    ).map((t) => t.tbDistrict),
  };
}

@Injectable()
export class UsersService {
  constructor(private readonly prisma: PrismaService) {}

  async findAll(filter?: { pending?: boolean }) {
    // Only accounts that have proven their email reach an admin — an unverified
    // registration is an incomplete signup, not something to approve.
    const users = await this.prisma.user.findMany({
      where: {
        emailVerified: true,
        ...(filter?.pending ? { isVerified: false } : {}),
      },
      select: USER_SELECT,
      orderBy: { name: 'asc' },
    });
    return users.map(present);
  }

  async findOne(id: string) {
    const user = await this.prisma.user.findUnique({
      where: { id },
      select: {
        ...USER_SELECT,
        _count: { select: { samples: true } },
      },
    });
    if (!user) throw new NotFoundException('User not found');
    return present(user);
  }

  /**
   * Approve or revoke an account. Approving REQUIRES at least one city+district
   * (passed as TbDistrict ids): the NGO assigns programme geography at approval
   * time, and a district always carries its city, so this can never be a
   * district with no city. Revoking leaves the assignment as-is.
   */
  async setVerified(
    id: string,
    isVerified: boolean,
    tbDistrictIds: number[] | undefined,
    actorId: string,
  ) {
    await this.ensureManageable(id);

    if (isVerified) {
      const ids = [...new Set(tbDistrictIds ?? [])];
      if (ids.length === 0) {
        throw new BadRequestException(
          'Assign at least one city and district before approving this user.',
        );
      }
      await this.assertDistrictsExist(ids);
      await this.prisma.$transaction([
        this.prisma.userTbDistrict.deleteMany({ where: { userId: id } }),
        this.prisma.userTbDistrict.createMany({
          data: ids.map((tbDistrictId) => ({ userId: id, tbDistrictId })),
        }),
        this.prisma.user.update({
          where: { id },
          data: { isVerified: true },
        }),
      ]);
      await this.audit(actorId, 'user.approve', id, { tbDistrictIds: ids });
    } else {
      await this.prisma.user.update({
        where: { id },
        data: { isVerified: false },
      });
      await this.audit(actorId, 'user.revoke', id);
    }
    return this.findOne(id);
  }

  async setRole(id: string, role: Role, actorId: string) {
    if (id === actorId && role !== 'ADMIN') {
      throw new BadRequestException('You cannot demote yourself');
    }
    await this.ensureManageable(id);
    const user = await this.prisma.user.update({
      where: { id },
      data: { role },
      select: USER_SELECT,
    });
    await this.audit(actorId, `user.role.${role.toLowerCase()}`, id);
    return present(user);
  }

  /** Replace a user's region assignments with the given region ids. */
  async setRegions(id: string, regionIds: number[], actorId: string) {
    await this.ensureManageable(id);
    const found = await this.prisma.region.count({
      where: { id: { in: regionIds } },
    });
    if (found !== new Set(regionIds).size) {
      throw new BadRequestException('One or more regions do not exist');
    }
    await this.prisma.$transaction([
      this.prisma.userRegion.deleteMany({ where: { userId: id } }),
      this.prisma.userRegion.createMany({
        data: regionIds.map((regionId) => ({ userId: id, regionId })),
      }),
    ]);
    await this.audit(actorId, 'user.regions.set', id, { regionIds });
    return this.findOne(id);
  }

  /**
   * Replace a user's assigned city+district geography. Used to edit an existing
   * user or to backfill accounts approved before this was captured. At least one
   * is required — the NGO's rule is every field user has a city+district.
   */
  async setDistricts(id: string, tbDistrictIds: number[], actorId: string) {
    await this.ensureManageable(id);
    const ids = [...new Set(tbDistrictIds)];
    if (ids.length === 0) {
      throw new BadRequestException(
        'Assign at least one city and district.',
      );
    }
    await this.assertDistrictsExist(ids);
    await this.prisma.$transaction([
      this.prisma.userTbDistrict.deleteMany({ where: { userId: id } }),
      this.prisma.userTbDistrict.createMany({
        data: ids.map((tbDistrictId) => ({ userId: id, tbDistrictId })),
      }),
    ]);
    await this.audit(actorId, 'user.districts.set', id, { tbDistrictIds: ids });
    return this.findOne(id);
  }

  async remove(id: string, actorId: string) {
    if (id === actorId) {
      throw new BadRequestException('You cannot delete yourself');
    }
    await this.ensureManageable(id);
    await this.prisma.user.delete({ where: { id } });
    await this.audit(actorId, 'user.delete', id);
    return { deleted: true };
  }

  /** Every id must resolve to a real TbDistrict, or the whole assignment fails. */
  private async assertDistrictsExist(ids: number[]) {
    const found = await this.prisma.tbDistrict.count({
      where: { id: { in: ids } },
    });
    if (found !== ids.length) {
      throw new BadRequestException('One or more districts do not exist');
    }
  }

  /** A DEVELOPER account is off-limits to the admin surface: it can only be
   *  changed or removed from the Dev Team console (or the server). This is what
   *  stops an admin from demoting the developer login and locking the console. */
  private async ensureManageable(id: string) {
    const user = await this.prisma.user.findUnique({
      where: { id },
      select: { role: true },
    });
    if (!user) throw new NotFoundException('User not found');
    if (user.role === 'DEVELOPER') {
      throw new ForbiddenException(
        'Developer accounts are managed from the Dev Team console, not here.',
      );
    }
  }

  private audit(
    actorId: string,
    action: string,
    entityId: string,
    detail?: object,
  ) {
    return this.prisma.auditLog.create({
      data: { actorId, action, entity: 'user', entityId, detail },
    });
  }
}
