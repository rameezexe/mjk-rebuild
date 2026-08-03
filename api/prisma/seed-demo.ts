/**
 * Demo seed — a complete, believable dataset with NO real patient data.
 *
 * Everything here is invented: names, phone numbers, Nikshay IDs and facilities.
 * This is what the NGO's demo environment runs on, so nothing identifiable ever
 * leaves the laptop. The real migration (prisma/migrate-firestore.ts) stays for
 * the production cutover.
 *
 *   DEMO_SEED=1 DATABASE_URL=... npx tsx prisma/seed-demo.ts
 *
 * It wipes every table first, so it refuses to run without DEMO_SEED=1.
 */
import 'dotenv/config';
import { mkdir, writeFile } from 'node:fs/promises';
import { dirname, join, resolve } from 'node:path';
import { randomUUID } from 'node:crypto';
import * as bcrypt from 'bcrypt';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '../generated/prisma/client';
import type {
  LocationCheck,
  SampleStage,
  SampleStatus,
} from '../generated/prisma/enums';

if (process.env.DEMO_SEED !== '1') {
  throw new Error(
    'Refusing to run: this wipes the database. Set DEMO_SEED=1 to confirm.',
  );
}

const prisma = new PrismaClient({
  adapter: new PrismaPg({ connectionString: process.env.DATABASE_URL }),
});
const PASSWORD = process.env.DEMO_PASSWORD ?? 'MjkDemo2026!';
const STORAGE_DIR = resolve(process.env.STORAGE_DIR ?? './storage');

/* ------------------------------------------------------ deterministic rng */
// A fixed seed keeps re-runs identical, so screenshots and bug reports match.
let rngState = 20260802;
const rnd = () => {
  rngState = (rngState * 1103515245 + 12345) & 0x7fffffff;
  return rngState / 0x7fffffff;
};
const pick = <T>(xs: readonly T[]): T => xs[Math.floor(rnd() * xs.length)]!;
const int = (min: number, max: number) =>
  min + Math.floor(rnd() * (max - min + 1));
const chance = (p: number) => rnd() < p;
const daysAgo = (n: number) => new Date(Date.now() - n * 864e5);

/* ------------------------------------------------------------- demo names */
const FIRST = [
  'Aarav', 'Ananya', 'Rohan', 'Priya', 'Imran', 'Fatima', 'Vikram', 'Sneha',
  'Arjun', 'Meera', 'Sameer', 'Kavita', 'Rahul', 'Deepa', 'Nikhil', 'Pooja',
  'Farhan', 'Zoya', 'Suresh', 'Anjali', 'Karan', 'Neha', 'Aditya', 'Ritu',
];
const LAST = [
  'Sharma', 'Patil', 'Shaikh', 'Desai', 'Kulkarni', 'Iyer', 'Khan', 'Joshi',
  'Gaikwad', 'Mehta', 'Nair', 'Chavan', 'Ansari', 'Rane', 'Pawar', 'Bhosale',
];
const person = () => `${pick(FIRST)} ${pick(LAST)}`;
const phone = () => `9${int(100000000, 999999999)}`;
const slug = (s: string) => s.toLowerCase().replace(/[^a-z0-9]+/g, '.');

/* ------------------------------------------------- Mumbai wards (geography) */
const WARDS = [
  { name: 'Dadar', lat: 19.0176, lng: 72.8562 },
  { name: 'Goregoan', lat: 19.1663, lng: 72.8526 },
  { name: 'Malad', lat: 19.1874, lng: 72.8484 },
  { name: 'Andheri', lat: 19.1197, lng: 72.8464 },
  { name: 'Bandra', lat: 19.0596, lng: 72.8295 },
  { name: 'Kandivali', lat: 19.2095, lng: 72.8526 },
  { name: 'Borivali', lat: 19.2307, lng: 72.8567 },
  { name: 'Parel', lat: 18.9985, lng: 72.8399 },
];

