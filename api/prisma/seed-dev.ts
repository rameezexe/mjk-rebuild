/** Seed (or reset) the developer account behind the Dev Team console. Usage:
 *    DEV_EMAIL=dev@x.com DEV_PASSWORD=... npx tsx prisma/seed-dev.ts
 *
 * This account is deliberately separate from the admin: opening the Dev Team
 * console requires signing in again with these credentials.
 */
import 'dotenv/config';
import * as bcrypt from 'bcrypt';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '../generated/prisma/client';

const prisma = new PrismaClient({
  adapter: new PrismaPg({ connectionString: process.env.DATABASE_URL }),
});

async function main() {
  const email = process.env.DEV_EMAIL;
  const password = process.env.DEV_PASSWORD;
  if (!email || !password) {
    throw new Error('Set DEV_EMAIL and DEV_PASSWORD env vars');
  }
  const dev = await prisma.user.upsert({
    where: { email: email.toLowerCase() },
    update: {
      role: 'DEVELOPER',
      isVerified: true,
      emailVerified: true,
      passwordHash: await bcrypt.hash(password, 12),
    },
    create: {
      name: 'Developer',
      email: email.toLowerCase(),
      passwordHash: await bcrypt.hash(password, 12),
      role: 'DEVELOPER',
      isVerified: true,
      emailVerified: true,
    },
  });
  console.log(`developer ready: ${dev.email} (${dev.id})`);
}

main().finally(() => prisma.$disconnect());
