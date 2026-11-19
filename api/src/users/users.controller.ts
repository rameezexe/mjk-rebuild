import {
  Body,
  Controller,
  Delete,
  Get,
  Param,
  ParseUUIDPipe,
  Patch,
  Put,
  Query,
  Req,
  UseGuards,
} from '@nestjs/common';
import { IsArray, IsBoolean, IsIn, IsInt, IsOptional } from 'class-validator';
import { JwtAuthGuard, Roles, RolesGuard } from '../auth/guards';
import type { Role } from '../../generated/prisma/enums';
import { UsersService } from './users.service';

class SetVerifiedDto {
  @IsBoolean()
  isVerified: boolean;

  // Required (non-empty) by the service when approving; optional on revoke.
  @IsOptional()
  @IsArray()
  @IsInt({ each: true })
  tbDistrictIds?: number[];
}

class SetRoleDto {
  @IsIn(['ADMIN', 'STAFF', 'COURIER', 'VIEWER'])
  role: Role;
}

class SetRegionsDto {
  @IsArray()
  @IsInt({ each: true })
  regionIds: number[];
}

class SetDistrictsDto {
  @IsArray()
  @IsInt({ each: true })
  tbDistrictIds: number[];
}

interface AuthedRequest {
  user: { id: string };
}

@Controller('users')
@UseGuards(JwtAuthGuard, RolesGuard)
@Roles('ADMIN')
export class UsersController {
  constructor(private readonly users: UsersService) {}

  @Get()
  findAll(@Query('pending') pending?: string) {
    return this.users.findAll({ pending: pending === 'true' });
  }

  @Get(':id')
  findOne(@Param('id', ParseUUIDPipe) id: string) {
    return this.users.findOne(id);
  }

  @Patch(':id/verify')
  setVerified(
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: SetVerifiedDto,
    @Req() req: AuthedRequest,
  ) {
    return this.users.setVerified(
      id,
      dto.isVerified,
      dto.tbDistrictIds,
      req.user.id,
    );
  }

  @Patch(':id/role')
  setRole(
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: SetRoleDto,
    @Req() req: AuthedRequest,
  ) {
    return this.users.setRole(id, dto.role, req.user.id);
  }

  @Put(':id/regions')
  setRegions(
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: SetRegionsDto,
    @Req() req: AuthedRequest,
  ) {
    return this.users.setRegions(id, dto.regionIds, req.user.id);
  }

  @Put(':id/districts')
  setDistricts(
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: SetDistrictsDto,
    @Req() req: AuthedRequest,
  ) {
    return this.users.setDistricts(id, dto.tbDistrictIds, req.user.id);
  }

  @Delete(':id')
  remove(@Param('id', ParseUUIDPipe) id: string, @Req() req: AuthedRequest) {
    return this.users.remove(id, req.user.id);
  }
}
