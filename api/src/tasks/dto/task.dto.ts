import { Transform } from 'class-transformer';
import {
  IsBoolean,
  IsDateString,
  IsOptional,
  IsString,
  IsUUID,
  MinLength,
} from 'class-validator';

const toBool = ({ value }: { value: unknown }) =>
  value === 'true' || value === true;

export class TaskQueryDto {
  /** Admin only; staff always see their own tasks. */
  @IsOptional() @IsUUID() userId?: string;

  @IsOptional() @Transform(toBool) @IsBoolean() isDone?: boolean;
}

export class CreateTaskDto {
  @IsUUID() userId: string;

  @IsString() @MinLength(1) name: string;

  @IsOptional() @IsString() description?: string;
  @IsOptional() @IsDateString() dueDate?: string;
}

export class UpdateTaskDto {
  @IsOptional() @IsString() @MinLength(1) name?: string;
  @IsOptional() @IsString() description?: string;
  @IsOptional() @IsDateString() dueDate?: string;
  @IsOptional() @IsBoolean() isDone?: boolean;
}
