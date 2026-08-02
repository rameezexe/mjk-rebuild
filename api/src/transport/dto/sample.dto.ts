import { Type } from 'class-transformer';
import {
  IsBoolean,
  IsDateString,
  IsIn,
  IsInt,
  IsLatitude,
  IsLongitude,
  IsNumber,
  IsOptional,
  IsString,
  Matches,
  Max,
  Min,
} from 'class-validator';

export class SampleQueryDto {
  @IsOptional() @IsString() search?: string;
  @IsOptional() @IsString() district?: string;
  @IsOptional()
  @IsIn(['COLLECTED', 'AT_LAB', 'REPORT_COLLECTED', 'COMPLETED'])
  status?: string;

  @IsOptional() @Type(() => Number) @IsInt() @Min(1) page = 1;
  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(200) limit = 25;
}

/** Everything captured on the "Add sample details" screen after the QR scan. */
export class CreateSampleDto {
  @Matches(/^[A-Za-z0-9_-]{4,40}$/, { message: 'Invalid QR code' })
  qrCode: string;

  @Type(() => Number) @IsInt() collectionPointId: number;

  @IsOptional() @Matches(/^\d{6,12}$/, { message: 'Nikshay id must be 6-12 digits' })
  nikshayId?: string;

  @IsOptional() @IsString() patientName?: string;
  @IsOptional() @IsIn(['PRIVATE', 'PUBLIC']) patientType?: 'PRIVATE' | 'PUBLIC';
  @IsOptional() @IsIn(['DIAGNOSIS', 'TREATMENT']) testFor?: 'DIAGNOSIS' | 'TREATMENT';

  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(50) sampleCount?: number;
  @IsOptional() @Type(() => Number) @IsInt() specimenId?: number;
  @IsOptional() @Type(() => Number) @IsInt() testTypeId?: number;
  @IsOptional() @Type(() => Number) @IsInt() labId?: number;
}

/**
 * Recording a leg. Photos are uploaded separately (multipart) and referenced by
 * the keys returned there, so this stays a plain JSON body.
 */
export class RecordLegDto {
  @IsIn([
    'COLLECT_FROM_POINT',
    'SUBMIT_TO_LAB',
    'COLLECT_REPORT_FROM_LAB',
    'SUBMIT_REPORT_TO_POINT',
  ])
  stage:
    | 'COLLECT_FROM_POINT'
    | 'SUBMIT_TO_LAB'
    | 'COLLECT_REPORT_FROM_LAB'
    | 'SUBMIT_REPORT_TO_POINT';

  @IsOptional() @Type(() => Number) @IsInt() facilityId?: number;

  @IsOptional() @Type(() => Number) @IsInt() @Min(0) @Max(9_999_999)
  odometerKm?: number;

  /** Cold-chain reading in °C. Sample boxes run cold, so negatives are valid. */
  @IsOptional() @Type(() => Number) @IsNumber() @Min(-50) @Max(60)
  temperatureC?: number;

  @IsOptional() @IsLatitude() latitude?: number;
  @IsOptional() @IsLongitude() longitude?: number;
  /** Reported accuracy radius in metres, from the device's location provider. */
  @IsOptional() @Type(() => Number) @IsNumber() @Min(0) accuracyM?: number;
  /** Device capture time; the server checks it against its own clock. */
  @IsOptional() @IsDateString() capturedAt?: string;
  /** Devices report when a mock-location provider produced the fix. */
  @IsOptional() @IsBoolean() isMocked?: boolean;
  @IsOptional() @IsString() address?: string;
  /** Courier confirming an arrival the server could not verify. */
  @IsOptional() @IsBoolean() geofenceOverridden?: boolean;

  @IsOptional() @IsString() ackName?: string;
  @IsOptional() @IsString() ackDesignation?: string;

  @IsOptional() @IsDateString() occurredAt?: string;
}

export class GeofenceCheckDto {
  @Type(() => Number) @IsInt() facilityId: number;
  @IsLatitude() latitude: number;
  @IsLongitude() longitude: number;
  @IsOptional() @Type(() => Number) @IsNumber() @Min(0) accuracyM?: number;
  @IsOptional() @IsDateString() capturedAt?: string;
  @IsOptional() @IsBoolean() isMocked?: boolean;
}

export class InvoiceDto {
  @IsIn(['KILOMETER', 'SAMPLE']) kind: 'KILOMETER' | 'SAMPLE';
  @IsString() district: string;
  @IsDateString() fromDate: string;
  @IsDateString() toDate: string;
  @Type(() => Number) @IsNumber() @Min(0) rate: number;
}

export class PingDto {
  @IsLatitude() latitude: number;
  @IsLongitude() longitude: number;
  @IsOptional() @Type(() => Number) @IsNumber() @Min(0) accuracyM?: number;
  @IsOptional() @IsDateString() capturedAt?: string;
  @IsOptional() @IsBoolean() isMocked?: boolean;
  @IsOptional() @Type(() => Number) @IsNumber() speedMps?: number;
  @IsOptional() @IsString() address?: string;
  @IsOptional() @IsString() sampleId?: string;
}
