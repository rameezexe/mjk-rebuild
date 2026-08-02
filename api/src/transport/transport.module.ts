import { Module } from '@nestjs/common';
import { InvoicesService } from './invoices.service';
import { LocationService } from './location.service';
import { MastersController } from './masters.controller';
import { SamplesService } from './samples.service';
import { TransportController } from './transport.controller';

@Module({
  controllers: [TransportController, MastersController],
  providers: [SamplesService, InvoicesService, LocationService],
})
export class TransportModule {}
