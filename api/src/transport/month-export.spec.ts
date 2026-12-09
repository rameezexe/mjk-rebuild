import { PassThrough, Readable } from 'node:stream';
import JSZip from 'jszip';
import { MonthExportService } from './month-export.service';

// The generated Prisma client does not load under jest; faked below.
jest.mock('../prisma/prisma.service', () => ({ PrismaService: class {} }));

/** The monthly ZIP (2026-12-09): the CSV plus each patient's photos. */
const row = (over: object) => ({
  qrCode: '0001-ETBIC-MUM/2026',
  trip: 1,
  trips: 1,
  patientName: 'Aarav, Jr',
  nikshayId: null,
  projectId: null,
  city: 'MUMBAI',
  district: 'Mumbai',
  sex: 'MALE',
  ageYears: 1,
  ageMonths: 4,
  patientType: 'PUBLIC',
  testFor: null,
  specimenOther: null,
  status: 'AT_LAB',
  collectedOn: new Date('2026-11-03T05:00:00Z'),
  submittedOn: null,
  courier: 'Rider',
  lab: 'IRL',
  pickup: null,
  pickupKind: 'HOUSE',
  collectLatitude: null,
  collectLongitude: null,
  collectTempC: 4,
  labTempC: null,
  tube: '0001-ETBIC-MUM/ST-1/2026',
  specimen: 'STOOL_1',
  repeat: false,
  ...over,
});

function service(rows: object[], samples: object[], broken: string[] = []) {
  const prisma = { sample: { findMany: jest.fn().mockResolvedValue(samples) } };
  const storage = {
    getStream: jest.fn((key: string) =>
      broken.includes(key)
        ? Promise.reject(new Error('NoSuchKey'))
        : Promise.resolve(Readable.from([Buffer.from(`photo:${key}`)])),
    ),
  };
  const samplesSvc = {
    dashboardReport: jest.fn().mockResolvedValue({
      patients: rows,
      specimens: [{ key: 'STOOL_1', label: 'Stool 1' }],
    }),
  };
  return {
    storage,
    svc: new MonthExportService(
      prisma as never,
      storage as never,
      samplesSvc as never,
    ),
    samplesSvc,
  };
}

const sample = {
  qrCode: '0001-ETBIC-MUM/2026',
  formPhotoKey: null,
  formPhotoKeys: ['samples/s1/form-a.jpg', 'samples/s1/form-b.jpg'],
  annexurePhotoKey: null,
  legs: [
    {
      round: 1,
      stage: 'COLLECT_FROM_POINT',
      boxPhotoKey: 'samples/s1/box1.jpg',
      samplePhotoKey: null,
      ackSignatureKey: 'samples/s1/sig1.png',
      annexurePhotoKeys: ['samples/s1/ann1.jpg'],
    },
    {
      round: 2,
      stage: 'COLLECT_FROM_POINT',
      boxPhotoKey: 'samples/s1/box2.jpg',
      samplePhotoKey: null,
      ackSignatureKey: null,
      annexurePhotoKeys: [],
    },
  ],
};

async function unzip(svc: MonthExportService, from: string, to = from) {
  const out = new PassThrough();
  const chunks: Buffer[] = [];
  out.on('data', (c: Buffer) => chunks.push(c));
  const done = new Promise((r) => out.on('end', r));
  await svc.write(`${from}..${to}`, await svc.planRange(from, to), out);
  await done;
  return JSZip.loadAsync(Buffer.concat(chunks));
}

