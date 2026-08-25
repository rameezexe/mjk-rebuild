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
} as const;

/** Strip the hash and expose only whether one exists. */
function present<T extends { passwordHash: string | null; regions: unknown[] }>(
  user: T,
) {
  const { passwordHash: _passwordHash, regions, ...rest } = user;
  return {
    ...rest,
    regions: (regions as { region: { id: number; name: string } }[]).map(
      (r) => r.region,
    ),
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

  async setVerified(id: string, isVerified: boolean, actorId: string) {
    await this.ensureManageable(id);
    const user = await this.prisma.user.update({
      where: { id },
      data: { isVerified },
      select: USER_SELECT,
    });
    await this.audit(actorId, isVerified ? 'user.approve' : 'user.revoke', id);
    return present(user);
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

  async remove(id: string, actorId: string) {
    if (id === actorId) {
      throw new BadRequestException('You cannot delete yourself');
    }
    await this.ensureManageable(id);
    await this.prisma.user.delete({ where: { id } });
    await this.audit(actorId, 'user.delete', id);
    return { deleted: true };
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
