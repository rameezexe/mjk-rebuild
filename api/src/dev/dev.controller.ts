import {
  Body,
  Controller,
  Delete,
  Get,
  Param,
  ParseEnumPipe,
  ParseIntPipe,
  ParseUUIDPipe,
  Patch,
  Post,
  Put,
  Query,
  Req,
  UploadedFile,
  UseGuards,
  UseInterceptors,
} from '@nestjs/common';
import { FileInterceptor } from '@nestjs/platform-express';
import {
  IsArray,
  IsBoolean,
  IsDateString,
  IsIn,
  IsInt,
  IsNumber,
  IsOptional,
  IsString,
} from 'class-validator';
import { JwtAuthGuard, Roles, RolesGuard } from '../auth/guards';
import type { Role, SampleStage } from '../../generated/prisma/enums';
import { DevService, type DevPhotoSlot } from './dev.service';

// Plain value maps so ParseEnumPipe can validate the :stage and :slot params.
// Only the two stages the flow actually uses. The report stages exist in the
// enum for legacy reasons but are never recorded, so the console cannot create them.
const STAGE_VALUES = {
  COLLECT_FROM_POINT: 'COLLECT_FROM_POINT',
  SUBMIT_TO_LAB: 'SUBMIT_TO_LAB',
} as const;
const SLOT_VALUES = {
  box: 'box',
  sample: 'sample',
  signature: 'signature',
  form: 'form',
  annexure: 'annexure',
} as const;

/**
 * Ground-truth edit of a sample. Every field is optional: the console sends only
 * what changed, and the service writes only the keys that are present. Nothing
 * here can touch id, qrCode, courierId or invoice markers — those are not in the
 * DTO at all, so they cannot be smuggled through.
 */
export class UpdateSampleDto {
  @IsOptional()
  @IsIn(['COLLECTED', 'AT_LAB', 'REPORT_COLLECTED', 'COMPLETED'])
  status?: string;

  @IsOptional() @IsString() patientName?: string;
  @IsOptional() @IsString() nikshayId?: string;
  @IsOptional() @IsString() projectId?: string;

  @IsOptional() @IsIn(['PRIVATE', 'PUBLIC']) patientType?: string;
  @IsOptional() @IsIn(['DIAGNOSIS', 'TREATMENT']) testFor?: string;
  @IsOptional() @IsIn(['MALE', 'FEMALE', 'OTHER']) sex?: string;

  @IsOptional() @IsInt() ageYears?: number;
  @IsOptional() @IsInt() ageMonths?: number;
  @IsOptional() @IsInt() sampleCount?: number;

  @IsOptional() @IsString() city?: string;
  @IsOptional() @IsString() tbDistrict?: string;
  @IsOptional() @IsString() district?: string;
  @IsOptional() @IsString() treatmentUnit?: string;

  @IsOptional() @IsArray() @IsString({ each: true }) specimenKinds?: string[];
  @IsOptional() @IsString() specimenOther?: string;

  @IsOptional() @IsIn(['HOUSE', 'HOSPITAL']) pickupKind?: string;
  @IsOptional() @IsString() pickupName?: string;

  @IsOptional() @IsString() fatherName?: string;
  @IsOptional() @IsString() fatherMobile?: string;
  @IsOptional() @IsString() motherName?: string;
  @IsOptional() @IsString() motherMobile?: string;
  @IsOptional() @IsString() guardianName?: string;
  @IsOptional() @IsString() guardianMobile?: string;

  @IsOptional() @IsInt() irlLabId?: number;
}

/** Create or edit a single leg (one stage) of a sample. */
export class UpsertLegDto {
  @IsOptional() @IsDateString() occurredAt?: string;
  @IsOptional() @IsNumber() temperatureC?: number;
  @IsOptional() @IsNumber() latitude?: number;
  @IsOptional() @IsNumber() longitude?: number;
  @IsOptional() @IsNumber() accuracyM?: number;
  @IsOptional() @IsString() address?: string;
  @IsOptional()
  @IsIn([
    'VERIFIED',
    'OUT_OF_RANGE',
    'STALE',
    'INACCURATE',
    'MOCKED',
    'IMPLAUSIBLE',
    'NO_LOCATION',
  ])
  locationCheck?: string;
  @IsOptional() @IsInt() distanceM?: number;
  @IsOptional() @IsBoolean() geofenceOverridden?: boolean;
  @IsOptional() @IsString() ackName?: string;
  @IsOptional() @IsString() ackDesignation?: string;
  @IsOptional() @IsString() ackMobile?: string;
}