describe('month export', () => {
  it('month bounds, including a short February', () => {
    expect(MonthExportService.range('2026-02')).toEqual({
      from: '2026-02-01',
      to: '2026-02-28',
    });
    expect(() => MonthExportService.range('2026-13')).toThrow('2026-11');
  });

  it("only the month's trips: trip 2 was another month", async () => {
    const { svc, samplesSvc } = service([row({})], [sample]);
    const zip = await unzip(svc, '2026-11');
    expect(samplesSvc.dashboardReport).toHaveBeenCalledWith(
      '2026-11-01',
      '2026-11-30',
    );
    expect(Object.keys(zip.files).sort()).toEqual([
      '0001-ETBIC-MUM-2026/referral-form-1.jpg',
      '0001-ETBIC-MUM-2026/referral-form-2.jpg',
      '0001-ETBIC-MUM-2026/trip-1/annexure-1.jpg',
      '0001-ETBIC-MUM-2026/trip-1/collection-box.jpg',
      '0001-ETBIC-MUM-2026/trip-1/collection-signature.png',
      'MJK-samples-2026-11.csv',
    ]);
    expect(
      await zip
        .file('0001-ETBIC-MUM-2026/trip-1/collection-box.jpg')!
        .async('string'),
    ).toBe('photo:samples/s1/box1.jpg');
  });

  it('the CSV quotes commas and points at the folder', async () => {
    const { svc } = service([row({ repeat: true })], [sample]);
    const zip = await unzip(svc, '2026-11');
    const csv = await zip.file('MJK-samples-2026-11.csv')!.async('string');
    const line = csv.split('\r\n')[1];
    expect(line).toContain('"Aarav, Jr"');
    expect(line).toContain('Stool 1 (repeat)');
    expect(line).toContain('2026-11-03 10:30');
    expect(line.endsWith('0001-ETBIC-MUM-2026/trip-1')).toBe(true);
  });

  it('a photo that cannot be read is listed, not fatal', async () => {
    const { svc } = service([row({})], [sample], ['samples/s1/box1.jpg']);
    const zip = await unzip(svc, '2026-11');
    expect(
      zip.file('0001-ETBIC-MUM-2026/trip-1/collection-box.jpg'),
    ).toBeNull();
    const missing = await zip.file('MISSING.txt')!.async('string');
    expect(missing).toContain('trip-1/collection-box.jpg');
  });

  it('a range lists every month, across a new year, up to twelve', () => {
    expect(MonthExportService.months('2025-11', '2026-02')).toEqual([
      '2025-11',
      '2025-12',
      '2026-01',
      '2026-02',
    ]);
    expect(MonthExportService.months('2026-01', '2026-12')).toHaveLength(12);
    expect(() => MonthExportService.months('2026-01', '2027-01')).toThrow(
      'at most 12',
    );
    expect(() => MonthExportService.months('2026-11', '2026-10')).toThrow(
      'must not be after',
    );
  });

  it('several months: a folder and a CSV each', async () => {
    const { svc, samplesSvc } = service([row({})], [sample]);
    const zip = await unzip(svc, '2026-10', '2026-11');
    expect(samplesSvc.dashboardReport).toHaveBeenCalledTimes(2);
    expect(zip.file('2026-10/MJK-samples-2026-10.csv')).not.toBeNull();
    expect(zip.file('2026-11/MJK-samples-2026-11.csv')).not.toBeNull();
    expect(
      zip.file('2026-11/0001-ETBIC-MUM-2026/trip-1/collection-box.jpg'),
    ).not.toBeNull();
  });

  it('one download at a time', async () => {
    const { svc } = service([row({})], [sample]);
    const parts = await svc.planRange('2026-11', '2026-11');
    const first = svc.write('a', parts, new PassThrough().resume());
    await expect(
      svc.write('b', parts, new PassThrough().resume()),
    ).rejects.toThrow('Another download');
    await first;
    // Free again once the first has finished.
    await expect(
      svc.write('c', parts, new PassThrough().resume()),
    ).resolves.toBeUndefined();
  });

  it('a cancelled download stops reading photos', async () => {
    const { svc, storage } = service([row({})], [sample]);
    const parts = await svc.planRange('2026-11', '2026-11');
    const stop = new AbortController();
    stop.abort();
    await svc.write('x', parts, new PassThrough().resume(), stop.signal);
    expect(storage.getStream).not.toHaveBeenCalled();
    expect(svc.inProgress).toBe(false);
  });

  it('an empty month is just the header row', async () => {
    const { svc } = service([], []);
    const zip = await unzip(svc, '2026-11');
    expect(Object.keys(zip.files)).toEqual(['MJK-samples-2026-11.csv']);
  });
});
