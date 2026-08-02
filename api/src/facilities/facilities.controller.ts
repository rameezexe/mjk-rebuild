import {
  BadRequestException,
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
  UploadedFile,
  UseGuards,
  UseInterceptors,
} from '@nestjs/common';
import { FileInterceptor } from '@nestjs/platform-express';
import { JwtAuthGuard, Roles, RolesGuard } from '../auth/guards';
import {
  CreateFacilityDto,
  FacilityQueryDto,
  UpdateFacilityDto,
} from './dto/facility.dto';
import { FacilitiesService } from './facilities.service';

interface AuthedRequest {
  user: { id: string };
}

@Controller('facilities')
@UseGuards(JwtAuthGuard, RolesGuard)
@Roles('ADMIN', 'STAFF', 'COURIER') // couriers need these; admin-only routes are marked below
export class FacilitiesController {
  constructor(private readonly facilities: FacilitiesService) {}

  @Get()
  search(@Query() query: FacilityQueryDto) {
    return this.facilities.search(query);
  }

  @Get('filter-options')
  filterOptions() {
    return this.facilities.filterOptions();
  }

  @Post('import')
  @Roles('ADMIN')
  @UseInterceptors(
    FileInterceptor('file', { limits: { fileSize: 25 * 1024 * 1024 } }),
  )
  import(@UploadedFile() file: Express.Multer.File, @Req() req: AuthedRequest) {
    if (!file) throw new BadRequestException('No file uploaded');
    if (!/\.(xlsx|csv)$/i.test(file.originalname)) {
      throw new BadRequestException('Only .xlsx or .csv files are supported');
    }
    return this.facilities.importFile(
      file.buffer,
      file.originalname,
      req.user.id,
    );
  }

  @Get(':hfid')
  findOne(@Param('hfid', ParseIntPipe) hfid: number) {
    return this.facilities.findOne(hfid);
  }

  @Post()
  @Roles('ADMIN')
  create(@Body() dto: CreateFacilityDto, @Req() req: AuthedRequest) {
    return this.facilities.create(dto, req.user.id);
  }

  @Patch(':hfid')
  @Roles('ADMIN')
  update(
    @Param('hfid', ParseIntPipe) hfid: number,
    @Body() dto: UpdateFacilityDto,
    @Req() req: AuthedRequest,
  ) {
    return this.facilities.update(hfid, dto, req.user.id);
  }

  @Delete(':hfid')
  @Roles('ADMIN')
  remove(@Param('hfid', ParseIntPipe) hfid: number, @Req() req: AuthedRequest) {
    return this.facilities.remove(hfid, req.user.id);
  }
}
