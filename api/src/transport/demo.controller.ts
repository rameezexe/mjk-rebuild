import {
  BadRequestException,
  Controller,
  ForbiddenException,
  Get,
  Post,
  Body,
  UseGuards,
} from '@nestjs/common';
import { IsLatitude, IsLongitude } from 'class-validator';
import { JwtAuthGuard, Roles, RolesGuard } from '../auth/guards';
import { PrismaService } from '../prisma/prisma.service';

class HereDto {
  @IsLatitude() latitude: number;
  @IsLongitude() longitude: number;
}

/**
 * Demo-only helpers, and only when DEMO_MODE=1.
 *
 * The demo runs on invented data, so the seeded facilities sit in Mumbai. On a
 * laptop you can override the browser's position; on a real phone you cannot,
 * so whoever is presenting needs a way to bring the sites to wherever they are
 * standing. Every route here rewrites data and must never exist on a server
 * holding real records — hence the env gate rather than a role check alone.
 */
@Controller('transport/demo')
@UseGuards(JwtAuthGuard, RolesGuard)
@Roles('ADMIN')
export class DemoController {
  constructor(private readonly prisma: PrismaService) {}

  private assertEnabled() {
    if (process.env.DEMO_MODE !== '1') {
      throw new ForbiddenException('Demo tools are disabled on this server');
    }
  }

  @Get()
  status() {
    return { enabled: process.env.DEMO_MODE === '1' };
  }

  @Post('here')
  async here(@Body() dto: HereDto) {
    this.assertEnabled();

    const sites = await this.prisma.facility.findMany({
      where: { latitude: { not: null }, longitude: { not: null } },
      select: { hfid: true, latitude: true, longitude: true },
    });
    if (!sites.length) throw new BadRequestException('No sited facilities');

    // Anchor on a real collection point and put *it* exactly where the caller
    // is. Centring the whole cluster instead leaves the nearest site a few
    // hundred metres away — outside the geofence — so every arrival check would
    // fail and the demo would prove nothing.
    const anchor = await this.prisma.facility.findFirst({
      where: { latitude: { not: null }, type: 'PVTHF' },
      orderBy: { hfid: 'asc' },
      select: { hfid: true, name: true, latitude: true, longitude: true },
    });
    if (!anchor) throw new BadRequestException('No sited collection point');

    const dLat = dto.latitude - anchor.latitude!;
    const dLng = dto.longitude - anchor.longitude!;

    await this.prisma.$transaction(
      sites.map((s) =>
        this.prisma.facility.update({
          where: { hfid: s.hfid },
          data: { latitude: s.latitude! + dLat, longitude: s.longitude! + dLng },
        }),
      ),
    );

    // Positions recorded against the old locations would now read as impossible
    // jumps, so the history is cleared rather than left to look like fraud.
    await this.prisma.sampleLeg.updateMany({
      data: { latitude: null, longitude: null, distanceM: null },
    });
    await this.prisma.courierPing.deleteMany();

    const lab = await this.prisma.facility.findFirst({
      where: { latitude: { not: null }, type: 'PVTLAB' },
      orderBy: { hfid: 'asc' },
      select: { name: true, latitude: true, longitude: true },
    });

    const metres = (a: { lat: number; lng: number }, b: { lat: number; lng: number }) =>
      Math.round(
        Math.hypot(
          (b.lat - a.lat) * 111_320,
          (b.lng - a.lng) * 111_320 * Math.cos((a.lat * Math.PI) / 180),
        ),
      );

    return {
      moved: sites.length,
      standingAt: anchor.name,
      /** The next stop, so the presenter knows which site will refuse. */
      nextSite: lab
        ? {
            name: lab.name,
            distanceM: metres(
              { lat: dto.latitude, lng: dto.longitude },
              { lat: lab.latitude! + dLat, lng: lab.longitude! + dLng },
            ),
          }
        : null,
    };
  }
}
