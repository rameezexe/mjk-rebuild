import { Type } from 'class-transformer';
import {
  IsBoolean,
  IsDateString,
  IsIn,
  IsInt,
  IsLatitude,
  IsLongitude,
  IsNotEmpty,
  IsNumber,
  IsOptional,
  IsArray,
  IsString,
  Matches,
  Max,
  Min,
} from 'class-validator';
import { LABEL_PATTERN } from '../qr-label';

export class SampleQueryDto {
  @IsOptional() @IsString() search?: string;
  @IsOptional() @IsString() district?: string;
  @IsOptional()
  @IsIn(['COLLECTED', 'AT_LAB', 'COMPLETED'])
  status?: string;

  @IsOptional() @Type(() => Number) @IsInt() @Min(1) page = 1;
  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(200) limit = 25;
}

/** Everything captured on the "Add sample details" screen after the QR scan. */
export class CreateSampleDto {
  /**
   * An MJK sample label. Shape is checked here; the check character is verified
   * in the service, which is what rejects a QR from somewhere else entirely.
   */
  @Matches(LABEL_PATTERN, {
    message: 'Not an MJK sample label',
  })
  qrCode: string;

  /// Optional: a house collection has no facility behind it.
  @IsOptional() @Type(() => Number) @IsInt() collectionPointId?: number;

  /** Where this was picked up, and the rider's fix at the time. */
  @IsOptional() @IsIn(['HOUSE', 'HOSPITAL']) pickupKind?: 'HOUSE' | 'HOSPITAL';
  @IsOptional() @IsString() pickupName?: string;
  /** Set when the rider accepted a remembered place instead of typing one. */
  @IsOptional() @IsString() pickupLocationId?: string;
  @IsOptional() @IsLatitude() latitude?: number;
  @IsOptional() @IsLongitude() longitude?: number;

  /* ---- the child ------------------------------------------------------- */

  @IsOptional() @IsIn(['MALE', 'FEMALE', 'OTHER']) sex?: 'MALE' | 'FEMALE' | 'OTHER';
  @IsOptional() @Type(() => Number) @IsInt() @Min(0) @Max(18) ageYears?: number;
  @IsOptional() @Type(() => Number) @IsInt() @Min(0) @Max(11) ageMonths?: number;
  @IsOptional() @IsString() projectId?: string;
  @IsOptional() @IsString() city?: string;
  @IsOptional() @IsString() tbDistrict?: string;
  @IsOptional() @IsString() treatmentUnit?: string;

  /* ---- family ---------------------------------------------------------- */

  @IsOptional() @IsString() fatherName?: string;
  @IsOptional() @Matches(/^\d{10}$/, { message: 'Mobile must be 10 digits' })
  fatherMobile?: string;
  @IsOptional() @IsString() motherName?: string;
  @IsOptional() @Matches(/^\d{10}$/, { message: 'Mobile must be 10 digits' })
  motherMobile?: string;
  @IsOptional() @IsString() guardianName?: string;
  @IsOptional() @Matches(/^\d{10}$/, { message: 'Mobile must be 10 digits' })
  guardianMobile?: string;

  /* ---- what was collected ---------------------------------------------- */

  /** STOOL, SWAB_1..SWAB_4, SPUTUM, OTHER — more than one is normal. */
  @IsOptional() @IsArray()
  @IsIn(['STOOL', 'SWAB_1', 'SWAB_2', 'SWAB_3', 'SWAB_4', 'SPUTUM', 'OTHER'], {
    each: true,
  })
  specimenKinds?: string[];
  @IsOptional() @IsString() specimenOther?: string;

  @IsOptional() @Type(() => Number) @IsInt() irlLabId?: number;

  /** Which team took the patient's consent. */
  @IsNotEmpty() @IsIn(['SHARE_INDIA', 'MJK_NGO'])
  consentBy: 'SHARE_INDIA' | 'MJK_NGO';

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
  @IsIn(['COLLECT_FROM_POINT', 'SUBMIT_TO_LAB'])
  stage: 'COLLECT_FROM_POINT' | 'SUBMIT_TO_LAB';

  @IsOptional() @Type(() => Number) @IsInt() facilityId?: number;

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
  /** Relation to the child — father, mother, guardian. */
  @IsOptional() @IsString() ackDesignation?: string;
  @IsOptional() @Matches(/^\d{10}$/, { message: 'Mobile must be 10 digits' })
  ackMobile?: string;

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
  /**
   * Only per-sample invoicing remains. Riders moved to a fixed salary, so
   * distance is not billed and the KILOMETER kind is no longer accepted;
   * invoices already raised under it are kept and still readable.
   */
  @IsIn(['SAMPLE']) kind: 'SAMPLE';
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
