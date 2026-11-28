import { SamplesService } from './samples.service';

// The generated Prisma client does not load under jest; faked below.
jest.mock('../prisma/prisma.service', () => ({ PrismaService: class {} }));

/**
 * The home tile "Collected, not at lab" counts samples in the NGO's sense --
 * tubes, not patients -- and "today" starts at midnight in India, not at
 * midnight UTC (5:30 am IST) as the box's clock had it.
 */
function service(rows: unknown[], labelCount = 0) {
  const calls: Record<string, unknown> = {};
  const prisma = {
    sample: {
      count: jest.fn().mockResolvedValue(0),
      findMany: jest.fn((args: { select?: { labels?: unknown } }) =>
        Promise.resolve(args.select?.labels ? rows : []),
      ),
    },
    sampleLabel: {
      count: jest.fn((args: unknown) => {
        calls.labelCount = args;
        return Promise.resolve(labelCount);
      }),
    },
    sampleLeg: {
      findMany: jest.fn((args: unknown) => {
        calls.legs = args;
        return Promise.resolve([]);
      }),
    },
  };
  const location = { courierDistanceM: jest.fn().mockResolvedValue(0) };
  const s = new SamplesService(prisma as never, {} as never, location as never);
  return { s, calls };
}

const rider = { id: 'u1', role: 'COURIER' } as never;

describe('queueCounts samples', () => {
  afterEach(() => jest.useRealTimers());

  it('counts tubes on the trip in progress, not patients', async () => {
    const { s } = service(
      [
        // Second visit with 2 tubes; the first visit's tube is at the lab.
        {
          currentRound: 2,
          specimenKinds: ['STOOL_1', 'SWAB_1', 'SWAB_2'],
          labels: [{ round: 1 }, { round: 2 }, { round: 2 }],
        },
        // First visit, 6 tubes.
        {
          currentRound: 1,
          specimenKinds: [],
          labels: Array(6).fill({ round: 1 }),
        },
        // Legacy MJK sticker: no tube rows, one specimen.
        { currentRound: 1, specimenKinds: ['SPUTUM'], labels: [] },
      ],
      5,
    );
    const out = await s.queueCounts(rider);
    expect(out.samples).toEqual({ inBag: 9, collectedToday: 5 });
  });

  it('"today" starts at midnight in India, for this rider', async () => {
    jest.useFakeTimers({
      now: new Date('2026-11-28T20:00:00.000Z'), // 01:30 IST on the 29th
      doNotFake: ['nextTick', 'setImmediate'],
    });
    const { s, calls } = service([]);
    await s.queueCounts(rider);
    const midnight = new Date('2026-11-29T00:00:00.000+05:30');
    expect(calls.labelCount).toEqual({
      where: { claimedAt: { gte: midnight }, claimedById: 'u1' },
    });
    expect(
      (calls.legs as { where: { occurredAt: { gte: Date } } }).where.occurredAt
        .gte,
    ).toEqual(midnight);
  });
});