const FACILITY_TYPES = ['PVTHF', 'PVTLAB', 'PVTCHEM'] as const;
const SPECIMENS = ['Sputum', 'Blood', 'Urine', 'CSF'];
const TEST_TYPES = ['CBNAAT', 'Culture DST', 'Microscopy', 'LPA', 'Chest X-ray'];
const DOC_TYPES: [string, number][] = [
  ['Nikshay form', 1], ['Prescription', 1], ['Lab report', 1], ['X-ray', 1],
  ['Consent form', 1], ['Follow-up sputum', 2], ['DBT proof', 2],
  ['Treatment card', 2],
];
const PATIENT_STATUSES = [
  'DIAGNOSED_NOT_ON_TREATMENT', 'ON_TREATMENT', 'TREATMENT_COMPLETED',
  'DIAGNOSED_NOT_ON_TREATMENT_CLOSED', 'Not Updated',
];
const DIAGNOSES = ['Pulmonary TB', 'Extra-pulmonary TB', 'MDR-TB', 'Presumptive TB'];
const YES_NO = ['Yes', 'No', 'Not Updated'];

/** A 1×1 JPEG — real bytes, so thumbnails and the lightbox have something to load. */
const PLACEHOLDER_JPEG = Buffer.from(
  '/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0a' +
    'HBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/wAALCAABAAEBAREA/8QAFAABAAAAAAAA' +
    'AAAAAAAAAAAACf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AKp//2Q==',
  'base64',
);

async function writePlaceholder(key: string) {
  const path = join(STORAGE_DIR, key);
  await mkdir(dirname(path), { recursive: true });
  await writeFile(path, PLACEHOLDER_JPEG);
}

/** Jitter a coordinate by up to ~`m` metres. */
const jitter = (lat: number, lng: number, m: number) => ({
  lat: lat + ((rnd() - 0.5) * m) / 111_320,
  lng: lng + ((rnd() - 0.5) * m) / (111_320 * Math.cos((lat * Math.PI) / 180)),
});

const haversineM = (
  a: { lat: number; lng: number },
  b: { lat: number; lng: number },
) => {
  const R = 6_371_000;
  const dLat = ((b.lat - a.lat) * Math.PI) / 180;
  const dLng = ((b.lng - a.lng) * Math.PI) / 180;
  const s =
    Math.sin(dLat / 2) ** 2 +
    Math.cos((a.lat * Math.PI) / 180) *
      Math.cos((b.lat * Math.PI) / 180) *
      Math.sin(dLng / 2) ** 2;
  return Math.round(2 * R * Math.asin(Math.sqrt(s)));
};

async function wipe() {
  // Child rows first — the schema only cascades in a few places.
  await prisma.$transaction([
    prisma.transportInvoiceItem.deleteMany(),
    prisma.transportInvoice.deleteMany(),
    prisma.courierPing.deleteMany(),
    prisma.sampleLeg.deleteMany(),
    prisma.sample.deleteMany(),
    prisma.courierAssignment.deleteMany(),
    prisma.visitPatient.deleteMany(),
    prisma.visitImage.deleteMany(),
    prisma.visit.deleteMany(),
    prisma.document.deleteMany(),
    prisma.documentType.deleteMany(),
    prisma.task.deleteMany(),
    prisma.patient.deleteMany(),
    prisma.facility.deleteMany(),
    prisma.specimen.deleteMany(),
    prisma.testType.deleteMany(),
    prisma.passwordToken.deleteMany(),
    prisma.auditLog.deleteMany(),
    prisma.userRegion.deleteMany(),
    prisma.regionEmail.deleteMany(),
    prisma.regionDistrict.deleteMany(),
    prisma.user.deleteMany(),
    prisma.region.deleteMany(),
  ]);
}

