import { BadRequestException, Injectable, Logger } from '@nestjs/common';
import * as bcrypt from 'bcrypt';
import { createHash, randomBytes } from 'node:crypto';
import { MailService } from '../mail/mail.service';
import { PrismaService } from '../prisma/prisma.service';

/** A reset link is short-lived; a stale one should force a fresh request. */
const TTL_HOURS = 1;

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
   * Issues a reset token and returns the raw value. Any earlier unused token for
   * the same user is invalidated so only one link is ever live.
   */
  private async issue(userId: string) {
    const token = randomBytes(32).toString('base64url');
    const expiresAt = new Date(Date.now() + TTL_HOURS * 60 * 60 * 1000);

    await this.prisma.$transaction([
      this.prisma.passwordToken.deleteMany({
        where: { userId, usedAt: null },
      }),
      this.prisma.passwordToken.create({
        data: { userId, tokenHash: this.hash(token), expiresAt },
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
      select: { id: true, email: true, name: true },
    });

    if (user) {
      const { token } = await this.issue(user.id);
      await this.mail.send({
        to: user.email,
        subject: 'Reset your MJK password',
        text:
          `Hello ${user.name},\n\n` +
          `Open this link to set your password:\n${this.mail.passwordLink(token)}\n\n` +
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

  /** Lets the set-password page show whose account it is before submitting. */
  async inspect(token: string) {
    const row = await this.findUsable(token);
    return { email: row.user.email, name: row.user.name };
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
          action: 'user.password.reset',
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
