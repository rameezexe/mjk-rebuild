import {
  Body,
  Controller,
  Delete,
  Get,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
  Put,
  Query,
  Req,
  UseGuards,
} from '@nestjs/common';
import { IsArray, IsBoolean, IsIn, IsInt } from 'class-validator';
import { JwtAuthGuard, Roles, RolesGuard } from '../auth/guards';
import type { Role } from '../../generated/prisma/enums';
import { UsersService } from './users.service';

class SetVerifiedDto {
  @IsBoolean()
  isVerified: boolean;
}

class SetRoleDto {
  @IsIn(['ADMIN', 'STAFF', 'COURIER'])
  role: Role;
}

class SetRegionsDto {
  @IsArray()
  @IsInt({ each: true })
  regionIds: number[];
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
    return this.users.setVerified(id, dto.isVerified, req.user.id);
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

  @Post(':id/claim-link')
  claimLink(@Param('id', ParseUUIDPipe) id: string, @Req() req: AuthedRequest) {
    return this.users.createClaimLink(id, req.user.id);
  }

  @Delete(':id')
  remove(@Param('id', ParseUUIDPipe) id: string, @Req() req: AuthedRequest) {
    return this.users.remove(id, req.user.id);
  }
}
