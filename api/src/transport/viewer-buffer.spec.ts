import { SamplesService } from './samples.service';

// The generated Prisma client does not load under jest; faked below.
jest.mock('../prisma/prisma.service', () => ({ PrismaService: class {} }));

/**
 * Share India's next-day buffer (2026-12-09): the VIEWER account sees a
 * collection only from the next Indian calendar day. Transport pages only.
 */
const ist = (s: string) => new Date(`${s.replace(' ', 'T')}:00.000+05:30`);

const viewer = { id: 'v1', role: 'VIEWER' } as never;
const admin = { id: 'a1', role: 'ADMIN' } as never;

const leg = (stage: string, round: number, at: string) => ({
  stage,
  round,
  occurredAt: ist(at),
  courierId: 'r1',
});

/** First visit yesterday (at the lab), second visit this morning. */
const older = {
  id: 's1',
  qrCode: '0001-ETBIC-MUM/2026',
  createdAt: ist('2026-12-08 10:00'),
  courierId: 'r1',
  currentRound: 2,
  status: 'COLLECTED',
  legs: [
    leg('COLLECT_FROM_POINT', 1, '2026-12-08 10:00'),
    leg('SUBMIT_TO_LAB', 1, '2026-12-08 15:00'),
    leg('COLLECT_FROM_POINT', 2, '2026-12-09 09:00'),
  ],
  labels: [
    { code: 'ST-1', round: 1, claimedAt: ist('2026-12-08 10:00') },
    { code: 'TS1', round: 2, claimedAt: ist('2026-12-09 09:00') },
  ],
  repeats: [] as unknown[],
};

/** A patient first collected this morning. */
const fresh = {
  ...older,
  id: 's2',
  createdAt: ist('2026-12-09 08:00'),
  currentRound: 1,
  legs: [leg('COLLECT_FROM_POINT', 1, '2026-12-09 08:00')],
  labels: [{ code: 'ST-1', round: 1, claimedAt: ist('2026-12-09 08:00') }],
};

function service(sample: unknown, listed: unknown[] = []) {
  const calls: { where?: unknown } = {};
  const prisma = {
    sample: {
      findUnique: jest.fn().mockResolvedValue(sample),
      count: jest.fn((args: { where: unknown }) => {
        calls.where = args.where;
        return Promise.resolve(listed.length);
      }),
      findMany: jest.fn().mockResolvedValue(listed),
    },
    $transaction: jest.fn((ops: Promise<unknown>[]) => Promise.all(ops)),
  };
  const s = new SamplesService(prisma as never, {} as never, {} as never);
  return { s, calls };
}

describe('viewer next-day buffer', () => {
  beforeEach(() =>
    jest.useFakeTimers({
      now: ist('2026-12-09 18:00'),
      doNotFake: ['nextTick', 'setImmediate'],
    }),
  );
  afterEach(() => jest.useRealTimers());

  it('a patient first collected today is not there yet', async () => {
    const { s } = service(fresh);
    await expect(s.findOne('s2', viewer)).rejects.toThrow('Sample not found');
  });

  it("an older patient is shown without today's trip", async () => {
    const { s } = service(older);
    const out = await s.findOne('s1', viewer);
    expect(out.legs).toHaveLength(2);
    expect(out.labels.map((l) => l.code)).toEqual(['ST-1']);
    expect(out.currentRound).toBe(1);
    expect(out.status).toBe('COMPLETED');
  });

  it('from midnight it all shows', async () => {
    jest.setSystemTime(ist('2026-12-10 00:01'));
    const { s } = service(older);
    const out = await s.findOne('s1', viewer);
    expect(out.legs).toHaveLength(3);
    expect(out.currentRound).toBe(2);
  });

  it('an admin is not delayed', async () => {
    const { s } = service(fresh);
    await expect(s.findOne('s2', admin)).resolves.toBeDefined();
  });

  it("the list leaves out today's new patients and trims the rest", async () => {
    const { s, calls } = service(null, [older]);
    const out = await s.list({ page: 1, limit: 25 }, viewer);
    expect(calls.where).toMatchObject({
      createdAt: { lt: ist('2026-12-09 00:00') },
    });
    expect(out.items[0].legs).toHaveLength(2);
  });
});