export class UpdateUserDto {
  @IsOptional()
  @IsIn(['ADMIN', 'STAFF', 'COURIER', 'DEVELOPER'])
  role?: Role;

  @IsOptional() @IsBoolean() isVerified?: boolean;
  @IsOptional() @IsBoolean() emailVerified?: boolean;
}

export class UpdateLabDto {
  @IsOptional() @IsNumber() latitude?: number;
  @IsOptional() @IsNumber() longitude?: number;
  @IsOptional() @IsString() address?: string;
}

interface AuthedRequest {
  user: { id: string };
}

/**
 * The Dev Team console. DEVELOPER-only on top of a normal login — the second
 * gate happens on the client (a separate DEVELOPER token), but every route here
 * still enforces the role server-side, so the API is safe even if someone skips
 * the UI and calls it directly.
 */
@Controller('dev')
@UseGuards(JwtAuthGuard, RolesGuard)
@Roles('DEVELOPER')
export class DevController {
  constructor(private readonly dev: DevService) {}

  /* ---------------------------------------------------------------- samples */

  @Get('samples')
  samples(@Query('q') q?: string) {
    return this.dev.samples(q?.trim() || undefined);
  }

  @Patch('samples/:id')
  updateSample(
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: UpdateSampleDto,
    @Req() req: AuthedRequest,
  ) {
    return this.dev.updateSample(id, dto, req.user.id);
  }

  @Delete('samples/:id')
  deleteSample(
    @Param('id', ParseUUIDPipe) id: string,
    @Req() req: AuthedRequest,
  ) {
    return this.dev.deleteSample(id, req.user.id);
  }

  @Delete('legs/:id')
  deleteLeg(@Param('id', ParseUUIDPipe) id: string, @Req() req: AuthedRequest) {
    return this.dev.deleteLeg(id, req.user.id);
  }

  /* ------------------------------------------------------- legs & photos */

  @Get('samples/:id/legs')
  legs(@Param('id', ParseUUIDPipe) id: string) {
    return this.dev.legs(id);
  }

  @Put('samples/:id/legs/:stage')
  upsertLeg(
    @Param('id', ParseUUIDPipe) id: string,
    @Param('stage', new ParseEnumPipe(STAGE_VALUES)) stage: SampleStage,
    @Body() dto: UpsertLegDto,
    @Req() req: AuthedRequest,
  ) {
    return this.dev.upsertLeg(id, stage, dto, req.user.id);
  }

  @Post('samples/:id/photos/:slot')
  @UseInterceptors(
    FileInterceptor('file', { limits: { fileSize: 20 * 1024 * 1024 } }),
  )
  attachPhoto(
    @Param('id', ParseUUIDPipe) id: string,
    @Param('slot', new ParseEnumPipe(SLOT_VALUES)) slot: DevPhotoSlot,
    @Query('stage') stage: SampleStage | undefined,
    @UploadedFile() file: Express.Multer.File,
    @Req() req: AuthedRequest,
  ) {
    return this.dev.attachPhoto(id, slot, stage, file, req.user.id);
  }

  /* ------------------------------------------------------------------ users */

  @Get('users')
  users() {
    return this.dev.users();
  }

  @Patch('users/:id')
  updateUser(
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: UpdateUserDto,
    @Req() req: AuthedRequest,
  ) {
    return this.dev.updateUser(id, dto, req.user.id);
  }

  @Delete('users/:id')
  deleteUser(@Param('id', ParseUUIDPipe) id: string, @Req() req: AuthedRequest) {
    return this.dev.deleteUser(id, req.user.id);
  }

  /* ------------------------------------------------------------------- labs */

  @Get('labs')
  labs() {
    return this.dev.labs();
  }

  @Patch('labs/:id')
  updateLab(
    @Param('id', ParseIntPipe) id: number,
    @Body() dto: UpdateLabDto,
    @Req() req: AuthedRequest,
  ) {
    return this.dev.updateLab(id, dto, req.user.id);
  }
}
