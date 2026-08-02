import { Type } from 'class-transformer';
import {
  IsArray,
  IsBoolean,
  IsDateString,
  IsInt,
  IsOptional,
  IsString,
  IsUUID,
  Max,
  Min,
} from 'class-validator';

export class VisitQueryDto {
  /** Admin only; staff always see their own visits. */
  @IsOptional() @IsUUID() staffId?: string;

  @IsOptional() @Type(() => Number) @IsInt() facilityId?: number;
  @IsOptional() @IsDateString() from?: string;
  @IsOptional() @IsDateString() to?: string;

  @IsOptional() @Type(() => Number) @IsInt() @Min(1) page = 1;
  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(200) limit = 25;
}

export class CreateVisitDto {
  @IsOptional() @Type(() => Number) @IsInt() facilityId?: number;
  @IsOptional() @IsString() doctorName?: string;
  @IsOptional() @IsString() reason?: string;
  @IsOptional() @IsBoolean() isVisited?: boolean;
  @IsOptional() @IsBoolean() isPresent?: boolean;
  @IsOptional() @IsDateString() visitedAt?: string;

  /** Nikshay ids discussed during the visit. */
  @IsOptional() @IsArray() @IsString({ each: true }) nikshayIds?: string[];
}

export class UpdateVisitDto {
  @IsOptional() @IsString() doctorName?: string;
  @IsOptional() @IsString() reason?: string;
  @IsOptional() @IsBoolean() isVisited?: boolean;
  @IsOptional() @IsBoolean() isPresent?: boolean;
  @IsOptional() @IsArray() @IsString({ each: true }) nikshayIds?: string[];
}
