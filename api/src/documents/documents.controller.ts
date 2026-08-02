import {
  BadRequestException,
  Body,
  Controller,
  Delete,
  Get,
  Param,
  Post,
  Req,
  UploadedFile,
  UseGuards,
  UseInterceptors,
} from '@nestjs/common';
import { EntityIdPipe } from '../common/entity-id.pipe';
import { FileInterceptor } from '@nestjs/platform-express';
import { Type } from 'class-transformer';
import { IsInt, IsOptional } from 'class-validator';
import { JwtAuthGuard, Roles, RolesGuard } from '../auth/guards';
import { DocumentsService, type Actor } from './documents.service';

class UploadDocumentDto {
  @IsOptional()
  @Type(() => Number)
  @IsInt()
  typeId?: number;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  regionId?: number;
}

interface AuthedRequest {
  user: Actor;
}

const MAX_FILE_BYTES = 50 * 1024 * 1024;

@Controller()
@UseGuards(JwtAuthGuard, RolesGuard)
@Roles('ADMIN', 'STAFF') // couriers use the Transport app only — no patient access
export class DocumentsController {
  constructor(private readonly documents: DocumentsService) {}

  @Post('patients/:nikshayId/documents')
  @UseInterceptors(
    FileInterceptor('file', { limits: { fileSize: MAX_FILE_BYTES } }),
  )
  upload(
    @Param('nikshayId') nikshayId: string,
    @UploadedFile() file: Express.Multer.File,
    @Body() dto: UploadDocumentDto,
    @Req() req: AuthedRequest,
  ) {
    if (!file) throw new BadRequestException('No file uploaded');
    return this.documents.upload(nikshayId, file, dto, req.user);
  }

  @Get('patients/:nikshayId/documents')
  list(@Param('nikshayId') nikshayId: string, @Req() req: AuthedRequest) {
    return this.documents.listForPatient(nikshayId, req.user);
  }

  @Get('documents/:id/url')
  accessUrl(@Param('id', EntityIdPipe) id: string, @Req() req: AuthedRequest) {
    return this.documents.getAccessUrl(id, req.user);
  }

  @Delete('documents/:id')
  remove(@Param('id', EntityIdPipe) id: string, @Req() req: AuthedRequest) {
    return this.documents.remove(id, req.user);
  }
}
