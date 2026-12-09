import { SamplesService } from './samples.service';

// The generated Prisma client does not load under jest; faked below.
jest.mock('../prisma/prisma.service', () => ({ PrismaService: class {} }));

/**
 * Repeat collection (2026-12-09): an admin asks for a tube already collected
 * to be collected again, and a rider collects it on a new trip with no
 * sticker scanned. These pin the rules that keep that honest.
 */
const SERIAL = '0001-ETBIC-MUM/2026';
const ST1 = '0001-ETBIC-MUM/ST-1/2026';

const admin = { id: 'a1', role: 'ADMIN' } as never;
const rider = { id: 'r2', role: 'COURIER' } as never;

type Repeat = {
  id: string;
  round: number | null;
  collectedById: string | null;
};

function fake(opts: {
  currentRound?: number;
  legs?: { stage: string; round: number; courierId: string }[];
  repeats?: Repeat[];
  labelOwner?: string | null;
  pending?: number;
  updated?: number;
}) {
  const sample = {
    id: 's1',
    qrCode: SERIAL,
    city: 'MUMBAI',
    courierId: 'r1',
    currentRound: opts.currentRound ?? 1,
    specimenKinds: ['STOOL_1'],
    legs: opts.legs ?? [
      { stage: 'COLLECT_FROM_POINT', round: 1, courierId: 'r1' },
      { stage: 'SUBMIT_TO_LAB', round: 1, courierId: 'r1' },
    ],
    labels: [{ code: ST1, round: 1 }],
    repeats: opts.repeats ?? [],
  };
  const tx = {
    sampleLabel: { updateMany: jest.fn() },
    tubeRepeat: {
      updateMany: jest.fn().mockResolvedValue({ count: opts.updated ?? 1 }),
    },
    sample: {
      update: jest.fn().mockResolvedValue(sample),
      findUniqueOrThrow: jest.fn().mockResolvedValue(sample),
    },
  };
  const prisma = {
    sample: {
      findUnique: jest.fn().mockResolvedValue(sample),
      findUniqueOrThrow: jest.fn().mockResolvedValue(sample),
    },
    sampleLabel: {
      findUnique: jest
        .fn()
        .mockResolvedValue(
          opts.labelOwner === undefined ? { sampleId: 's1' } : null,
        ),
    },
    tubeRepeat: {
      count: jest.fn().mockResolvedValue(opts.pending ?? 0),
      create: jest.fn().mockResolvedValue({ id: 'rp1' }),
      findFirst: jest.fn(),
      deleteMany: jest.fn(),
    },
    auditLog: { create: jest.fn().mockResolvedValue({}) },
    $transaction: jest.fn((fn: (t: typeof tx) => unknown) => fn(tx)),
  };
  const s = new SamplesService(prisma as never, {} as never, {} as never);
  return { s, prisma, tx };
}

const REPEAT_ID = '6b1f2d1e-2c43-4a51-9d0b-1f2e3d4c5b6a';

describe('requestRepeat', () => {
  it('asks for a tube of this patient, with the note trimmed', async () => {
    const { s, prisma } = fake({});
    await s.requestRepeat('s1', { labelCode: ST1, note: '  leaked ' }, admin);
    expect(prisma.tubeRepeat.create).toHaveBeenCalledWith({
      data: {
        sampleId: 's1',
        labelCode: ST1,
        note: 'leaked',
        requestedById: 'a1',
      },
    });
  });

  it('the note is optional', async () => {
    const { s, prisma } = fake({});
    await s.requestRepeat('s1', { labelCode: ST1 }, admin);
    expect(prisma.tubeRepeat.create).toHaveBeenCalledWith({
      data: expect.objectContaining({ note: null }) as unknown,
    });
  });

  it("refuses another patient's tube", async () => {
    const { s } = fake({ labelOwner: null });
    await expect(
      s.requestRepeat('s1', { labelCode: ST1 }, admin),
    ).rejects.toThrow('not on this patient');
  });

  it('refuses a second request while one is still waiting', async () => {
    const { s } = fake({ pending: 1 });
    await expect(
      s.requestRepeat('s1', { labelCode: ST1 }, admin),
    ).rejects.toThrow('already waiting');
  });
});

describe('openRound with repeats', () => {
  it('collects a pending repeat on a new trip, claiming no label', async () => {
    const { s, tx } = fake({
      repeats: [{ id: REPEAT_ID, round: null, collectedById: null }],
    });
    await s.openRound('s1', { repeatIds: [REPEAT_ID] }, rider);
    expect(tx.sampleLabel.updateMany).not.toHaveBeenCalled();
    expect(tx.tubeRepeat.updateMany).toHaveBeenCalledWith({
      where: { id: { in: [REPEAT_ID] }, sampleId: 's1', round: null },
      data: expect.objectContaining({
        round: 2,
        collectedById: 'r2',
      }) as unknown,
    });
    expect(tx.sample.update).toHaveBeenCalledWith({
      where: { id: 's1' },
      data: { currentRound: 2, specimenKinds: ['STOOL_1'] },
    });
  });

  it('needs a tube or a repeat', async () => {
    const { s } = fake({});
    await expect(s.openRound('s1', {}, rider)).rejects.toThrow(
      'choose a repeat',
    );
  });

  it("refuses a repeat that is not this patient's", async () => {
    const { s } = fake({ repeats: [] });
    await expect(
      s.openRound('s1', { repeatIds: [REPEAT_ID] }, rider),
    ).rejects.toThrow('not on this patient');
  });

  it('refuses while the last trip is still in the bag', async () => {
    const { s } = fake({
      legs: [{ stage: 'COLLECT_FROM_POINT', round: 1, courierId: 'r1' }],
      repeats: [{ id: REPEAT_ID, round: null, collectedById: null }],
    });
    await expect(
      s.openRound('s1', { repeatIds: [REPEAT_ID] }, rider),
    ).rejects.toThrow('Finish the collection already in progress');
  });

  it('a retry by the same rider carries on instead of failing', async () => {
    const { s, prisma } = fake({
      currentRound: 2,
      legs: [],
      repeats: [{ id: REPEAT_ID, round: 2, collectedById: 'r2' }],
    });
    await s.openRound('s1', { repeatIds: [REPEAT_ID] }, rider);
    expect(prisma.$transaction).not.toHaveBeenCalled();
  });

  it('refuses a repeat another rider already collected', async () => {
    const { s } = fake({
      currentRound: 2,
      repeats: [{ id: REPEAT_ID, round: 2, collectedById: 'r9' }],
    });
    await expect(
      s.openRound('s1', { repeatIds: [REPEAT_ID] }, rider),
    ).rejects.toThrow('already been collected');
  });

  it('loses the race cleanly when two riders pick it at once', async () => {
    const { s } = fake({
      repeats: [{ id: REPEAT_ID, round: null, collectedById: null }],
      updated: 0,
    });
    await expect(
      s.openRound('s1', { repeatIds: [REPEAT_ID] }, rider),
    ).rejects.toThrow('already been collected');
  });
});

describe('access through a pending repeat', () => {
  it('any rider may open a patient with a repeat waiting', async () => {
    const { s } = fake({
      repeats: [{ id: REPEAT_ID, round: null, collectedById: null }],
    });
    await expect(s.findOne('s1', rider)).resolves.toBeDefined();
  });

  it('but not once it is collected by someone else', async () => {
    const { s } = fake({
      repeats: [{ id: REPEAT_ID, round: 2, collectedById: 'r9' }],
    });
    await expect(s.findOne('s1', rider)).rejects.toThrow('Not your sample');
  });
});
