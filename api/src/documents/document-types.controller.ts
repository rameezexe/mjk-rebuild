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
import { IsIn, IsOptional, IsString, MinLength } from 'class-validator';
import { Type } from 'class-transformer';
import { JwtAuthGuard, Roles, RolesGuard } from '../auth/guards';
import { DocumentTypesService } from './document-types.service';

class DocumentTypeDto {
  @IsString()
  @MinLength(1)
  name: string;

  @IsOptional()
  @Type(() => Number)
  @IsIn([1, 2])
  group?: number;
}

@Controller('document-types')
@UseGuards(JwtAuthGuard, RolesGuard)
@Roles('ADMIN', 'STAFF') // couriers use the Transport app only — no patient access
export class DocumentTypesController {
  constructor(private readonly types: DocumentTypesService) {}

  @Get()
  findAll() {
    return this.types.findAll();
  }

  @Post()
  @Roles('ADMIN')
  create(@Body() dto: DocumentTypeDto) {
    return this.types.create(dto.name, dto.group ?? 1);
  }

  @Patch(':id')
  @Roles('ADMIN')
  rename(@Param('id', ParseIntPipe) id: number, @Body() dto: DocumentTypeDto) {
    return this.types.rename(id, dto.name);
  }

  @Delete(':id')
  @Roles('ADMIN')
  remove(@Param('id', ParseIntPipe) id: number) {
    return this.types.remove(id);
  }
}
