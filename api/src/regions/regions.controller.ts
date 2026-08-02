import {
  Body,
  Controller,
  Delete,
  Get,
  Param,
  ParseIntPipe,
  Patch,
  Post,
  UseGuards,
} from '@nestjs/common';
import { IsEmail, IsString, MinLength } from 'class-validator';
import { JwtAuthGuard, Roles, RolesGuard } from '../auth/guards';
import { RegionsService } from './regions.service';

class RegionDto {
  @IsString()
  @MinLength(2)
  name: string;
}

class RegionEmailDto {
  @IsEmail()
  email: string;
}

class RegionDistrictDto {
  @IsString()
  @MinLength(1)
  district: string;
}

@Controller('regions')
@UseGuards(JwtAuthGuard, RolesGuard)
@Roles('ADMIN', 'STAFF') // couriers use the Transport app only — no patient access
export class RegionsController {
  constructor(private readonly regions: RegionsService) {}

  @Get()
  findAll() {
    return this.regions.findAll();
  }

  @Get('unmapped-districts')
  @Roles('ADMIN')
  unmapped() {
    return this.regions.unmappedDistricts();
  }

  @Post('auto-map-districts')
  @Roles('ADMIN')
  autoMap() {
    return this.regions.autoMapDistricts();
  }

  @Post(':id/districts')
  @Roles('ADMIN')
  addDistrict(
    @Param('id', ParseIntPipe) id: number,
    @Body() dto: RegionDistrictDto,
  ) {
    return this.regions.addDistrict(id, dto.district);
  }

  @Delete(':id/districts/:districtId')
  @Roles('ADMIN')
  removeDistrict(
    @Param('id', ParseIntPipe) id: number,
    @Param('districtId', ParseIntPipe) districtId: number,
  ) {
    return this.regions.removeDistrict(id, districtId);
  }

  @Post()
  @Roles('ADMIN')
  create(@Body() dto: RegionDto) {
    return this.regions.create(dto.name);
  }

  @Patch(':id')
  @Roles('ADMIN')
  rename(@Param('id', ParseIntPipe) id: number, @Body() dto: RegionDto) {
    return this.regions.rename(id, dto.name);
  }

  @Delete(':id')
  @Roles('ADMIN')
  remove(@Param('id', ParseIntPipe) id: number) {
    return this.regions.remove(id);
  }

  @Post(':id/emails')
  @Roles('ADMIN')
  addEmail(
    @Param('id', ParseIntPipe) id: number,
    @Body() dto: RegionEmailDto,
  ) {
    return this.regions.addEmail(id, dto.email);
  }

  @Delete(':id/emails/:emailId')
  @Roles('ADMIN')
  removeEmail(
    @Param('id', ParseIntPipe) id: number,
    @Param('emailId', ParseIntPipe) emailId: number,
  ) {
    return this.regions.removeEmail(id, emailId);
  }
}
