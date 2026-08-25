import { BadRequestException, Injectable } from '@nestjs/common';
import { createHash, randomInt } from 'node:crypto';
import { MailService } from '../mail/mail.service';
import { PrismaService } from '../prisma/prisma.service';
import type { OtpPurpose } from '../../generated/prisma/enums';

const TTL_MINUTES = 10;
const MAX_ATTEMPTS = 5;

@Injectable()
export class OtpService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly mail: MailService,
  ) {}

  private hash(code: string) {
    return createHash('sha256').update(code).digest('hex');
  }

  /**
   * Mints a fresh code for a user, kills any earlier live code for the same
   * purpose, and emails it. Six digits, so the attempt cap below is what keeps
   * it from being guessable — not the length.
   */
  async issue(
    userId: string,
    email: string,
    name: string,
    purpose: OtpPurpose,
  ): Promise<void> {
    const code = randomInt(0, 1_000_000).toString().padStart(6, '0');
    const expiresAt = new Date(Date.now() + TTL_MINUTES * 60 * 1000);

    await this.prisma.$transaction([
      this.prisma.emailOtp.deleteMany({
        where: { userId, purpose, usedAt: null },
      }),
      this.prisma.emailOtp.create({
        data: { userId, purpose, codeHash: this.hash(code), expiresAt },
      }),
    ]);

    await this.mail.sendOtp(email, name, code, purpose, TTL_MINUTES);
  }

  /**
   * Checks a code and consumes it on success. Wrong codes burn an attempt;
   * after too many, the code is dead and the user must request a new one — one
   * message for every failure mode so nothing is leaked.
   */
  async verify(
    userId: string,
    purpose: OtpPurpose,
    code: string,
  ): Promise<void> {
    const row = await this.prisma.emailOtp.findFirst({
      where: { userId, purpose, usedAt: null },
      orderBy: { createdAt: 'desc' },
    });

    const invalid = () =>
      new BadRequestException(
        'That code is not valid. Request a new one and try again.',
      );

    if (!row || row.expiresAt < new Date() || row.attempts >= MAX_ATTEMPTS) {
      throw invalid();
    }

    if (row.codeHash !== this.hash(code)) {
      await this.prisma.emailOtp.update({
        where: { id: row.id },
        data: { attempts: { increment: 1 } },
      });
      throw invalid();
    }

    await this.prisma.emailOtp.update({
      where: { id: row.id },
      data: { usedAt: new Date() },
    });
  }
}
