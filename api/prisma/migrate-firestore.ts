/**
 * Firestore → Postgres migration.
 *
 * Reads the JSON dump produced by ../../export/export_all.py and loads it into
 * the new schema. Idempotent: everything upserts on a natural key, so it can be
 * re-run after fixing data without duplicating rows.
 *
 *   npx tsx prisma/migrate-firestore.ts            # dry run, reports only
 *   npx tsx prisma/migrate-firestore.ts --commit   # actually write
 *
 * Patient FILES are deliberately not moved (NGO decision, 2026-08-01): Document
 * rows are created with legacyUrl only and s3Key null.
 */
import 'dotenv/config';
import { PrismaPg } from '@prisma/adapter-pg';
import { readFileSync, existsSync } from 'node:fs';
import { join } from 'node:path';
import { PrismaClient } from '../generated/prisma/client';
import type { FileType } from '../generated/prisma/enums';

const DUMP = join(__dirname, '../../export/full');
const COMMIT = process.argv.includes('--commit');

const prisma = new PrismaClient({
  adapter: new PrismaPg({ connectionString: process.env.DATABASE_URL }),
});

type Row = Record<string, unknown>;

function load(name: string): Row[] {
  const path = join(DUMP, `${name}.json`);
  if (!existsSync(path)) {
    console.warn(`  ! ${name}.json not found — skipping`);
    return [];
  }
  return JSON.parse(readFileSync(path, 'utf8')) as Row[];
}

const str = (v: unknown): string | undefined => {
  if (v === null || v === undefined || v === '') return undefined;
  const s = String(v).trim();
  return s === '' || s === 'null' ? undefined : s;
};

/** Firestore timestamps came out as ISO strings; keep calendar dates stable. */
const date = (v: unknown): Date | undefined => {
  const s = str(v);
  if (!s) return undefined;
  const d = new Date(s);
  return Number.isNaN(d.getTime()) ? undefined : d;
};

const dateOnly = (v: unknown): Date | undefined => {
  const d = date(v);
  if (!d) return undefined;
  return new Date(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()));
};

const stats: Record<string, number> = {};
const bump = (key: string, n = 1) => (stats[key] = (stats[key] ?? 0) + n);
const problems: string[] = [];

async function migrateRegions() {
  const regions = load('regions');
  const users = load('users');

  // Region names also appear on user assignments, including non-geographic ones
  // ("Geo-Tagging", "Adherance"). Create those too or their users lose access.
  const names = new Set<string>();
  for (const r of regions) {
    const n = str(r.region) ?? str(r.name);
    if (n) names.add(n);
  }
  for (const u of users) {
    for (const n of (u.region as unknown[]) ?? []) {
      const name = str(n);
      if (name) names.add(name);
    }
  }
  // The `email` collection names further regions that exist nowhere else
  // (WARD1..5, Andheri-East/West). Without these the notification addresses for
  // those areas are silently dropped — and Andheri is a district with no region
  // at all, so creating them also closes that mapping gap.
  for (const e of load('email')) {
    const name = str(e.region);
    if (name) names.add(name);
  }

  for (const name of names) {
    if (COMMIT) {
      await prisma.region.upsert({
        where: { name },
        update: {},
        create: { name },
      });
    }
    bump('regions');
  }

  // email collection maps region → notification address
  for (const e of load('email')) {
    const name = str(e.region);
    const email = str(e.email);
    if (!name || !email) continue;
    if (COMMIT) {
      const region = await prisma.region.findUnique({ where: { name } });
      if (!region) {
        problems.push(`region email references unknown region "${name}"`);
        continue;
      }
      await prisma.regionEmail.upsert({
        where: { regionId_email: { regionId: region.id, email } },
        update: {},
        create: { regionId: region.id, email },
      });
    }
    bump('regionEmails');
  }
}

async function migrateUsers() {
  for (const u of load('users')) {
    const email = str(u.email)?.toLowerCase();
    const firebaseUid = str(u.__id);
    if (!email || !firebaseUid) {
      problems.push(`user ${firebaseUid ?? '?'} has no email — skipped`);
      bump('usersSkipped');
      continue;
    }

    const data = {
      name: str(u.name) ?? email,
      photoUrl: str(u.photoUrl),
      // Google sign-in users have no password; they claim the account by email.
      passwordHash: null,
      isVerified: u.isVerified === true,
      firebaseUid,
    };

    if (COMMIT) {
      const user = await prisma.user.upsert({
        where: { email },
        update: data,
        create: { email, ...data },
      });

      const regionNames = ((u.region as unknown[]) ?? [])
        .map(str)
        .filter((n): n is string => !!n);
      const regions = await prisma.region.findMany({
        where: { name: { in: regionNames } },
        select: { id: true },
      });
      await prisma.userRegion.deleteMany({ where: { userId: user.id } });
      await prisma.userRegion.createMany({
        data: regions.map((r) => ({ userId: user.id, regionId: r.id })),
        skipDuplicates: true,
      });
    }
    bump('users');
  }
}

