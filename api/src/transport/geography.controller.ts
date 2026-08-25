import {
  BadRequestException,
  Body,
  ConflictException,
  Controller,
  Delete,
  Get,
  NotFoundException,
  Param,
  ParseIntPipe,
  Patch,
  Post,
  Req,
  UseGuards,
} from '@nestjs/common';
import {
  ArrayMaxSize,
  IsArray,
  IsLatitude,
  IsLongitude,
  IsOptional,
  IsString,
  MinLength,
  ValidateNested,
} from 'class-validator';
import { Type } from 'class-transformer';
import { JwtAuthGuard, Roles, RolesGuard } from '../auth/guards';
import { PrismaService } from '../prisma/prisma.service';

class NameDto {
  @IsString()
  @MinLength(1)
  name: string;
}

class LabDto {
  @IsString()
  @MinLength(1)
  name: string;

  @IsOptional()
  @IsString()
  address?: string;

  @IsLatitude()
  latitude: number;

  @IsLongitude()
  longitude: number;
}

class LabUpdateDto {
  @IsOptional()
  @IsString()
  @MinLength(1)
  name?: string;

  @IsOptional()
  @IsString()
  address?: string;

  @IsOptional()
  @IsLatitude()
  latitude?: number;

  @IsOptional()
  @IsLongitude()
  longitude?: number;
}

class LabImportRowDto {
  @IsString()
  @MinLength(1)
  name: string;

  @IsString()
  @MinLength(1)
  city: string;

  @IsLatitude()
  latitude: number;

  @IsLongitude()
  longitude: number;

  @IsOptional()
  @IsString()
  address?: string;
}

class LabImportDto {
  @IsArray()
  @ArrayMaxSize(2000)
  @ValidateNested({ each: true })
  @Type(() => LabImportRowDto)
  rows: LabImportRowDto[];
}

interface AuthedRequest {
  user: { id: string };
}

/**
 * Admin management of the programme's geography: cities and the TB districts
 * under them. This is the same list the courier app reads through
 * `/transport/programme-geography`, so a district added here shows up in the
 * app's dropdowns with no seed script.
 */
@Controller('transport/geography')
@UseGuards(JwtAuthGuard, RolesGuard)
@Roles('ADMIN')
export class GeographyController {
  constructor(private readonly prisma: PrismaService) {}

  private audit(actorId: string, action: string, id: number, name: string) {
    return this.prisma.auditLog.create({
      data: {
        actorId,
        action,
        entity: 'geography',
        entityId: String(id),
        detail: { name },
      },
    });
  }

