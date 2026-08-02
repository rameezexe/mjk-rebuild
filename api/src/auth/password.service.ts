import {
  BadRequestException,
  Injectable,
  Logger,
  NotFoundException,
} from '@nestjs/common';
import * as bcrypt from 'bcrypt';
import { createHash, randomBytes } from 'node:crypto';
import { MailService } from '../mail/mail.service';
import { PrismaService } from '../prisma/prisma.service';
import type { TokenPurpose } from '../../generated/prisma/enums';

/** Claim invites are admin-driven and may sit in an inbox; resets are self-service. */
const TTL_HOURS: Record<TokenPurpose, number> = { CLAIM: 168, RESET: 1 };

@Injectable()
export class PasswordService {
  private readonly logger = new Logger(PasswordService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly mail: MailService,
  ) {}

  private hash(token: string) {
    return createHash('sha256').update(token).digest('hex');
  }

  /**
   * Issues a token and returns the raw value. Callers decide whether to email it
   * or hand it back (admin copying a link). Any earlier unused token for the same
   * user is invalidated so only one link is ever live.
   */
  private async issue(userId: string, purpose: TokenPurpose) {
    const token = randomBytes(32).toString('base64url');
    const expiresAt = new Date(
      Date.now() + TTL_HOURS[purpose] * 60 * 60 * 1000,
    );

    await this.prisma.$transaction([
      this.prisma.passwordToken.deleteMany({
        where: { userId, usedAt: null },
      }),
      this.prisma.passwordToken.create({
        data: { userId, tokenHash: this.hash(token), purpose, expiresAt },
      }),
    ]);

    return { token, expiresAt };
  }

  /**
   * Self-service reset. Always resolves the same way: revealing whether an email
   * is registered would turn this into an account-enumeration oracle.
   */
  async requestReset(email: string) {
    const user = await this.prisma.user.findUnique({
      where: { email: email.trim().toLowerCase() },
      select: { id: true, email: true, name: true, passwordHash: true },
    });

    if (user) {
      // A migrated user has no password yet — that is a claim, not a reset.
      const purpose: TokenPurpose = user.passwordHash ? 'RESET' : 'CLAIM';
      const { token } = await this.issue(user.id, purpose);
      await this.mail.send({
        to: user.email,
        subject:
          purpose === 'CLAIM'
            ? 'Set your MJK password'
            : 'Reset your MJK password',
        text:
          `Hello ${user.name},\n\n` +
          `Open this link to set your password:\n${this.mail.passwordLink(token, purpose)}\n\n` +
          `If you did not request this, you can ignore this email.`,
      });
    } else {
      this.logger.log(`Password reset requested for unknown email: ${email}`);
    }

    return {
      message:
        'If that email is registered, a link to set a password has been sent.',
    };
  }

  /** Admin-generated invite, used for accounts migrated from Google sign-in. */
  async createClaimLink(userId: string, actorId: string) {
    const user = await this.prisma.user.findUnique({
      where: { id: userId },
      select: { id: true, email: true, name: true },
    });
    if (!user) throw new NotFoundException('User not found');

    const { token, expiresAt } = await this.issue(user.id, 'CLAIM');
    const url = this.mail.passwordLink(token, 'CLAIM');

    await this.mail.send({
      to: user.email,
      subject: 'Set your MJK password',
      text:
        `Hello ${user.name},\n\n` +
        `An administrator has set up your MJK account. ` +
        `Open this link to choose a password:\n${url}`,
    });

    await this.prisma.auditLog.create({
      data: {
        actorId,
        action: 'user.claim-link',
        entity: 'user',
        entityId: user.id,
      },
    });

    // Returned so an admin can copy it while email delivery is not yet configured.
    return { url, expiresAt, email: user.email };
  }

  /** Lets the set-password page show whose account it is before submitting. */
  async inspect(token: string) {
    const row = await this.findUsable(token);
    return { email: row.user.email, name: row.user.name, purpose: row.purpose };
  }

  async setPassword(token: string, password: string) {
    const row = await this.findUsable(token);

    await this.prisma.$transaction([
      this.prisma.user.update({
        where: { id: row.userId },
        data: { passwordHash: await bcrypt.hash(password, 12) },
      }),
      this.prisma.passwordToken.update({
        where: { id: row.id },
        data: { usedAt: new Date() },
      }),
      // Any other outstanding links for this user become dead on use.
      this.prisma.passwordToken.deleteMany({
        where: { userId: row.userId, usedAt: null, id: { not: row.id } },
      }),
      this.prisma.auditLog.create({
        data: {
          actorId: row.userId,
          action: `user.password.${row.purpose.toLowerCase()}`,
          entity: 'user',
          entityId: row.userId,
        },
      }),
    ]);

    return {
      message: 'Password set. You can now sign in.',
      isVerified: row.user.isVerified,
    };
  }

  private async findUsable(token: string) {
    const row = await this.prisma.passwordToken.findUnique({
      where: { tokenHash: this.hash(token) },
      include: {
        user: { select: { email: true, name: true, isVerified: true } },
      },
    });

    // One message for missing, used and expired alike — no probing.
    if (!row || row.usedAt || row.expiresAt < new Date()) {
      throw new BadRequestException(
        'This link is no longer valid. Please request a new one.',
      );
    }
    return row;
  }
}
