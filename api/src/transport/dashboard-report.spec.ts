import { SamplesService } from './samples.service';

// The generated Prisma client does not load under jest; the report only calls
// two findMany methods, faked below.
jest.mock('../prisma/prisma.service', () => ({ PrismaService: class {} }));

/** An Indian-time instant, e.g. ist('2026-11-13 10:00'). */
const ist = (s: string) => new Date(`${s.replace(' ', 'T')}:00.000+05:30`);

const base = {
  patientName: 'Test',
  nikshayId: null,
  projectId: null,
  district: null,
  tbDistrict: 'Mumbai',
  specimenOther: null,
  sex: 'MALE',
  ageYears: 4,
  ageMonths: null,
  patientType: 'PUBLIC',
  testFor: null,
  pickupKind: 'HOUSE',
  pickupName: null,
  courier: { name: 'Rider' },
  irlLab: { name: 'IRL Mumbai' },
  collectionPoint: null,
  repeats: [] as unknown[],
};
const leg = (stage: string, round: number, at: string, temp?: number) => ({
  stage,
  round,
  occurredAt: ist(at),
  temperatureC: temp ?? null,
  latitude: null,
  longitude: null,
  courier: { name: 'Rider' },
});
const tube = (code: string, kind: string, round: number, at: string) => ({
  code,
  specimenKind: kind,
  round,
  claimedAt: ist(at),
  claimedBy: { name: 'Rider' },
});

/**
 * 0002-ETBIC-MUM: first visit 12 Nov (2 swabs, at the lab that day), follow up
 * 13 Nov (6 tubes, at the lab the next morning).
 */
const repeatPatient = {
  ...base,
  qrCode: '0002-ETBIC-MUM/2026',
  city: 'MUMBAI',
  status: 'COMPLETED',
  specimenKinds: ['SWAB_1', 'SWAB_2', 'STOOL_1', 'STOOL_2'],
  createdAt: ist('2026-11-12 09:00'),
  currentRound: 2,
  legs: [
    leg('COLLECT_FROM_POINT', 1, '2026-11-12 09:00', 6.5),
    leg('SUBMIT_TO_LAB', 1, '2026-11-12 14:00', 8.5),
    leg('COLLECT_FROM_POINT', 2, '2026-11-13 10:00'),
    leg('SUBMIT_TO_LAB', 2, '2026-11-14 09:00'),
  ],
  labels: [
    tube('0002-ETBIC-MUM/2026/SW1', 'SWAB_1', 1, '2026-11-12 09:05'),
    tube('0002-ETBIC-MUM/2026/SW2', 'SWAB_2', 1, '2026-11-12 09:05'),
    tube('0002-ETBIC-MUM/2026/ST1', 'STOOL_1', 2, '2026-11-13 10:05'),
    tube('0002-ETBIC-MUM/2026/ST2', 'STOOL', 2, '2026-11-13 10:05'),
    tube('0002-ETBIC-MUM/2026/ST3', 'STOOL_2', 2, '2026-11-13 10:05'),
    tube('0002-ETBIC-MUM/2026/ST4', 'STOOL_3', 2, '2026-11-13 10:05'),
    tube('0002-ETBIC-MUM/2026/SW3', 'SWAB_3', 2, '2026-11-13 10:05'),
    tube('0002-ETBIC-MUM/2026/SW4', 'SWAB_4', 2, '2026-11-13 10:05'),
  ],
};

/** An old MJK-coded sample: no tube labels, one trip, still with the rider. */
const mjkCoded = {
  ...base,
  qrCode: 'MJK-0001',
  city: 'DELHI',
  tbDistrict: 'Delhi',
  sex: 'FEMALE',
  status: 'COLLECTED',
  specimenKinds: ['SPUTUM', 'STOOL'],
  createdAt: ist('2026-11-13 11:00'),
  currentRound: 1,
  legs: [leg('COLLECT_FROM_POINT', 1, '2026-11-13 11:00')],
  labels: [],
};

