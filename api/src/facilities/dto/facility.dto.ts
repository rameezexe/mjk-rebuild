import { Type } from 'class-transformer';
import { IsInt, IsOptional, IsString, Max, Min } from 'class-validator';

export class FacilityQueryDto {
  /** Free text: facility name, address, TB unit, or exact HFID. */
  @IsOptional() @IsString() search?: string;
  @IsOptional() @IsString() district?: string;
  @IsOptional() @IsString() type?: string;
  @IsOptional() @IsString() state?: string;
  @IsOptional() @IsString() tbUnitName?: string;
  @IsOptional() @IsString() hub?: string;

  @IsOptional() @Type(() => Number) @IsInt() @Min(1) page = 1;
  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(200) limit = 25;
}

export class CreateFacilityDto {
  @Type(() => Number) @IsInt() hfid: number;
  @IsString() name: string;
  @IsOptional() @IsString() address?: string;
  @IsOptional() @IsString() contact?: string;
  @IsOptional() @IsString() type?: string;
  @IsOptional() @IsString() state?: string;
  @IsOptional() @IsString() district?: string;
  @IsOptional() @IsString() tbUnitName?: string;
  @IsOptional() @IsString() hub?: string;
  @IsOptional() @IsString() contactPersonName?: string;
  @IsOptional() @IsString() contactPersonDesignation?: string;
  @IsOptional() @IsString() staffEmail?: string;
}

export class UpdateFacilityDto {
  @IsOptional() @IsString() name?: string;
  @IsOptional() @IsString() address?: string;
  @IsOptional() @IsString() contact?: string;
  @IsOptional() @IsString() type?: string;
  @IsOptional() @IsString() state?: string;
  @IsOptional() @IsString() district?: string;
  @IsOptional() @IsString() tbUnitName?: string;
  @IsOptional() @IsString() hub?: string;
  @IsOptional() @IsString() contactPersonName?: string;
  @IsOptional() @IsString() contactPersonDesignation?: string;
  @IsOptional() @IsString() staffEmail?: string;
}