  /** Cities, each with its districts and IRL labs, ordered by name. */
  @Get('cities')
  cities() {
    return this.prisma.programmeCity.findMany({
      orderBy: { name: 'asc' },
      include: {
        districts: {
          orderBy: { name: 'asc' },
          select: { id: true, name: true },
        },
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

  @Post('cities')
  async addCity(@Body() dto: NameDto, @Req() req: AuthedRequest) {
    const name = dto.name.trim();
    if (!name) throw new BadRequestException('Name is required');
    const clash = await this.prisma.programmeCity.findFirst({
      where: { name: { equals: name, mode: 'insensitive' } },
    });
    if (clash) throw new ConflictException(`"${name}" already exists`);

    const city = await this.prisma.programmeCity.create({ data: { name } });
    await this.audit(req.user.id, 'geography.city.add', city.id, name);
    return city;
  }

  @Delete('cities/:id')
  async removeCity(
    @Param('id', ParseIntPipe) id: number,
    @Req() req: AuthedRequest,
  ) {
    const city = await this.prisma.programmeCity.findUnique({
      where: { id },
      include: { labs: { select: { id: true } } },
    });
    if (!city) throw new NotFoundException('City not found');

    // Deleting a city cascades to its districts and labs. Refuse if any of its
    // labs are already on a sample, so history is never cut loose.
    if (city.labs.length) {
      const used = await this.prisma.sample.count({
        where: { irlLabId: { in: city.labs.map((l) => l.id) } },
      });
      if (used > 0) {
        throw new ConflictException(
          `${city.name} has a lab used by ${used} sample${used === 1 ? '' : 's'} and cannot be deleted.`,
        );
      }
    }

    await this.prisma.programmeCity.delete({ where: { id } });
    await this.audit(req.user.id, 'geography.city.delete', id, city.name);
    return { deleted: true };
  }

  @Post('cities/:id/districts')
  async addDistrict(
    @Param('id', ParseIntPipe) cityId: number,
    @Body() dto: NameDto,
    @Req() req: AuthedRequest,
  ) {
    const name = dto.name.trim();
    if (!name) throw new BadRequestException('Name is required');

    const city = await this.prisma.programmeCity.findUnique({
      where: { id: cityId },
    });
    if (!city) throw new NotFoundException('City not found');

    const clash = await this.prisma.tbDistrict.findFirst({
      where: { cityId, name: { equals: name, mode: 'insensitive' } },
    });
    if (clash) {
      throw new ConflictException(`"${name}" already exists in ${city.name}`);
    }

    const district = await this.prisma.tbDistrict.create({
      data: { cityId, name },
    });
    await this.audit(req.user.id, 'geography.district.add', district.id, name);
    return district;
  }

  @Delete('districts/:id')
  async removeDistrict(
    @Param('id', ParseIntPipe) id: number,
    @Req() req: AuthedRequest,
  ) {
    const district = await this.prisma.tbDistrict.findUnique({ where: { id } });
    if (!district) throw new NotFoundException('District not found');

    // Samples record their district as free text, not a foreign key, so removing
    // the master entry never orphans a sample — it only trims the dropdown.
    await this.prisma.tbDistrict.delete({ where: { id } });
    await this.audit(req.user.id, 'geography.district.delete', id, district.name);
    return { deleted: true };
  }

  /* ----------------------------------------------------------- IRL labs */

  @Post('cities/:id/labs')
  async addLab(
    @Param('id', ParseIntPipe) cityId: number,
    @Body() dto: LabDto,
    @Req() req: AuthedRequest,
  ) {
    const name = dto.name.trim();
    const city = await this.prisma.programmeCity.findUnique({
      where: { id: cityId },
    });
    if (!city) throw new NotFoundException('City not found');

    const clash = await this.prisma.irlLab.findFirst({
      where: { cityId, name: { equals: name, mode: 'insensitive' } },
    });
    if (clash) {
      throw new ConflictException(`"${name}" already exists in ${city.name}`);
    }

    const lab = await this.prisma.irlLab.create({
      data: {
        cityId,
        name,
        address: dto.address?.trim() || null,
        latitude: dto.latitude,
        longitude: dto.longitude,
      },
    });
    await this.audit(req.user.id, 'geography.lab.add', lab.id, name);
    return lab;
  }

  /**
   * Bulk-add labs from a CSV the admin uploaded (parsed client-side into rows).
   * Cities are matched by name and created if missing; a lab whose name already
   * exists in its city is skipped rather than duplicated.
   */
  @Post('labs/import')
  async importLabs(@Body() dto: LabImportDto, @Req() req: AuthedRequest) {
    let added = 0;
    let skipped = 0;
    const cityCache = new Map<string, number>();

    for (const row of dto.rows) {
      const cityName = row.city.trim();
      const key = cityName.toLowerCase();
      let cityId = cityCache.get(key);
      if (cityId === undefined) {
        const existing = await this.prisma.programmeCity.findFirst({
          where: { name: { equals: cityName, mode: 'insensitive' } },
        });
        const city =
          existing ??
          (await this.prisma.programmeCity.create({ data: { name: cityName } }));
        cityId = city.id;
        cityCache.set(key, cityId);
      }

      const name = row.name.trim();
      const clash = await this.prisma.irlLab.findFirst({
        where: { cityId, name: { equals: name, mode: 'insensitive' } },
      });
      if (clash) {
        skipped += 1;
        continue;
      }

      await this.prisma.irlLab.create({
        data: {
          cityId,
          name,
          address: row.address?.trim() || null,
          latitude: row.latitude,
          longitude: row.longitude,
        },
      });
      added += 1;
    }

    await this.audit(req.user.id, 'geography.lab.import', added, `${added} labs`);
    return { added, skipped };
  }

  @Patch('labs/:id')
  async updateLab(
    @Param('id', ParseIntPipe) id: number,
    @Body() dto: LabUpdateDto,
    @Req() req: AuthedRequest,
  ) {
    const lab = await this.prisma.irlLab.findUnique({ where: { id } });
    if (!lab) throw new NotFoundException('Lab not found');

    if (dto.name && dto.name.trim() !== lab.name) {
      const clash = await this.prisma.irlLab.findFirst({
        where: {
          cityId: lab.cityId,
          name: { equals: dto.name.trim(), mode: 'insensitive' },
          id: { not: id },
        },
      });
      if (clash) throw new ConflictException(`"${dto.name.trim()}" already exists`);
    }

    const updated = await this.prisma.irlLab.update({
      where: { id },
      data: {
        ...(dto.name !== undefined ? { name: dto.name.trim() } : {}),
        ...(dto.address !== undefined
          ? { address: dto.address.trim() || null }
          : {}),
        ...(dto.latitude !== undefined ? { latitude: dto.latitude } : {}),
        ...(dto.longitude !== undefined ? { longitude: dto.longitude } : {}),
      },
    });
    await this.audit(req.user.id, 'geography.lab.update', id, updated.name);
    return updated;
  }

  @Delete('labs/:id')
  async removeLab(
    @Param('id', ParseIntPipe) id: number,
    @Req() req: AuthedRequest,
  ) {
    const lab = await this.prisma.irlLab.findUnique({ where: { id } });
    if (!lab) throw new NotFoundException('Lab not found');

    const used = await this.prisma.sample.count({ where: { irlLabId: id } });
    if (used > 0) {
      throw new ConflictException(
        `${lab.name} is on ${used} sample${used === 1 ? '' : 's'} and cannot be deleted.`,
      );
    }

    await this.prisma.irlLab.delete({ where: { id } });
    await this.audit(req.user.id, 'geography.lab.delete', id, lab.name);
    return { deleted: true };
  }
}
