import {
  BadRequestException,
  Body,
  Controller,
  Delete,
  Get,
  HttpException,
  HttpStatus,
  Param,
  ParseEnumPipe,
  Post,
  Query,
  Req,
  Res,
  UploadedFile,
  UseGuards,
  UseInterceptors,
} from '@nestjs/common';
import { FileInterceptor } from '@nestjs/platform-express';
import { EntityIdPipe } from '../common/entity-id.pipe';
import { JwtAuthGuard, Roles, RolesGuard } from '../auth/guards';
import type { Actor } from '../common/actor';
import type { SampleStage } from '../../generated/prisma/enums';
import {
  CreateSampleDto,
  GeofenceCheckDto,
  InvoiceDto,
  OpenRoundDto,
  PingDto,
  RecordLegDto,
  RequestRepeatDto,
  SampleQueryDto,
} from './dto/sample.dto';
import { ImportLabelsDto } from './dto/label-series.dto';
import { InvoicesService } from './invoices.service';
import { LabelSeriesService } from './label-series.service';
import { PHOTO_SLOTS, SamplesService, type PhotoSlot } from './samples.service';
import { mintLabel } from './qr-label';
import { MonthExportService } from './month-export.service';
import type { Response } from 'express';

/** ParseEnumPipe wants an object to look values up in, not a tuple. */
const PHOTO_SLOTS_ENUM = Object.fromEntries(PHOTO_SLOTS.map((s) => [s, s]));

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
    private readonly labelSeries: LabelSeriesService,
    private readonly monthExport: MonthExportService,
  ) {}

  /* ------------------------------------------------------------- samples */

  // VIEWER: read-only partner account; reads only, never a write route.
  @Roles('ADMIN', 'STAFF', 'COURIER', 'VIEWER')
  @Get('samples')
  list(@Query() query: SampleQueryDto, @Req() req: AuthedRequest) {
    return this.samples.list(query, req.user);
  }

  /**
   * Fresh sample labels for printing. They are not written to the database —
   * a label means nothing until a courier scans it and fills in the patient,
   * which is what makes a printed roll usable in any order.
   */
  @Get('labels')
  @Roles('ADMIN')
  labels(@Query('count') count?: string) {
    const n = Math.min(Math.max(parseInt(count ?? '24', 10) || 24, 1), 500);
    return { labels: Array.from({ length: n }, () => mintLabel()) };
  }

  /* ------------------------------------------- NGO label series (ETBIC) */

  /**
   * Load the NGO's pre-printed series. Idempotent — re-importing a file already
   * loaded reports `added: 0` rather than failing.
   */
  @Post('labels/import')
  @Roles('ADMIN')
  importLabels(@Body() dto: ImportLabelsDto) {
    return this.labelSeries.importCodes(dto.codes);
  }

  /** Per-city serial counts: total, used, remaining. */
  @Get('labels/stock')
  @Roles('ADMIN')
  labelStock() {
    return this.labelSeries.stock();
  }

  /**
   * One city's serials for the rider's device to cache. Couriers need this: it
   * is what lets the app reject an unissued label in the field with no signal,
   * rather than at submit once the rider has already left the patient.
   */
  // Stated here rather than inherited (SEC-5): the class default already
  // allows exactly these, and couriers need every issued city, because the
  // app syncs them all for offline checks. DEVELOPER is the one role excluded.
  @Roles('ADMIN', 'STAFF', 'COURIER')
  @Get('labels/pool')
  labelPool(@Query('city') city: string) {
    return this.labelSeries.pool(city);
  }

  /** IRL labs with distance from the rider's GPS fix. */
  @Get('irl-labs')
  irlLabs(@Query('lat') lat: string, @Query('lng') lng: string) {
    return this.samples.irlLabs(Number(lat), Number(lng));
  }

  /** City → TB district → treatment unit, and each city's IRL labs. */
  @Get('programme-geography')
  programmeGeography() {
    return this.samples.programmeGeography();
  }

  /** One row per city: collected, submitted, and specimen-wise counts. */
  @Get('dashboard')
  @Roles('ADMIN', 'VIEWER')
  dashboard(@Query('from') from?: string, @Query('to') to?: string) {
    return this.samples.dashboardReport(from, to);
  }

  /**
   * One month, or a run of up to twelve, as a single ZIP: the patient sheet
   * (CSV) and every photo of the trips collected, a folder per patient.
   * Streamed, so the box never holds the whole file. Admin only: it is every
   * patient's documents. `month=2026-11`, or `from=2026-09&to=2026-11`.
   */
  @Get('export/month')
  @Roles('ADMIN')
  async exportMonth(
    @Query('month') month: string | undefined,
    @Query('from') from: string | undefined,
    @Query('to') to: string | undefined,
    @Res() res: Response,
  ) {
    const first = from ?? month ?? '';
    const last = to ?? month ?? first;
    // Planned before any header is set, so a bad month is an ordinary JSON
    // error rather than a "download" of one.
    const parts = await this.monthExport.planRange(first, last);
    if (this.monthExport.inProgress) {
      throw new HttpException(
        'Another download is being prepared — try again in a few minutes',
        HttpStatus.TOO_MANY_REQUESTS,
      );
    }
    const label = first === last ? first : `${first}-to-${last}`;
    res.setHeader('Content-Type', 'application/zip');
    res.setHeader(
      'Content-Disposition',
      `attachment; filename="MJK-samples-${label}.zip"`,
    );
    res.setHeader('Cache-Control', 'no-store');
    // nginx otherwise spools a response the browser reads slower than S3
    // sends it into temp files on the box's disk, up to 1 GB a download.
    res.setHeader('X-Accel-Buffering', 'no');

    // The admin cancelled or closed the tab: stop reading photos for nobody.
    const stop = new AbortController();
    res.on('close', () => {
      if (!res.writableFinished) stop.abort();
    });
    try {
      await this.monthExport.write(label, parts, res, stop.signal);
    } catch {
      // Headers are gone; all that is left is to cut the download short so
      // the browser reports it failed instead of saving a broken file.
      res.destroy();
    }
  }

  /** Counts behind the four home-screen tiles. */
  @Get('queue')
  queue(@Req() req: AuthedRequest) {
    return this.samples.queueCounts(req.user);
  }

  /**
   * What is at the rider's current position — a place we already know, plus
   * facilities nearby. Called as soon as the fix lands, before they choose.
   */
  @Get('pickup-nearby')
  pickupNearby(@Query('lat') lat: string, @Query('lng') lng: string) {
    const latitude = Number(lat);
    const longitude = Number(lng);
    if (!Number.isFinite(latitude) || !Number.isFinite(longitude)) {
      throw new BadRequestException('lat and lng are required');
    }
    return this.samples.nearbyPickup(latitude, longitude);
  }

  // VIEWER: read-only partner account; reads only, never a write route.
  @Roles('ADMIN', 'STAFF', 'COURIER', 'VIEWER')
  @Get('samples/by-qr/:qrCode')
  byQr(@Param('qrCode') qrCode: string, @Req() req: AuthedRequest) {
    return this.samples.findByQr(qrCode, req.user);
  }

  // VIEWER: read-only partner account; reads only, never a write route.
  @Roles('ADMIN', 'STAFF', 'COURIER', 'VIEWER')
  @Get('samples/:id')
  findOne(@Param('id', EntityIdPipe) id: string, @Req() req: AuthedRequest) {
    return this.samples.findOne(id, req.user);
  }

  @Post('samples')
  create(@Body() dto: CreateSampleDto, @Req() req: AuthedRequest) {
    return this.samples.create(dto, req.user);
  }

  /**
   * A later collection trip for a patient already on file — the swab collected a
   * fortnight after the stool. Claims the tubes and opens the next round; the
   * collect leg is then recorded through `samples/:id/legs` exactly as the first
   * trip's was.
   */
  @Post('samples/:id/rounds')
  openRound(
    @Param('id', EntityIdPipe) id: string,
    @Body() dto: OpenRoundDto,
    @Req() req: AuthedRequest,
  ) {
    return this.samples.openRound(id, dto, req.user);
  }

  /**
   * Repeats still to collect, for the riders' home screen. Read-only; the
   * repeat is collected through `samples/:id/rounds` with `repeatIds`.
   */
  @Get('repeats')
  pendingRepeats() {
    return this.samples.pendingRepeats();
  }

  /** Admin: ask for one of this patient's tubes to be collected again. */
  @Post('samples/:id/repeats')
  @Roles('ADMIN')
  requestRepeat(
    @Param('id', EntityIdPipe) id: string,
    @Body() dto: RequestRepeatDto,
    @Req() req: AuthedRequest,
  ) {
    return this.samples.requestRepeat(id, dto, req.user);
  }

  /** Admin: withdraw a repeat that has not been collected yet. */
  @Delete('samples/:id/repeats/:repeatId')
  @Roles('ADMIN')
  cancelRepeat(
    @Param('id', EntityIdPipe) id: string,
    @Param('repeatId', EntityIdPipe) repeatId: string,
    @Req() req: AuthedRequest,
  ) {
    return this.samples.cancelRepeat(id, repeatId, req.user);
  }

  /**
   * More tubes for the trip already in the rider's bag — the rest of a
   * patient's set, scanned after the first tube was saved. Joins the current
   * round; no new leg or evidence.
   */
  @Post('samples/:id/tubes')
  addTubes(
    @Param('id', EntityIdPipe) id: string,
    @Body() dto: OpenRoundDto,
    @Req() req: AuthedRequest,
  ) {
    return this.samples.addTubes(id, dto, req.user);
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
    // The slot names a database column, so it is validated against the list
    // rather than taken as given from the URL.
    @Param('slot', new ParseEnumPipe(PHOTO_SLOTS_ENUM)) slot: PhotoSlot,
    @Query('stage') stage: SampleStage | undefined,
    @UploadedFile() file: Express.Multer.File,
    @Req() req: AuthedRequest,
  ) {
    return this.samples.attachPhoto(id, slot, stage, file, req.user);
  }

  // VIEWER: read-only partner account; reads only, never a write route.
  @Roles('ADMIN', 'STAFF', 'COURIER', 'VIEWER')
  @Get('photo-url')
  photoUrl(@Query('key') key: string, @Req() req: AuthedRequest) {
    return this.samples.photoUrl(key, req.user);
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
