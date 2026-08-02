import {
  BadRequestException,
  Body,
  ConflictException,
  Controller,
  Delete,
  Get,
  Param,
  ParseIntPipe,
  Patch,
  Post,
  Req,
  UseGuards,
} from '@nestjs/common';
import { IsString, MinLength } from 'class-validator';
import { JwtAuthGuard, Roles, RolesGuard } from '../auth/guards';
import { PrismaService } from '../prisma/prisma.service';

class NameDto {
  @IsString()
  @MinLength(1)
  name: string;
}

interface AuthedRequest {
  user: { id: string };
}

/** Specimen and test-type dropdowns from the "Add sample details" screen. */
@Controller('transport')
@UseGuards(JwtAuthGuard, RolesGuard)
@Roles('ADMIN', 'STAFF', 'COURIER') // couriers need these; admin-only routes are marked below
export class MastersController {
  constructor(private readonly prisma: PrismaService) {}

  private audit(actorId: string, action: string, id: number, name: string) {
    return this.prisma.auditLog.create({
      data: {
        actorId,
        action,
        entity: 'transport-master',
        entityId: String(id),
        detail: { name },
      },
    });
  }

  /**
   * Deleting a specimen or test type that samples already reference would either
   * fail on the foreign key or orphan historical records, so it is refused and
   * the caller is told how many samples are in the way.
   */
  private async assertUnused(
    kind: 'specimen' | 'testType',
    id: number,
    label: string,
  ) {
    const used = await this.prisma.sample.count({
      where: kind === 'specimen' ? { specimenId: id } : { testTypeId: id },
    });
    if (used > 0) {
      throw new ConflictException(
        `${label} is used by ${used} sample${used === 1 ? '' : 's'} and cannot be deleted. Rename it instead.`,
      );
    }
  }

  private async rename(
    kind: 'specimen' | 'testType',
    id: number,
    name: string,
    actorId: string,
  ) {
    if (!name) throw new BadRequestException('Name is required');

    const where = {
      name: { equals: name, mode: 'insensitive' as const },
      id: { not: id },
    };
    const clash =
      kind === 'specimen'
        ? await this.prisma.specimen.findFirst({ where })
        : await this.prisma.testType.findFirst({ where });
    if (clash) throw new BadRequestException(`"${name}" already exists`);

    const row =
      kind === 'specimen'
        ? await this.prisma.specimen.update({ where: { id }, data: { name } })
        : await this.prisma.testType.update({ where: { id }, data: { name } });
    await this.audit(actorId, `transport.${kind}.rename`, id, name);
    return row;
  }

  /* --------------------------------------------------------- specimens */

  @Get('specimens')
  async specimens() {
    return this.prisma.specimen.findMany({
      orderBy: { name: 'asc' },
      include: { _count: { select: { samples: true } } },
    });
  }

  @Post('specimens')
  @Roles('ADMIN')
  async addSpecimen(@Body() dto: NameDto, @Req() req: AuthedRequest) {
    const name = dto.name.trim();
    if (!name) throw new BadRequestException('Name is required');
    const row = await this.prisma.specimen.upsert({
      where: { name },
      update: {},
      create: { name },
    });
    await this.audit(req.user.id, 'transport.specimen.add', row.id, name);
    return row;
  }

  @Patch('specimens/:id')
  @Roles('ADMIN')
  renameSpecimen(
    @Param('id', ParseIntPipe) id: number,
    @Body() dto: NameDto,
    @Req() req: AuthedRequest,
  ) {
    return this.rename('specimen', id, dto.name.trim(), req.user.id);
  }

  @Delete('specimens/:id')
  @Roles('ADMIN')
  async removeSpecimen(
    @Param('id', ParseIntPipe) id: number,
    @Req() req: AuthedRequest,
  ) {
    await this.assertUnused('specimen', id, 'This specimen');
    const row = await this.prisma.specimen.delete({ where: { id } });
    await this.audit(req.user.id, 'transport.specimen.delete', id, row.name);
    return row;
  }

  /* -------------------------------------------------------- test types */

  @Get('test-types')
  testTypes() {
    return this.prisma.testType.findMany({
      orderBy: { name: 'asc' },
      include: { _count: { select: { samples: true } } },
    });
  }

  @Post('test-types')
  @Roles('ADMIN')
  async addTestType(@Body() dto: NameDto, @Req() req: AuthedRequest) {
    const name = dto.name.trim();
    if (!name) throw new BadRequestException('Name is required');
    const row = await this.prisma.testType.upsert({
      where: { name },
      update: {},
      create: { name },
    });
    await this.audit(req.user.id, 'transport.test-type.add', row.id, name);
    return row;
  }

  @Patch('test-types/:id')
  @Roles('ADMIN')
  renameTestType(
    @Param('id', ParseIntPipe) id: number,
    @Body() dto: NameDto,
    @Req() req: AuthedRequest,
  ) {
    return this.rename('testType', id, dto.name.trim(), req.user.id);
  }

  @Delete('test-types/:id')
  @Roles('ADMIN')
  async removeTestType(
    @Param('id', ParseIntPipe) id: number,
    @Req() req: AuthedRequest,
  ) {
    await this.assertUnused('testType', id, 'This test type');
    const row = await this.prisma.testType.delete({ where: { id } });
    await this.audit(req.user.id, 'transport.test-type.delete', id, row.name);
    return row;
  }
}