/** NIKID and `analysis` share one id space — merge them into a single Patient. */
async function migratePatients() {
  const merged = new Map<string, Row>();

  for (const n of load('NIKID')) {
    const id = str(n.__id);
    if (!id) continue;
    merged.set(id, { nikshayId: id, diagnosis: str(n.diagnosis) });
  }

  for (const a of load('analysis')) {
    const id = str(a['Episode ID']) ?? str(a.__id);
    if (!id) continue;
    merged.set(id, {
      ...(merged.get(id) ?? { nikshayId: id }),
      episodeId: id,
      name: str(a['Patient Name']),
      phone: str(a['Primary Phone']),
      status: str(a.status),
      patientStatus: str(a.Patient_Status),
      diagnosisDate: dateOnly(a['Diagnosis Date']),
      district: str(a['Current District']),
      facilityPhi: str(a['Current Facility PHI']),
      dbt: str(a.DBT),
      dm: str(a.DM),
      hiv: str(a.HIV),
      udst: str(a.UDST),
      contactTracing: str(a['Contact Tracing']),
    });
  }

  for (const [nikshayId, p] of merged) {
    const { nikshayId: _id, ...fields } = p;
    if (COMMIT) {
      await prisma.patient.upsert({
        where: { nikshayId },
        update: fields,
        create: { nikshayId, ...fields },
      });
    }
    bump('patients');
  }
}

async function migrateDocumentTypes() {
  for (const [collection, group] of [
    ['Types', 1],
    ['Types2', 2],
  ] as const) {
    for (const t of load(collection)) {
      const name = str(t.name);
      if (!name) continue;
      if (COMMIT) {
        await prisma.documentType.upsert({
          where: { name_group: { name, group } },
          update: {},
          create: { name, group },
        });
      }
      bump('documentTypes');
    }
  }
}

const FILE_TYPE: Record<string, FileType> = {
  image: 'IMAGE',
  pdf: 'PDF',
  audio: 'AUDIO',
};

/** LOGS = uploaded patient documents. Files stay put; we keep only the URL. */
async function migrateDocuments() {
  const logs = load('LOGS');
  if (!logs.length) return;

  const regions = COMMIT
    ? new Map(
        (await prisma.region.findMany()).map((r) => [
          r.name.toLowerCase(),
          r.id,
        ]),
      )
    : new Map<string, number>();
  const knownPatients = COMMIT
    ? new Set(
        (
          await prisma.patient.findMany({ select: { nikshayId: true } })
        ).map((p) => p.nikshayId),
      )
    : new Set<string>();

  let missingPatients = 0;

  for (const log of logs) {
    const id = str(log.__id);
    const patientId = str(log.nikid);
    const url = str(log.url);
    if (!id || !patientId || !url) {
      bump('documentsSkipped');
      continue;
    }

    if (COMMIT && !knownPatients.has(patientId)) {
      // A document for a patient the register never had: create a stub so the
      // upload history survives rather than silently dropping it.
      await prisma.patient.create({ data: { nikshayId: patientId } });
      knownPatients.add(patientId);
      missingPatients++;
    }

    if (COMMIT) {
      await prisma.document.upsert({
        where: { id },
        update: {},
        create: {
          id,
          patientId,
          regionId: regions.get((str(log.region) ?? '').toLowerCase()) ?? null,
          fileType: FILE_TYPE[str(log.filetype)?.toLowerCase() ?? ''] ?? 'OTHER',
          s3Key: null, // files were not migrated — legacyUrl is the locator
          legacyUrl: url,
          createdAt: date(log.time) ?? new Date(),
        },
      });
    }
    bump('documents');
  }

  if (missingPatients) {
    problems.push(
      `${missingPatients} documents referenced patients not in NIKID/analysis — stub patients created`,
    );
  }
}

async function migrateFacilities() {
  for (const f of load('visit_entry')) {
    const hfid = Number(f.hfid);
    const name = str(f.facilityName);
    if (!Number.isFinite(hfid) || !name) {
      bump('facilitiesSkipped');
      continue;
    }
    const data = {
      name,
      address: str(f.facilityAddress),
      contact: str(f.facilityContact),
      type: str(f.type),
      district: str(f.district),
      tbUnitName: str(f.tbUnitName),
      contactPersonName: str(f.contactPersonName),
      contactPersonDesignation: str(f.contactPersonDesignation),
      staffEmail: str(f.staffEmail),
    };
    if (COMMIT) {
      await prisma.facility.upsert({
        where: { hfid },
        update: data,
        create: { hfid, ...data },
      });
    }
    bump('facilities');
  }
}