async function main() {
  console.log('Wiping…');
  await wipe();

  const hash = await bcrypt.hash(PASSWORD, 12);

  /* ------------------------------------------------------------- regions */
  const regions = new Map<string, number>();
  for (const w of WARDS) {
    const r = await prisma.region.create({
      data: {
        name: w.name,
        districts: { create: [{ district: w.name.toUpperCase() }] },
        emails: { create: [{ email: `${slug(w.name)}@demo.mjkngo.in` }] },
      },
    });
    regions.set(w.name, r.id);
  }
  // One unmapped district, so the "districts without a region" warning has
  // something to show — that screen matters and looks broken when it is empty.
  await prisma.patient.create({
    data: {
      nikshayId: '900000001',
      name: person(),
      phone: phone(),
      district: 'SION',
      status: 'active',
      patientStatus: 'ON_TREATMENT',
      diagnosis: pick(DIAGNOSES),
      diagnosisDate: daysAgo(int(30, 400)),
    },
  });

  /* --------------------------------------------------------------- users */
  const admins = await Promise.all(
    [
      ['Akbar Ali Sayyed', 'akbar.ali.sayyed@demo.mjkngo.in'],
      ['Rahul Mehta', 'rahul.mehta@demo.mjkngo.in'],
    ].map(([name, email]) =>
      prisma.user.create({
        data: {
          name: name!,
          email: email!,
          passwordHash: hash,
          role: 'ADMIN',
          isVerified: true,
        },
      }),
    ),
  );

  const staff: { id: string; email: string; name: string }[] = [];
  for (const w of WARDS) {
    const name = person();
    staff.push(
      await prisma.user.create({
        data: {
          name,
          email: `${slug(name)}@demo.mjkngo.in`,
          passwordHash: hash,
          role: 'STAFF',
          isVerified: true,
          regions: { create: [{ regionId: regions.get(w.name)! }] },
        },
      }),
    );
  }

  // Two accounts still awaiting approval, so the dashboard action queue is live.
  for (let i = 0; i < 2; i++) {
    const name = person();
    await prisma.user.create({
      data: {
        name,
        email: `${slug(name)}.new@demo.mjkngo.in`,
        passwordHash: hash,
        role: 'STAFF',
        isVerified: false,
      },
    });
  }

  const couriers: { id: string; email: string; name: string }[] = [];
  // The first courier is the account the demo is given from, so it is named
  // rather than generated.
  const courierNames = ['Rameez Shaikh', null, null];
  let courierIndex = 0;
  for (const wards of [['Dadar', 'Parel'], ['Goregoan', 'Malad'], ['Andheri', 'Bandra']]) {
    const name = courierNames[courierIndex++] ?? person();
    couriers.push(
      await prisma.user.create({
        data: {
          name,
          email: `${slug(name)}.courier@demo.mjkngo.in`,
          passwordHash: hash,
          role: 'COURIER',
          isVerified: true,
          regions: {
            create: wards.map((w) => ({ regionId: regions.get(w)! })),
          },
          courierAssignments: {
            create: wards.map((w) => ({ district: w.toUpperCase() })),
          },
        },
      }),
    );
  }
  console.log(
    `Users: ${admins.length} admin, ${staff.length} staff, ${couriers.length} courier`,
  );

  /* ---------------------------------------------------------- facilities */
  const NAME_A = ['Sunrise', 'Shree', 'Aastha', 'City', 'Nova', 'Prime', 'Care', 'Asha'];
  // The suffix follows the facility type, so a collection point is not called
  // "Lab" — during a demo that reads as a mistake in the data.
  const NAME_B: Record<string, string[]> = {
    PVTHF: ['Clinic', 'Polyclinic', 'Health Centre', 'Nursing Home'],
    PVTLAB: ['Lab', 'Diagnostics', 'Diagnostic Centre', 'Pathology'],
    PVTCHEM: ['Chemist', 'Medical Stores', 'Pharmacy'],
  };
  let hfid = 700001;
  const facilities: {
    hfid: number;
    district: string;
    type: string;
    lat: number;
    lng: number;
  }[] = [];

  // Two sites with the same name in the same ward is a live-demo trap: you
  // search, get two identical rows, and pick the wrong one.
  const usedNames = new Set<string>();
  for (const w of WARDS) {
    for (let i = 0; i < 12; i++) {
      const type = FACILITY_TYPES[i % 3]!;
      let name = '';
      for (let tries = 0; tries < 40; tries++) {
        name = `${pick(NAME_A)} ${pick(NAME_B[type]!)}, ${w.name}`.toUpperCase();
        if (!usedNames.has(name)) break;
      }
      usedNames.add(name);

      const pos = jitter(w.lat, w.lng, 3500);
      // Only sites a courier has already visited have coordinates — the rest are
      // waiting on first arrival, which is exactly the real state of the data.
      //
      // Dadar is the ward the demo script walks through, so its first three
      // sites are pinned rather than left to chance: a collection point and a
      // lab that both verify, and a second collection point with no location so
      // the "first arrival sets it" behaviour can be shown.
      const known =
        w.name === 'Dadar' && i < 4 ? i < 2 : w.name === 'Dadar' && i === 3 ? false : chance(0.6);
      await prisma.facility.create({
        data: {
          hfid,
          // Locality in the name, as the real registry does — it also keeps
          // "CITY LAB" in two wards from looking like the same site.
          name,
          address: `${int(1, 120)}, ${pick(NAME_A)} Road, ${w.name}`,
          contact: phone(),
          type,
          district: w.name.toUpperCase(),
          tbUnitName: `${w.name.toUpperCase()} TB UNIT`,
          contactPersonName: person(),
          contactPersonDesignation: pick(['Doctor', 'Pharmacist', 'Lab technician']),
          latitude: known ? pos.lat : null,
          longitude: known ? pos.lng : null,
          locationSetAt: known ? daysAgo(int(5, 90)) : null,
        },
      });
      facilities.push({ hfid, district: w.name.toUpperCase(), type, ...{ lat: pos.lat, lng: pos.lng } });
      hfid++;
    }
  }
  console.log(`Facilities: ${facilities.length}`);

  /* ------------------------------------------------- masters + doc types */
  await prisma.specimen.createMany({ data: SPECIMENS.map((name) => ({ name })) });
  await prisma.testType.createMany({ data: TEST_TYPES.map((name) => ({ name })) });
  const docTypes = await Promise.all(
    DOC_TYPES.map(([name, group]) =>
      prisma.documentType.create({ data: { name, group } }),
    ),
  );
  const specimens = await prisma.specimen.findMany();
  const testTypes = await prisma.testType.findMany();

  /* ------------------------------------------------------------ patients */
  const patients: { nikshayId: string; district: string }[] = [];
  let nik = 240000001;
  for (const w of WARDS) {
    for (let i = 0; i < 22; i++) {
      const id = String(nik++);
      await prisma.patient.create({
        data: {
          nikshayId: id,
          episodeId: chance(0.7) ? String(int(500000, 999999)) : null,
          name: person(),
          phone: phone(),
          district: w.name.toUpperCase(),
          diagnosis: pick(DIAGNOSES),
          status: chance(0.12) ? 'missing' : 'active',
          patientStatus: pick(PATIENT_STATUSES),
          diagnosisDate: daysAgo(int(10, 700)),
          facilityPhi: `${w.name.toUpperCase()} PHI`,
          dbt: pick(YES_NO),
          dm: pick(YES_NO),
          hiv: pick(YES_NO),
          udst: pick(YES_NO),
          contactTracing: pick(YES_NO),
        },
      });
      patients.push({ nikshayId: id, district: w.name.toUpperCase() });
    }
  }
  console.log(`Patients: ${patients.length + 1}`);

  /* ----------------------------------------------------------- documents */
  let docs = 0;
  for (const p of patients) {
    if (!chance(0.55)) continue;
    const owner =
      staff.find((s) => s.email.includes(slug(p.district.toLowerCase()))) ??
      pick(staff);
    for (let i = 0; i < int(1, 3); i++) {
      const key = `patients/${p.nikshayId}/${randomUUID()}.jpg`;
      await writePlaceholder(key);
      await prisma.document.create({
        data: {
          patientId: p.nikshayId,
          uploaderId: owner.id,
          regionId: regions.get(
            WARDS.find((w) => w.name.toUpperCase() === p.district)!.name,
          ),
          typeId: pick(docTypes).id,
          fileType: 'IMAGE',
          s3Key: key,
          createdAt: daysAgo(int(1, 200)),
        },
      });
      docs++;
    }
  }
  console.log(`Documents: ${docs}`);

  /* -------------------------------------------------------------- visits */
  let visits = 0;
  for (const s of staff) {
    for (let i = 0; i < int(3, 8); i++) {
      const f = pick(facilities);
      const v = await prisma.visit.create({
        data: {
          staffId: s.id,
          facilityId: f.hfid,
          doctorName: `Dr ${person()}`,
          reason: pick([
            'Monthly follow-up',
            'Nikshay registration support',
            'Sample collection drive',
            'Treatment adherence check',
          ]),
          isVisited: true,
          isPresent: chance(0.8),
          visitedAt: daysAgo(int(1, 120)),
        },
      });
      const key = `visits/${v.id}/${randomUUID()}.jpg`;
      await writePlaceholder(key);
      await prisma.visitImage.create({ data: { visitId: v.id, s3Key: key } });
      visits++;
    }
  }
  console.log(`Visits: ${visits}`);

  /* --------------------------------------------------------------- tasks */
  const TASKS = [
    'Call patient for follow-up sputum',
    'Collect DBT bank details',
    'Verify Nikshay ID with the TB unit',
    'Schedule contact tracing visit',
    'Upload treatment card',
    'Chase pending lab report',
  ];
  let tasks = 0;
  for (const s of staff) {
    for (let i = 0; i < int(2, 5); i++) {
      await prisma.task.create({
        data: {
          userId: s.id,
          name: pick(TASKS),
          dueDate: chance(0.6) ? daysAgo(-int(1, 20)) : null,
          isDone: chance(0.4),
          createdAt: daysAgo(int(1, 45)),
        },
      });
      tasks++;
    }
  }
  console.log(`Tasks: ${tasks}`);

  /* ----------------------------------------------------------- transport */
  const STAGES: SampleStage[] = [
    'COLLECT_FROM_POINT',
    'SUBMIT_TO_LAB',
    'COLLECT_REPORT_FROM_LAB',
    'SUBMIT_REPORT_TO_POINT',
  ];
  const STATUS_BY_STAGES: SampleStatus[] = [
    'COLLECTED',
    'AT_LAB',
    'REPORT_COLLECTED',
    'COMPLETED',
  ];

  let sampleNo = 1;
  let samples = 0;
  let flagged = 0;

  for (const courier of couriers) {
    const assigned = await prisma.courierAssignment.findMany({
      where: { userId: courier.id },
    });
    for (const a of assigned) {
      const points = facilities.filter(
        (f) => f.district === a.district && f.type === 'PVTHF',
      );
      const labs = facilities.filter(
        (f) => f.district === a.district && f.type === 'PVTLAB',
      );
      if (!points.length || !labs.length) continue;

      for (let i = 0; i < 6; i++) {
        const point = pick(points);
        const lab = pick(labs);
        const patient = pick(patients.filter((p) => p.district === a.district));
        // How far the run got: most are finished, a few are still moving.
        const done = chance(0.7) ? 4 : int(1, 3);
        const startedAt = daysAgo(int(1, 40));

        const legPositions = [point, lab, lab, point];
        let gpsMetres = 0;
        for (let s = 1; s < done; s++) {
          gpsMetres += haversineM(
            { lat: legPositions[s - 1]!.lat, lng: legPositions[s - 1]!.lng },
            { lat: legPositions[s]!.lat, lng: legPositions[s]!.lng },
          );
        }
        // Roads are not straight lines.
        gpsMetres = Math.round(gpsMetres * 1.35);

        const sample = await prisma.sample.create({
          data: {
            qrCode: `MJK${String(sampleNo++).padStart(4, '0')}Demo`,
            nikshayId: chance(0.8) ? patient?.nikshayId : null,
            patientName: person(),
            patientType: chance(0.6) ? 'PRIVATE' : 'PUBLIC',
            testFor: chance(0.7) ? 'DIAGNOSIS' : 'TREATMENT',
            sampleCount: int(1, 3),
            specimenId: pick(specimens).id,
            testTypeId: pick(testTypes).id,
            collectionPointId: point.hfid,
            labId: lab.hfid,
            district: a.district,
            status: STATUS_BY_STAGES[done - 1]!,
            gpsDistanceM: done === 4 ? gpsMetres : null,
            courierId: courier.id,
            createdAt: startedAt,
          },
        });

        let odometer = int(12000, 48000);
        for (let s = 0; s < done; s++) {
          const site = legPositions[s]!;
          // One stage in seven fails its check, so the verification trail and the
          // "Check" badge have real examples behind them.
          const bad = chance(0.14);
          const verdict: LocationCheck = bad
            ? pick(['OUT_OF_RANGE', 'STALE', 'INACCURATE', 'MOCKED'] as const)
            : 'VERIFIED';
          if (bad) flagged++;
          const at = jitter(site.lat, site.lng, bad ? 4000 : 120);
          const occurredAt = new Date(startedAt.getTime() + s * 5400_000);
          odometer += int(3, 18);

          await prisma.sampleLeg.create({
            data: {
              sampleId: sample.id,
              stage: STAGES[s]!,
              facilityId: s === 1 || s === 2 ? lab.hfid : point.hfid,
              courierId: courier.id,
              odometerKm: odometer,
              temperatureC: (2 + rnd() * 6).toFixed(1),
              latitude: at.lat,
              longitude: at.lng,
              accuracyM: bad && verdict === 'INACCURATE' ? int(200, 900) : int(4, 40),
              address: `Near ${pick(NAME_A)} Road, ${a.district}`,
              locationCheck: verdict,
              distanceM: haversineM(at, { lat: site.lat, lng: site.lng }),
              geofenceOverridden: bad && chance(0.5),
              ackName: person(),
              ackDesignation: pick(['Lab technician', 'Doctor', 'Pharmacist']),
              occurredAt,
            },
          });

          // Breadcrumbs between this stage and the next.
          for (let k = 0; k < 6; k++) {
            const next = legPositions[Math.min(s + 1, 3)]!;
            const t = k / 6;
            const pos = jitter(
              site.lat + (next.lat - site.lat) * t,
              site.lng + (next.lng - site.lng) * t,
              150,
            );
            await prisma.courierPing.create({
              data: {
                courierId: courier.id,
                sampleId: sample.id,
                latitude: pos.lat,
                longitude: pos.lng,
                accuracyM: int(5, 35),
                capturedAt: new Date(occurredAt.getTime() + k * 300_000),
                speedMps: rnd() * 12,
              },
            });
          }
        }
        samples++;
      }
    }
  }
  console.log(`Transport: ${samples} runs, ${flagged} flagged stages`);

  console.log('\nSign in with any of these (password below):');
  for (const a of admins) console.log(`  admin   ${a.email}`);
  console.log(`  staff   ${staff[0]!.email}`);
  console.log(`  courier ${couriers[0]!.email}`);
  console.log(`\n  password: ${PASSWORD}`);
}

main()
  .catch((e) => {
    console.error(e);
    process.exit(1);
  })
  .finally(() => prisma.$disconnect());
