import { ForbiddenException, Injectable } from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service';
import type { Actor } from '../documents/documents.service';

/**
 * Single source of truth for "which patients may this user see?".
 *
 * Admins see everything. Staff see only patients whose district is mapped to one
 * of their assigned regions (see RegionDistrict). Staff with no mapped districts
 * see nothing — failing closed is the only safe default for patient records.
 */
@Injectable()
export class ScopeService {
  constructor(private readonly prisma: PrismaService) {}

  /** null = unrestricted (admin). Otherwise the exact district values allowed. */
  async allowedDistricts(actor: Actor): Promise<string[] | null> {
    if (actor.role === 'ADMIN') return null;

    const rows = await this.prisma.regionDistrict.findMany({
      where: { region: { users: { some: { userId: actor.id } } } },
      select: { district: true },
    });
    return rows.map((r) => r.district);
  }

  /** Prisma `where` fragment restricting a Patient query to the actor's scope. */
  async patientWhere(actor: Actor): Promise<{ district?: { in: string[] } }> {
    const districts = await this.allowedDistricts(actor);
    if (districts === null) return {};
    return { district: { in: districts } };
  }

  async assertCanAccessPatient(actor: Actor, district: string | null) {
    const districts = await this.allowedDistricts(actor);
    if (districts === null) return;
    if (!district || !districts.includes(district)) {
      throw new ForbiddenException(
        'This patient is outside the districts assigned to you',
      );
    }
  }
}