async function migrateVisits() {
  const visits = load('visits');
  if (!visits.length) return;

  const staffByUid = COMMIT
    ? new Map(
        (
          await prisma.user.findMany({
            where: { firebaseUid: { not: null } },
            select: { id: true, firebaseUid: true },
          })
        ).map((u) => [u.firebaseUid!, u.id]),
      )
    : new Map<string, string>();
  const facilities = COMMIT
    ? new Set((await prisma.facility.findMany()).map((f) => f.hfid))
    : new Set<number>();

  let orphaned = 0;

  for (const v of visits) {
    const id = str(v.__id) ?? str(v.docId);
    const staffUid = str(v.StaffId);
    if (!id || !staffUid) {
      bump('visitsSkipped');
      continue;
    }

    const staffId = staffByUid.get(staffUid);
    if (COMMIT && !staffId) {
      // Visits whose staff account no longer exists can't satisfy the FK.
      orphaned++;
      bump('visitsSkipped');
      continue;
    }

    const hfid = Number(v.hfid);
    const facilityId =
      Number.isFinite(hfid) && facilities.has(hfid) ? hfid : null;

    if (COMMIT) {
      await prisma.visit.upsert({
        where: { id },
        update: {},
        create: {
          id,
          staffId: staffId!,
          facilityId,
          doctorName: str(v.doctorName),
          reason: str(v.reason),
          isVisited: str(v.isVisited)?.toLowerCase() === 'yes',
          isPresent: str(v.isPresent)?.toLowerCase() === 'yes',
          visitedAt: date(v.timestamp) ?? new Date(),
        },
      });

      const images = ((v.image as unknown[]) ?? [])
        .map(str)
        .filter((u): u is string => !!u);
      if (images.length) {
        // Re-runs would otherwise duplicate image rows.
        await prisma.visitImage.deleteMany({ where: { visitId: id } });
        await prisma.visitImage.createMany({
          data: images.map((legacyUrl) => ({ visitId: id, legacyUrl })),
        });
        bump('visitImages', images.length);
      }
    }
    bump('visits');
  }

  if (orphaned) {
    problems.push(`${orphaned} visits skipped — their staff account is missing`);
  }
}

async function migrateTasks() {
  const tasks = load('tasks');
  if (!tasks.length) return;

  const staffByUid = COMMIT
    ? new Map(
        (
          await prisma.user.findMany({
            where: { firebaseUid: { not: null } },
            select: { id: true, firebaseUid: true },
          })
        ).map((u) => [u.firebaseUid!, u.id]),
      )
    : new Map<string, string>();

  for (const t of tasks) {
    const id = str(t.__id);
    const uid = str(t.userId);
    const name = str(t.taskName) ?? 'Task';
    if (!id || !uid) {
      bump('tasksSkipped');
      continue;
    }
    const userId = staffByUid.get(uid);
    if (COMMIT && !userId) {
      bump('tasksSkipped');
      continue;
    }

    // `task` held a Google Sheets id in the old system. Tasks are native now,
    // so keep the reference in the description rather than losing it.
    const sheetRef = str(t.task);

    if (COMMIT) {
      await prisma.task.upsert({
        where: { id },
        update: {},
        create: {
          id,
          userId: userId!,
          name,
          description: sheetRef
            ? `Legacy Google Sheet reference: ${sheetRef}`
            : undefined,
          dueDate: dateOnly(t.date),
          isDone: t.status === true,
        },
      });
    }
    bump('tasks');
  }
}

async function main() {
  console.log(
    COMMIT
      ? '── MIGRATING (writing to the database) ──'
      : '── DRY RUN (no writes; pass --commit to apply) ──',
  );

  await migrateRegions();
  await migrateUsers();
  await migratePatients();
  await migrateDocumentTypes();
  await migrateDocuments();
  await migrateFacilities();
  await migrateVisits();
  await migrateTasks();

  console.log('\nCounts:');
  for (const [key, value] of Object.entries(stats)) {
    console.log(`  ${key.padEnd(18)} ${value}`);
  }

  if (problems.length) {
    console.log('\nNeeds attention:');
    for (const p of problems) console.log(`  - ${p}`);
  }

  if (!COMMIT) {
    console.log('\nNothing was written. Re-run with --commit to apply.');
  }
}

main()
  .catch((e) => {
    console.error(e);
    process.exitCode = 1;
  })
  .finally(() => prisma.$disconnect());
