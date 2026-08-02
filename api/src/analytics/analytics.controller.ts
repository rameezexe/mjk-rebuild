import { Controller, Get, ParseIntPipe, Query, UseGuards } from '@nestjs/common';
import { JwtAuthGuard, Roles, RolesGuard } from '../auth/guards';
import { AnalyticsService } from './analytics.service';

@Controller('analytics')
@UseGuards(JwtAuthGuard, RolesGuard)
@Roles('ADMIN', 'STAFF') // couriers use the Transport app only — no patient access
export class AnalyticsController {
  constructor(private readonly analytics: AnalyticsService) {}

  @Get('summary')
  summary() {
    return this.analytics.summary();
  }

  @Get('patients')
  patients() {
    return this.analytics.patientBreakdown();
  }

  @Get('follow-up-gaps')
  followUpGaps() {
    return this.analytics.followUpGaps();
  }

  @Get('uploads')
  @Roles('ADMIN')
  uploads(
    @Query('days', new ParseIntPipe({ optional: true })) days?: number,
  ) {
    return this.analytics.uploadActivity(days ?? 30);
  }

  @Get('timeline')
  timeline(@Query('days', new ParseIntPipe({ optional: true })) days?: number) {
    return this.analytics.timeline(days ?? 30);
  }
}