function report(from?: string, to?: string, extra: object[] = []) {
  const prisma = {
    programmeCity: {
      findMany: jest
        .fn()
        .mockResolvedValue([
          { name: 'CHENNAI' },
          { name: 'DELHI' },
          { name: 'MUMBAI' },
        ]),
    },
    sample: {
      findMany: jest
        .fn()
        .mockResolvedValue([repeatPatient, mjkCoded, ...extra]),
    },
  };
  const service = new SamplesService(prisma as never, {} as never, {} as never);
  return service.dashboardReport(from, to);
}

const city = (r: Awaited<ReturnType<typeof report>>, name: string) =>
  r.cityRows.find((c) => c.city === name)!;

describe('dashboardReport counts trips', () => {
  it('13 Nov: the follow up with its 6 tubes, not the first visit', async () => {
    const r = await report('2026-11-13', '2026-11-13');
    const mum = city(r, 'MUMBAI');
    expect(mum).toMatchObject({
      collected: 1,
      newParticipants: 0,
      followUps: 1,
      submitted: 1,
    });
    expect(mum.specimens).toMatchObject({
      STOOL_1: 2, // 'STOOL' is the legacy spelling of STOOL_1
      STOOL_2: 1,
      STOOL_3: 1,
      SWAB_3: 1,
      SWAB_4: 1,
      SWAB_1: 0,
      SWAB_2: 0,
    });
    expect(r.patients.filter((p) => p.qrCode.startsWith('0002')).length).toBe(
      6,
    );
  });

  it('12 Nov: the first visit with its 2 swabs', async () => {
    const r = await report('2026-11-12', '2026-11-12');
    const mum = city(r, 'MUMBAI');
    expect(mum).toMatchObject({
      collected: 1,
      newParticipants: 1,
      followUps: 0,
      submitted: 1,
    });
    expect(mum.specimens).toMatchObject({ SWAB_1: 1, SWAB_2: 1, STOOL_1: 0 });
  });

  it('no filter: every trip; MJK codes fall back to specimenKinds', async () => {
    const r = await report();
    expect(city(r, 'MUMBAI')).toMatchObject({
      collected: 2,
      newParticipants: 1,
      followUps: 1,
      submitted: 2,
    });
    expect(city(r, 'DELHI')).toMatchObject({
      collected: 1,
      newParticipants: 1,
      submitted: 0,
    });
    expect(city(r, 'DELHI').specimens).toMatchObject({ SPUTUM: 1, STOOL_1: 1 });
    expect(city(r, 'CHENNAI').collected).toBe(0);
    expect(r.labRows.find((l) => l.lab === 'IRL Mumbai')).toMatchObject({
      collected: 3,
      newParticipants: 2,
      followUps: 1,
      submitted: 2,
    });
  });

  it('demographics count each patient once', async () => {
    const r = await report();
    expect(r.demographics.patientType.PUBLIC).toBe(2);
    expect(r.demographics.ageSex).toEqual([
      { band: '3–5', male: 1, female: 1, other: 0 },
    ]);
  });

  it('trend: collected on the collect day, submitted on the lab day', async () => {
    const r = await report('2026-11-13', '2026-11-14');
    expect(r.trend).toEqual([
      { date: '2026-11-13', collected: 2, submitted: 0 },
      { date: '2026-11-14', collected: 0, submitted: 1 },
    ]);
  });
});

