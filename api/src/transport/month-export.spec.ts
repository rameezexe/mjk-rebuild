import { PassThrough, Readable } from 'node:stream';
import JSZip from 'jszip';
import { MonthExportService } from './month-export.service';

// The generated Prisma client does not load under jest; faked below.
jest.mock('../prisma/prisma.service', () => ({ PrismaService: class {} }));

/** The monthly ZIP: the CSV plus one PDF per patient with their whole record. */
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

/** A real 1x1 JPEG and PNG, so the PDF embeds them as it would a photo. */
const JPEG = Buffer.from(
  '/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////wgALCAABAAEBAREA/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQABPxA=',
  'base64',
);
const PNG = Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
  'base64',
);

function service(rows: object[], samples: object[], broken: string[] = []) {
  const prisma = { sample: { findMany: jest.fn().mockResolvedValue(samples) } };
  const storage = {
    getStream: jest.fn((key: string) =>
      broken.includes(key)
        ? Promise.reject(new Error('NoSuchKey'))
        : Promise.resolve(Readable.from([key.endsWith('.png') ? PNG : JPEG])),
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

const leg = (round: number, stage: string, over: object = {}) => ({
  stage,
  round,
  occurredAt: new Date('2026-11-03T05:00:00Z'),
  temperatureC: 4,
  latitude: 19.07,
  longitude: 72.87,
  accuracyM: 12,
  address: null,
  locationCheck: 'VERIFIED',
  distanceM: null,
  geofenceOverridden: true,
  ackName: 'Ramesh',
  ackDesignation: 'Father',
  boxPhotoKey: null,
  samplePhotoKey: null,
  ackSignatureKey: null,
  annexurePhotoKeys: [] as string[],
  courier: { name: 'Rider' },
  ...over,
});

const sample = {
  qrCode: '0001-ETBIC-MUM/2026',
  patientName: 'முருகன் Aarav',
  nikshayId: null,
  projectId: '0001-ETBIC-MUM',
  city: 'MUMBAI',
  tbDistrict: 'Mumbai',
  district: null,
  sex: 'MALE',
  ageYears: 1,
  ageMonths: 4,
  patientType: 'PUBLIC',
  testFor: null,
  pickupKind: 'HOUSE',
  pickupName: null,
  createdAt: new Date('2026-11-03T05:00:00Z'),
  formPhotoKey: null,
  formPhotoKeys: ['samples/s1/form-a.jpg', 'samples/s1/form-b.jpg'],
  annexurePhotoKey: null,
  courier: { name: 'Rider' },
  irlLab: { name: 'IRL Mumbai' },
  lab: null,
  collectionPoint: null,
  legs: [
    leg(1, 'COLLECT_FROM_POINT', {
      boxPhotoKey: 'samples/s1/box1.jpg',
      ackSignatureKey: 'samples/s1/sig1.png',
      annexurePhotoKeys: ['samples/s1/ann1.jpg'],
    }),
    leg(1, 'SUBMIT_TO_LAB', { boxPhotoKey: 'samples/s1/labbox1.jpg' }),
    leg(2, 'COLLECT_FROM_POINT', { boxPhotoKey: 'samples/s1/box2.jpg' }),
  ],
  labels: [
    {
      code: '0001-ETBIC-MUM/ST-1/2026',
      specimenKind: 'STOOL_1',
      round: 1,
      claimedAt: new Date('2026-11-03T05:00:00Z'),
      claimedBy: { name: 'Rider' },
    },
  ],
  repeats: [
    {
      labelCode: '0001-ETBIC-MUM/ST-1/2026',
      note: 'Leaked',
      round: 2,
      collectedAt: new Date('2026-12-02T05:00:00Z'),
      collectedBy: { name: 'Second' },
      label: { specimenKind: 'STOOL_1' },
    },
  ],
};

/** Pages and images in a PDF, read from its object dictionaries. */
function pdfShape(pdf: Buffer) {
  const text = pdf.toString('latin1');
  return {
    pages: (text.match(/\/Type \/Page\b/g) ?? []).length,
    images: (text.match(/\/Subtype \/Image/g) ?? []).length,
  };
}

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

  it('one PDF per patient and the CSV; no loose photos', async () => {
    const { svc, samplesSvc } = service([row({})], [sample]);
    const zip = await unzip(svc, '2026-11');
    expect(samplesSvc.dashboardReport).toHaveBeenCalledWith(
      '2026-11-01',
      '2026-11-30',
    );
    expect(Object.keys(zip.files).sort()).toEqual([
      'MJK-samples-2026-11.csv',
      'Mumbai/0001-ETBIC-MUM-2026.pdf',
    ]);
  });

  it("the PDF holds the month's trip with its photos inline", async () => {
    const { svc, storage } = service([row({})], [sample]);
    const zip = await unzip(svc, '2026-11');
    const pdf = await zip
      .file('Mumbai/0001-ETBIC-MUM-2026.pdf')!
      .async('nodebuffer');
    expect(pdf.subarray(0, 5).toString()).toBe('%PDF-');
    // Trip 1 only: collection box + signature, lab box, annexure, two
    // referral-form pages. Trip 2 (December) is not read at all.
    const read = storage.getStream.mock.calls.map((c) => c[0]);
    expect(read).not.toContain('samples/s1/box2.jpg');
    expect(read).toHaveLength(6);
    const shape = pdfShape(pdf);
    // 6 photos, plus the transparent PNG signature's alpha mask.
    expect(shape.images).toBe(7);
    // The record, then the annexure and two form pages a page each.
    expect(shape.pages).toBeGreaterThanOrEqual(4);
  });

  it('a later trip brings its repeat, not the first visit documents', async () => {
    const { svc, storage } = service(
      [row({ trip: 2, repeat: true })],
      [sample],
    );
    const zip = await unzip(svc, '2026-12');
    expect(zip.file('Mumbai/0001-ETBIC-MUM-2026.pdf')).not.toBeNull();
    expect(storage.getStream.mock.calls.map((c) => c[0])).toEqual([
      'samples/s1/box2.jpg',
    ]);
  });

  it('the CSV quotes commas and names the PDF', async () => {
    const { svc } = service([row({ repeat: true })], [sample]);
    const zip = await unzip(svc, '2026-11');
    const csv = await zip.file('MJK-samples-2026-11.csv')!.async('string');
    const [head, line] = csv.split('\r\n');
    expect(head.endsWith('Patient record (PDF)')).toBe(true);
    expect(line).toContain('"Aarav, Jr"');
    expect(line).toContain('Stool 1 (repeat)');
    expect(line).toContain('2026-11-03 10:30');
    expect(line.endsWith('Mumbai/0001-ETBIC-MUM-2026.pdf')).toBe(true);
  });

  it('a photo that cannot be read leaves a blank box and a note', async () => {
    const { svc } = service([row({})], [sample], ['samples/s1/box1.jpg']);
    const zip = await unzip(svc, '2026-11');
    const pdf = await zip
      .file('Mumbai/0001-ETBIC-MUM-2026.pdf')!
      .async('nodebuffer');
    expect(pdfShape(pdf).images).toBe(6); // 5 photos + signature mask
    const missing = await zip.file('MISSING.txt')!.async('string');
    expect(missing).toContain('samples/s1/box1.jpg');
  });

  it('PDFs go in city folders; the CSV is ordered Mumbai, Delhi, Chennai', async () => {
    const chn = { ...sample, qrCode: '0002-ETBIC-CHN/2026', city: 'CHENNAI' };
    const del = { ...sample, qrCode: '0003-ETBIC-DEL/2026', city: null };
    const { svc } = service(
      [
        row({ qrCode: chn.qrCode, city: 'CHENNAI' }),
        row({ qrCode: del.qrCode, city: null }),
        row({}),
      ],
      [chn, del, sample],
    );
    const zip = await unzip(svc, '2026-11');
    expect(Object.keys(zip.files).sort()).toEqual([
      'Chennai/0002-ETBIC-CHN-2026.pdf',
      // No city on the record: the serial says Delhi.
      'Delhi/0003-ETBIC-DEL-2026.pdf',
      'MJK-samples-2026-11.csv',
      'Mumbai/0001-ETBIC-MUM-2026.pdf',
    ]);
    const csv = await zip.file('MJK-samples-2026-11.csv')!.async('string');
    expect(
      csv
        .split('\r\n')
        .slice(1)
        .map((l) => l.split(',')[1]),
    ).toEqual([
      '0001-ETBIC-MUM/2026',
      '0003-ETBIC-DEL/2026',
      '0002-ETBIC-CHN/2026',
    ]);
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
    expect(zip.file('2026-11/Mumbai/0001-ETBIC-MUM-2026.pdf')).not.toBeNull();
  });

  it('one download at a time', async () => {
    const { svc } = service([row({})], [sample]);
    const parts = await svc.planRange('2026-11', '2026-11');
    const first = svc.write('a', parts, new PassThrough().resume());
    await expect(
      svc.write('b', parts, new PassThrough().resume()),
    ).rejects.toThrow('Another download');
    await first;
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
