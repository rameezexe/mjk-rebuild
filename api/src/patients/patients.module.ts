import { Module } from '@nestjs/common';
import { PatientImportService } from './patient-import.service';
import { PatientsController } from './patients.controller';
import { PatientsService } from './patients.service';

@Module({
  controllers: [PatientsController],
  providers: [PatientsService, PatientImportService],
})
export class PatientsModule {}