describe('dashboardReport repeats', () => {
  /** Stool 1 rejected by the lab after trip 1, collected again on trip 2. */
  const redo = {
    ...base,
    qrCode: '0003-ETBIC-CHN/2026',
    city: 'CHENNAI',
    tbDistrict: 'Chennai',
    status: 'COMPLETED',
    specimenKinds: ['STOOL_1', 'SWAB_1'],
    createdAt: ist('2026-11-20 09:00'),
    currentRound: 2,
    legs: [
      leg('COLLECT_FROM_POINT', 1, '2026-11-20 09:00'),
      leg('SUBMIT_TO_LAB', 1, '2026-11-20 13:00'),
      leg('COLLECT_FROM_POINT', 2, '2026-11-22 10:00'),
    ],
    labels: [
      tube('0003-ETBIC-CHN/2026/ST1', 'STOOL_1', 1, '2026-11-20 09:05'),
      tube('0003-ETBIC-CHN/2026/SW1', 'SWAB_1', 1, '2026-11-20 09:05'),
    ],
    repeats: [
      {
        labelCode: '0003-ETBIC-CHN/2026/ST1',
        round: 2,
        collectedAt: ist('2026-11-22 10:01'),
        collectedBy: { name: 'Second Rider' },
        label: { specimenKind: 'STOOL_1' },
      },
    ],
  };

  it('a repeat is its own marked row, not a second Stool 1 in the tally', async () => {
    const r = await report('2026-11-22', '2026-11-22', [redo]);
    const chn = city(r, 'CHENNAI');
    expect(chn).toMatchObject({ collected: 1, followUps: 1, submitted: 0 });
    expect(chn.specimens).toMatchObject({ STOOL_1: 0, SWAB_1: 0 });
    const rows = r.patients.filter((p) => p.qrCode === redo.qrCode);
    expect(rows).toEqual([
      expect.objectContaining({
        trip: 2,
        tube: '0003-ETBIC-CHN/2026/ST1',
        specimen: 'STOOL_1',
        repeat: true,
        courier: 'Rider', // the collect leg's rider wins over the repeat's
      }),
    ]);
  });

  it('the first collection of that tube still counts once', async () => {
    const r = await report(undefined, undefined, [redo]);
    expect(city(r, 'CHENNAI').specimens).toMatchObject({
      STOOL_1: 1,
      SWAB_1: 1,
    });
    expect(
      r.patients.filter((p) => p.qrCode === redo.qrCode).map((p) => p.repeat),
    ).toEqual([true, false, false]);
  });
});

describe('dashboardReport transport and today', () => {
  afterEach(() => jest.useRealTimers());

  it('collection to lab hours per city and site, with temperatures', async () => {
    const r = await report();
    const mum = r.transport.cities.find((c) => c.city === 'MUMBAI')!;
    // 5 h on 12 Nov, 23 h on the 13th -> 14th follow up.
    expect(mum).toMatchObject({
      trips: 2,
      avgHours: 14,
      medianHours: 14,
      readings: 2,
      avgTempC: 7.5,
    });
    expect(r.transport.sites).toEqual([
      {
        city: 'MUMBAI',
        site: "Patient's house",
        trips: 2,
        avgHours: 14,
        medianHours: 14,
      },
    ]);
    // Still with the rider: no time yet.
    expect(r.transport.cities.find((c) => c.city === 'DELHI')).toMatchObject({
      trips: 0,
      avgHours: null,
    });
    const firstVisit = r.patients.find((p) => p.tube?.endsWith('SW1'))!;
    expect(firstVisit).toMatchObject({ collectTempC: 6.5, labTempC: 8.5 });
  });

  it('a lab time before the collect time is left out and counted', async () => {
    const slip = {
      ...base,
      qrCode: '0009-ETBIC-CHN/2026',
      city: 'CHENNAI',
      status: 'COMPLETED',
      specimenKinds: ['SWAB_1'],
      createdAt: ist('2026-11-13 12:00'),
      currentRound: 1,
      legs: [
        leg('COLLECT_FROM_POINT', 1, '2026-11-13 12:00'),
        leg('SUBMIT_TO_LAB', 1, '2026-11-13 01:00'),
      ],
      labels: [],
    };
    const r = await report(undefined, undefined, [slip]);
    expect(r.transport.excluded).toBe(1);
    expect(r.transport.cities.find((c) => c.city === 'CHENNAI')).toMatchObject({
      trips: 0,
      avgHours: null,
    });
  });

  it("today's tiles count tubes collected and submitted today, in IST", async () => {
    jest.useFakeTimers({
      now: ist('2026-11-13 23:30'),
      doNotFake: ['nextTick'],
    });
    const r = await report('2026-11-01', '2026-11-05');
    expect(r.today.date).toBe('2026-11-13');
    expect(r.today.rows.find((c) => c.city === 'MUMBAI')).toEqual({
      city: 'MUMBAI',
      collected: 6,
      submitted: 0,
    });
    expect(r.today.rows.find((c) => c.city === 'DELHI')).toEqual({
      city: 'DELHI',
      collected: 2,
      submitted: 0,
    });
  });
});
