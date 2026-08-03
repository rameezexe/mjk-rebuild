/**
 * Move the demo facilities to wherever the demo is happening.
 *
 *   npx tsx prisma/relocate-demo.ts <lat> <lng>
 *
 * The seeded sites sit around Mumbai. On a laptop that does not matter — you
 * override the browser's location — but a real phone reports where it actually
 * is, so every arrival check would fail as "out of range" anywhere else.
 *
 * This shifts every facility that has coordinates by one constant offset, so
 * the layout is preserved: sites that were near each other stay near each
 * other, and the geofence still passes at one and fails at the next. Only the
 * demo database should ever be pointed at this.
 */
import 'dotenv/config';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '../generated/prisma/client';

const prisma = new PrismaClient({
  adapter: new PrismaPg({ connectionString: process.env.DATABASE_URL }),
});

async function main() {
  const [latArg, lngArg] = process.argv.slice(2);
  const lat = Number(latArg);
  const lng = Number(lngArg);
  if (!Number.isFinite(lat) || !Number.isFinite(lng)) {
    throw new Error('Usage: npx tsx prisma/relocate-demo.ts <lat> <lng>');
  }
  if (Math.abs(lat) > 90 || Math.abs(lng) > 180) {
    throw new Error('That is not a valid latitude/longitude');
  }

  const sites = await prisma.facility.findMany({
    where: { latitude: { not: null }, longitude: { not: null } },
    select: { hfid: true, latitude: true, longitude: true },
  });
  if (!sites.length) {
    console.log('No facilities have coordinates yet — nothing to move.');
    return;
  }

  // Anchor on one real site rather than the cluster's centre, and put that site
  // exactly where you are standing. Centring the cluster instead leaves the
  // nearest site a few hundred metres away — outside the geofence — so the
  // arrival check would fail at every site and the demo would prove nothing.
  const anchor = await prisma.facility.findFirst({
    where: { latitude: { not: null }, type: 'PVTHF' },
    orderBy: { hfid: 'asc' },
    select: { hfid: true, name: true, latitude: true, longitude: true },
  });
  if (!anchor) throw new Error('No sited collection point to anchor on');

  const dLat = lat - anchor.latitude!;
  const dLng = lng - anchor.longitude!;

  await prisma.$transaction(
    sites.map((s) =>
      prisma.facility.update({
        where: { hfid: s.hfid },
        data: { latitude: s.latitude! + dLat, longitude: s.longitude! + dLng },
      }),
    ),
  );

  // Stage coordinates already recorded against the old positions would now read
  // as wild distances, so clear the runs' location history too.
  const legs = await prisma.sampleLeg.updateMany({
    data: { latitude: null, longitude: null, distanceM: null },
  });
  const pings = await prisma.courierPing.deleteMany();

  console.log(
    `Moved ${sites.length} sites (cleared ${legs.count} stage positions and ` +
      `${pings.count} breadcrumbs).`,
  );
  console.log(`You are standing at: ${anchor.name}  (HFID ${anchor.hfid})`);
  console.log('Nearest sites to you:');
  const near = await prisma.facility.findMany({
    where: { latitude: { not: null } },
    select: { hfid: true, name: true, latitude: true, longitude: true },
  });
  near
    .map((f) => ({
      ...f,
      m: Math.round(
        Math.hypot(
          (f.latitude! - lat) * 111_320,
          (f.longitude! - lng) * 111_320 * Math.cos((lat * Math.PI) / 180),
        ),
      ),
    }))
    .sort((a, b) => a.m - b.m)
    .slice(0, 5)
    .forEach((f) => console.log(`  ${String(f.m).padStart(6)} m  ${f.name}`));
}

main()
  .catch((e) => {
    console.error(e instanceof Error ? e.message : e);
    process.exit(1);
  })
  .finally(() => prisma.$disconnect());
