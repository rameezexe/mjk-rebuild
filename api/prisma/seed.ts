/** Seed the first admin. Usage:
 *    ADMIN_EMAIL=you@x.com ADMIN_PASSWORD=... npx tsx prisma/seed.ts
 */
import 'dotenv/config';
import * as bcrypt from 'bcrypt';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '../generated/prisma/client';

const prisma = new PrismaClient({
  adapter: new PrismaPg({ connectionString: process.env.DATABASE_URL }),
});

async function main() {
  const email = process.env.ADMIN_EMAIL;
  const password = process.env.ADMIN_PASSWORD;
  if (!email || !password) {
    throw new Error('Set ADMIN_EMAIL and ADMIN_PASSWORD env vars');
  }
  const admin = await prisma.user.upsert({
    where: { email: email.toLowerCase() },
    update: { role: 'ADMIN', isVerified: true, emailVerified: true },
    create: {
      name: 'Admin',
      email: email.toLowerCase(),
      passwordHash: await bcrypt.hash(password, 12),
      role: 'ADMIN',
      isVerified: true,
      emailVerified: true,
    },
  });
  console.log(`admin ready: ${admin.email} (${admin.id})`);
}

main().finally(() => prisma.$disconnect());
