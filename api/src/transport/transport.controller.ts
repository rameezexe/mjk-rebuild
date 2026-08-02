import {
  Body,
  Controller,
  Get,
  Param,
  Post,
  Query,
  Req,
  UploadedFile,
  UseGuards,
  UseInterceptors,
} from '@nestjs/common';
import { FileInterceptor } from '@nestjs/platform-express';
import { EntityIdPipe } from '../common/entity-id.pipe';
import { JwtAuthGuard, Roles, RolesGuard } from '../auth/guards';
import type { Actor } from '../documents/documents.service';
import type { SampleStage } from '../../generated/prisma/enums';
import {
  CreateSampleDto,
  GeofenceCheckDto,
  InvoiceDto,
  PingDto,
  RecordLegDto,
  SampleQueryDto,
} from './dto/sample.dto';
import { InvoicesService } from './invoices.service';
import { SamplesService } from './samples.service';

interface AuthedRequest {
  user: Actor;
}

@Controller('transport')
@UseGuards(JwtAuthGuard, RolesGuard)
@Roles('ADMIN', 'STAFF', 'COURIER') // couriers need these; admin-only routes are marked below
export class TransportController {
  constructor(
    private readonly samples: SamplesService,
    private readonly invoices: InvoicesService,
  ) {}

  /* ------------------------------------------------------------- samples */

  @Get('samples')
  list(@Query() query: SampleQueryDto, @Req() req: AuthedRequest) {
    return this.samples.list(query, req.user);
  }

  /** Counts behind the four home-screen tiles. */
  @Get('queue')
  queue(@Req() req: AuthedRequest) {
    return this.samples.queueCounts(req.user);
  }

  @Get('samples/by-qr/:qrCode')
  byQr(@Param('qrCode') qrCode: string, @Req() req: AuthedRequest) {
    return this.samples.findByQr(qrCode, req.user);
  }

  @Get('samples/:id')
  findOne(@Param('id', EntityIdPipe) id: string, @Req() req: AuthedRequest) {
    return this.samples.findOne(id, req.user);
  }

  @Post('samples')
  create(@Body() dto: CreateSampleDto, @Req() req: AuthedRequest) {
    return this.samples.create(dto, req.user);
  }

  @Post('samples/:id/legs')
  recordLeg(
    @Param('id', EntityIdPipe) id: string,
    @Body() dto: RecordLegDto,
    @Req() req: AuthedRequest,
  ) {
    return this.samples.recordLeg(id, dto, req.user);
  }

  @Post('samples/:id/photos/:slot')
  @UseInterceptors(
    FileInterceptor('file', { limits: { fileSize: 20 * 1024 * 1024 } }),
  )
  attachPhoto(
    @Param('id', EntityIdPipe) id: string,
    @Param('slot') slot: 'odometer' | 'box' | 'signature' | 'form',
    @Query('stage') stage: SampleStage | undefined,
    @UploadedFile() file: Express.Multer.File,
    @Req() req: AuthedRequest,
  ) {
    return this.samples.attachPhoto(id, slot, stage, file, req.user);
  }

  @Get('photo-url')
  photoUrl(@Query('key') key: string) {
    return this.samples.photoUrl(key);
  }

  /* ---------------------------------------------------------- location */

  /** Live arrival check against the courier's current GPS fix. */
  @Post('arrival-check')
  arrival(@Body() dto: GeofenceCheckDto, @Req() req: AuthedRequest) {
    const { facilityId, ...fix } = dto;
    return this.samples.checkArrival(facilityId, fix, req.user);
  }

  @Post('ping')
  ping(@Body() dto: PingDto, @Req() req: AuthedRequest) {
    return this.samples.recordPing(req.user, dto);
  }

  /* ---------------------------------------------------------- invoicing */

  @Post('invoices/preview')
  @Roles('ADMIN')
  previewInvoice(@Body() dto: InvoiceDto) {
    return this.invoices.preview(dto);
  }

  @Post('invoices')
  @Roles('ADMIN')
  generateInvoice(@Body() dto: InvoiceDto, @Req() req: AuthedRequest) {
    return this.invoices.generate(dto, req.user.id);
  }

  @Get('invoices')
  @Roles('ADMIN')
  listInvoices(@Query('district') district?: string) {
    return this.invoices.list(district);
  }

  @Get('invoices/:id')
  @Roles('ADMIN')
  invoice(@Param('id', EntityIdPipe) id: string) {
    return this.invoices.findOne(id);
  }
}
