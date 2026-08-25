/**
 * Seeds the programme's geography and lab lists.
 *
 * Mumbai's TB districts come from the regions the NGO already works in. Delhi
 * and Chennai are created **empty on purpose**: I do not know their TB district
 * names, and inventing them would put plausible-looking rubbish in a dropdown
 * that riders trust. An admin fills them in, or sends me the list.
 *
 *   DATABASE_URL=... npx tsx prisma/seed-programme.ts
 */
import 'dotenv/config';
import { PrismaClient } from '../generated/prisma/client';
import { PrismaPg } from '@prisma/adapter-pg';

const prisma = new PrismaClient({
  adapter: new PrismaPg({ connectionString: process.env.DATABASE_URL }),
});

async function main() {
  for (const name of ['MUMBAI', 'DELHI', 'CHENNAI']) {
    const city = await prisma.programmeCity.upsert({
      where: { name },
      update: {},
      create: { name },
    });

    if (name === 'MUMBAI') {
      const districts = await prisma.regionDistrict.findMany({
        select: { district: true },
      });
      for (const d of districts) {
        await prisma.tbDistrict.upsert({
          where: { cityId_name: { cityId: city.id, name: d.district } },
          update: {},
          create: { cityId: city.id, name: d.district },
        });
      }
    }

    // One IRL per city is what the programme runs today. Named after the city
    // rather than guessed at, so nobody mistakes a placeholder for the real
    // laboratory's name.
    await prisma.irlLab.upsert({
      where: { cityId_name: { cityId: city.id, name: `IRL ${name}` } },
      update: {},
      create: { cityId: city.id, name: `IRL ${name}` },
    });
  }

  const cities = await prisma.programmeCity.findMany({
    include: { districts: true, labs: true },
  });
  for (const c of cities) {
    console.log(`${c.name}: ${c.districts.length} districts, ${c.labs.length} lab(s)`);
  }
}

main()
  .catch((e) => {
    console.error(e);
    process.exit(1);
  })
  .finally(() => prisma.$disconnect());
