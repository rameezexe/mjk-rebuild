import { Type } from 'class-transformer';
import {
  ArrayMaxSize,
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
  IsUUID,
  Matches,
  MaxLength,
  Max,
  Min,
} from 'class-validator';
import { LABEL_PATTERN } from '../qr-label';
import { ETBIC_PATTERN } from '../etbic-label';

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
   * An MJK-minted label. Shape is checked here; the check character is verified
   * in the service, which is what rejects a QR from somewhere else entirely.
   *
   * LEGACY for new collections — riders on the NGO's pre-printed series send
   * `labelCodes` instead. Kept because old APKs are still in the field and every
   * sample collected before the series went live carries one of these.
   */
  @IsOptional()
  @Matches(LABEL_PATTERN, {
    message: 'Not an MJK sample label',
  })
  qrCode?: string;

  /**
   * The pre-printed NGO tube labels scanned for this patient, e.g.
   * `0001-ETBIC-MUM/TS1/2026`. One to nine, all sharing one serial — the serial
   * becomes the sample's `qrCode` and the suffixes become `specimenKinds`.
   *
   * Exactly one of `qrCode` or `labelCodes` must be supplied; the service
   * enforces that, since neither can be required on its own while both formats
   * are in use.
   */
  @IsOptional()
  @IsArray()
  @ArrayMaxSize(9)
  @Matches(ETBIC_PATTERN, {
    each: true,
    message: 'Not a label from the NGO series',
  })
  labelCodes?: string[];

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

  @IsOptional() @IsIn(['MALE', 'FEMALE', 'OTHER']) sex?:
    'MALE' | 'FEMALE' | 'OTHER';
  @IsOptional() @Type(() => Number) @IsInt() @Min(0) @Max(18) ageYears?: number;
  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(0)
  @Max(11)
  ageMonths?: number;
  @IsOptional() @IsString() projectId?: string;
  @IsOptional() @IsString() city?: string;
  @IsOptional() @IsString() tbDistrict?: string;
  @IsOptional() @IsString() treatmentUnit?: string;

  /* ---- family ---------------------------------------------------------- */

  @IsOptional() @IsString() fatherName?: string;
  @IsOptional()
  @Matches(/^\d{10}$/, { message: 'Mobile must be 10 digits' })
  fatherMobile?: string;
  @IsOptional() @IsString() motherName?: string;
  @IsOptional()
  @Matches(/^\d{10}$/, { message: 'Mobile must be 10 digits' })
  motherMobile?: string;
  @IsOptional() @IsString() guardianName?: string;
  @IsOptional()
  @Matches(/^\d{10}$/, { message: 'Mobile must be 10 digits' })
  guardianMobile?: string;

  /* ---- what was collected ---------------------------------------------- */

  /** STOOL_1..STOOL_4, SWAB_1..SWAB_4, SPUTUM, OTHER — more than one is normal.
   *  Legacy STOOL is still accepted from APKs that predate four stool tubes. */
  @IsOptional()
  @IsArray()
  @IsIn(
    [
      'STOOL',
      'STOOL_1',
      'STOOL_2',
      'STOOL_3',
      'STOOL_4',
      'SWAB_1',
      'SWAB_2',
      'SWAB_3',
      'SWAB_4',
      'SPUTUM',
      'OTHER',
    ],
    {
      each: true,
    },
  )
  specimenKinds?: string[];
  @IsOptional() @IsString() specimenOther?: string;

  @IsOptional() @Type(() => Number) @IsInt() irlLabId?: number;

  /** Which team took the patient's consent. */
  @IsNotEmpty()
  @IsIn(['SHARE_INDIA', 'MJK_NGO'])
  consentBy: 'SHARE_INDIA' | 'MJK_NGO';

  @IsOptional()
  @Matches(/^\d{6,12}$/, { message: 'Nikshay id must be 6-12 digits' })
  nikshayId?: string;

  @IsOptional() @IsString() patientName?: string;
  @IsOptional() @IsIn(['PRIVATE', 'PUBLIC']) patientType?: 'PRIVATE' | 'PUBLIC';
  @IsOptional() @IsIn(['DIAGNOSIS', 'TREATMENT']) testFor?:
    'DIAGNOSIS' | 'TREATMENT';

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(1)
  @Max(50)
  sampleCount?: number;
  @IsOptional() @Type(() => Number) @IsInt() specimenId?: number;
  @IsOptional() @Type(() => Number) @IsInt() testTypeId?: number;
  @IsOptional() @Type(() => Number) @IsInt() labId?: number;
}

/**
 * Recording a leg. Photos are uploaded separately (multipart) and referenced by
 * the keys returned there, so this stays a plain JSON body.
 */
/**
 * A later collection trip for a patient already in the system.
 *
 * Only the tubes — everything else about the patient was captured on the first
 * visit and is not re-entered in front of the family. One to five, because at
 * least one tube of the sheet of nine was used on the visit that created the
 * sample in the first place.
 */
export class OpenRoundDto {
  /// Fresh tubes scanned for this trip. May be empty on a trip that only
  /// collects repeats; the service requires one or the other.
  @IsOptional()
  @IsArray()
  @ArrayMaxSize(8)
  @Matches(ETBIC_PATTERN, {
    each: true,
    message: 'Not a label from the NGO series',
  })
  labelCodes?: string[];

  /// Pending repeats (`TubeRepeat.id`) this trip collects. No sticker is
  /// scanned for a repeat: the rider picks it from the patient's list.
  @IsOptional()
  @IsArray()
  @ArrayMaxSize(9)
  @IsUUID('all', { each: true })
  repeatIds?: string[];
}

/** An admin asking for one of a patient's tubes to be collected again. */
export class RequestRepeatDto {
  @IsString()
  @IsNotEmpty()
  @MaxLength(64)
  labelCode!: string;

  /// Optional, and the only thing the admin is asked (owner, 2026-12-09).
  @IsOptional()
  @IsString()
  @MaxLength(500)
  note?: string;
}

export class RecordLegDto {
  @IsIn(['COLLECT_FROM_POINT', 'SUBMIT_TO_LAB'])
  stage: 'COLLECT_FROM_POINT' | 'SUBMIT_TO_LAB';

  @IsOptional() @Type(() => Number) @IsInt() facilityId?: number;

  /** Cold-chain reading in °C. Sample boxes run cold, so negatives are valid. */
  @IsOptional()
  @Type(() => Number)
  @IsNumber()
  @Min(-50)
  @Max(60)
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
  @IsOptional()
  @Matches(/^\d{10}$/, { message: 'Mobile must be 10 digits' })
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
