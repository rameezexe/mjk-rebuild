import { Type } from 'class-transformer';
import {
  IsInt,
  IsOptional,
  IsString,
  Matches,
  Max,
  Min,
} from 'class-validator';

export class PatientQueryDto {
  /** Free text: Nikshay id prefix, patient name, or phone. */
  @IsOptional()
  @IsString()
  search?: string;

  @IsOptional()
  @IsString()
  district?: string;

  @IsOptional()
  @IsString()
  status?: string;

  @IsOptional()
  @IsString()
  patientStatus?: string;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(1)
  page = 1;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(1)
  @Max(200)
  limit = 25;
}

export class CreatePatientDto {
  @Matches(/^\d{6,12}$/, { message: 'nikshayId must be 6-12 digits' })
  nikshayId: string;

  @IsOptional() @IsString() name?: string;
  @IsOptional() @IsString() phone?: string;
  @IsOptional() @IsString() diagnosis?: string;
  @IsOptional() @IsString() status?: string;
  @IsOptional() @IsString() patientStatus?: string;
  @IsOptional() @IsString() district?: string;
  @IsOptional() @IsString() facilityPhi?: string;
  @IsOptional() @IsString() dbt?: string;
  @IsOptional() @IsString() dm?: string;
  @IsOptional() @IsString() hiv?: string;
  @IsOptional() @IsString() udst?: string;
  @IsOptional() @IsString() contactTracing?: string;
  @IsOptional() @IsString() diagnosisDate?: string;
}

export class UpdatePatientDto {
  @IsOptional() @IsString() name?: string;
  @IsOptional() @IsString() phone?: string;
  @IsOptional() @IsString() diagnosis?: string;
  @IsOptional() @IsString() status?: string;
  @IsOptional() @IsString() patientStatus?: string;
  @IsOptional() @IsString() district?: string;
  @IsOptional() @IsString() facilityPhi?: string;
  @IsOptional() @IsString() dbt?: string;
  @IsOptional() @IsString() dm?: string;
  @IsOptional() @IsString() hiv?: string;
  @IsOptional() @IsString() udst?: string;
  @IsOptional() @IsString() contactTracing?: string;
  @IsOptional() @IsString() diagnosisDate?: string;
}
