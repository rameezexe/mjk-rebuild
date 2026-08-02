import {
  Body,
  Controller,
  Delete,
  Get,
  Param,
  ParseIntPipe,
  Patch,
  Post,
  Query,
  Req,
  UploadedFiles,
  UseGuards,
  UseInterceptors,
} from '@nestjs/common';
import { EntityIdPipe } from '../common/entity-id.pipe';
import { FilesInterceptor } from '@nestjs/platform-express';
import { JwtAuthGuard, Roles, RolesGuard } from '../auth/guards';
import type { Actor } from '../documents/documents.service';
import { CreateVisitDto, UpdateVisitDto, VisitQueryDto } from './dto/visit.dto';
import { VisitsService } from './visits.service';

interface AuthedRequest {
  user: Actor;
}

@Controller('visits')
@UseGuards(JwtAuthGuard, RolesGuard)
@Roles('ADMIN', 'STAFF') // couriers use the Transport app only — no patient access
export class VisitsController {
  constructor(private readonly visits: VisitsService) {}

  @Get()
  list(@Query() query: VisitQueryDto, @Req() req: AuthedRequest) {
    return this.visits.list(query, req.user);
  }

  @Get(':id')
  findOne(@Param('id', EntityIdPipe) id: string, @Req() req: AuthedRequest) {
    return this.visits.findOne(id, req.user);
  }

  @Post()
  create(@Body() dto: CreateVisitDto, @Req() req: AuthedRequest) {
    return this.visits.create(dto, req.user);
  }

  @Patch(':id')
  update(
    @Param('id', EntityIdPipe) id: string,
    @Body() dto: UpdateVisitDto,
    @Req() req: AuthedRequest,
  ) {
    return this.visits.update(id, dto, req.user);
  }

  @Post(':id/images')
  @UseInterceptors(
    FilesInterceptor('files', 10, { limits: { fileSize: 20 * 1024 * 1024 } }),
  )
  addImages(
    @Param('id', EntityIdPipe) id: string,
    @UploadedFiles() files: Express.Multer.File[],
    @Req() req: AuthedRequest,
  ) {
    return this.visits.addImages(id, files, req.user);
  }

  @Get(':id/images/:imageId/url')
  imageUrl(
    @Param('id', EntityIdPipe) id: string,
    @Param('imageId', ParseIntPipe) imageId: number,
    @Req() req: AuthedRequest,
  ) {
    return this.visits.imageUrl(id, imageId, req.user);
  }

  @Delete(':id')
  remove(@Param('id', EntityIdPipe) id: string, @Req() req: AuthedRequest) {
    return this.visits.remove(id, req.user);
  }
}
