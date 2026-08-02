import {
  BadRequestException,
  Body,
  Controller,
  Delete,
  Get,
  Param,
  Patch,
  Post,
  Query,
  Req,
  UploadedFile,
  UseGuards,
  UseInterceptors,
} from '@nestjs/common';
import { FileInterceptor } from '@nestjs/platform-express';
import { JwtAuthGuard, Roles, RolesGuard } from '../auth/guards';
import {
  CreatePatientDto,
  PatientQueryDto,
  UpdatePatientDto,
} from './dto/patient.dto';
import { PatientImportService } from './patient-import.service';
import { PatientsService } from './patients.service';
import type { Actor } from '../documents/documents.service';

interface AuthedRequest {
  user: Actor;
}

const MAX_IMPORT_BYTES = 25 * 1024 * 1024;

@Controller('patients')
@UseGuards(JwtAuthGuard, RolesGuard)
@Roles('ADMIN', 'STAFF') // couriers use the Transport app only — no patient access
export class PatientsController {
  constructor(
    private readonly patients: PatientsService,
    private readonly importer: PatientImportService,
  ) {}

  @Get()
  search(@Query() query: PatientQueryDto, @Req() req: AuthedRequest) {
    return this.patients.search(query, req.user);
  }

  @Get('filter-options')
  filterOptions(@Req() req: AuthedRequest) {
    return this.patients.filterOptions(req.user);
  }

  @Post('import')
  @Roles('ADMIN')
  @UseInterceptors(
    FileInterceptor('file', { limits: { fileSize: MAX_IMPORT_BYTES } }),
  )
  import(
    @UploadedFile() file: Express.Multer.File,
    @Req() req: AuthedRequest,
  ) {
    if (!file) throw new BadRequestException('No file uploaded');
    if (!/\.(xlsx|csv)$/i.test(file.originalname)) {
      throw new BadRequestException('Only .xlsx or .csv files are supported');
    }
    return this.importer.importFile(file.buffer, file.originalname, req.user.id);
  }

  @Get(':nikshayId')
  findOne(@Param('nikshayId') nikshayId: string, @Req() req: AuthedRequest) {
    return this.patients.findOne(nikshayId, req.user);
  }

  @Post()
  @Roles('ADMIN')
  create(@Body() dto: CreatePatientDto, @Req() req: AuthedRequest) {
    return this.patients.create(dto, req.user.id);
  }

  @Patch(':nikshayId')
  @Roles('ADMIN')
  update(
    @Param('nikshayId') nikshayId: string,
    @Body() dto: UpdatePatientDto,
    @Req() req: AuthedRequest,
  ) {
    return this.patients.update(nikshayId, dto, req.user.id);
  }

  @Delete(':nikshayId')
  @Roles('ADMIN')
  remove(@Param('nikshayId') nikshayId: string, @Req() req: AuthedRequest) {
    return this.patients.remove(nikshayId, req.user.id);
  }
}
