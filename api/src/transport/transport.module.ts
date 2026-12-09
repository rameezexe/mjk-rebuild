import { Module } from '@nestjs/common';
import { GeographyController } from './geography.controller';
import { InvoicesService } from './invoices.service';
import { LabelSeriesService } from './label-series.service';
import { LocationService } from './location.service';
import { MastersController } from './masters.controller';
import { MonthExportService } from './month-export.service';
import { SamplesService } from './samples.service';
import { TransportController } from './transport.controller';

@Module({
  controllers: [TransportController, MastersController, GeographyController],
  providers: [
    SamplesService,
    InvoicesService,
    LocationService,
    LabelSeriesService,
    MonthExportService,
  ],
})
export class TransportModule {}
