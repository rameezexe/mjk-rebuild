import {
  ConflictException,
  ForbiddenException,
  Injectable,
  UnauthorizedException,
} from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import * as bcrypt from 'bcrypt';
import { PrismaService } from '../prisma/prisma.service';
import { OtpService } from './otp.service';
import { LoginDto, RegisterDto } from './dto/auth.dto';

export interface JwtPayload {
  sub: string;
  email: string;
  role: string;
}

@Injectable()
export class AuthService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly jwt: JwtService,
    private readonly otp: OtpService,
  ) {}

  /**
   * Self-registration. The account is created but proves nothing yet: the email
   * must be confirmed with a code before an admin ever sees it, and an admin
   * must still approve it before the first sign-in. An abandoned, unverified
   * registration can be retried — the same email re-registers and gets a fresh
   * code rather than being locked out by its own half-finished attempt.
   */
  async register(dto: RegisterDto) {
    const email = dto.email.toLowerCase();
    const existing = await this.prisma.user.findUnique({ where: { email } });

    if (existing?.emailVerified) {
      throw new ConflictException('Email already registered');
    }

    const passwordHash = await bcrypt.hash(dto.password, 12);
    const user = existing
      ? await this.prisma.user.update({
          where: { id: existing.id },
          data: { name: dto.name, passwordHash },
        })
      : await this.prisma.user.create({
          data: { name: dto.name, email, passwordHash },
        });

    await this.otp.issue(user.id, user.email, user.name, 'VERIFY_EMAIL');

    return {
      email: user.email,
      message: 'We sent a 6-digit code to your email. Enter it to continue.',
    };
  }

  /** Confirms the registration code and lets the account into the admin queue. */
  async verifyEmail(email: string, code: string) {
    const user = await this.prisma.user.findUnique({
      where: { email: email.toLowerCase() },
    });
    if (!user) throw new UnauthorizedException('Invalid credentials');
    if (user.emailVerified) {
      return { message: 'Email already verified.' };
    }

    await this.otp.verify(user.id, 'VERIFY_EMAIL', code);
    await this.prisma.user.update({
      where: { id: user.id },
      data: { emailVerified: true },
    });

    return {
      message: 'Email verified. An admin will approve your account shortly.',
    };
  }

  /**
   * Re-sends a code. Kept quiet about whether the email exists — a stranger
   * probing the endpoint learns nothing, while a real user gets their code.
   */
  async resendOtp(email: string, purpose: 'VERIFY_EMAIL' | 'RESET') {
    const user = await this.prisma.user.findUnique({
      where: { email: email.toLowerCase() },
    });

    const eligible =
      user &&
      (purpose === 'VERIFY_EMAIL' ? !user.emailVerified : user.emailVerified);

    if (user && eligible) {
      await this.otp.issue(user.id, user.email, user.name, purpose);
    }
    return { message: 'If that email needs a code, one is on its way.' };
  }

  /** App forgot-password: emails a reset code to a verified account. */
  async requestResetOtp(email: string) {
    const user = await this.prisma.user.findUnique({
      where: { email: email.toLowerCase() },
    });
    if (user?.emailVerified) {
      await this.otp.issue(user.id, user.email, user.name, 'RESET');
    }
    return {
      message: 'If that email is registered, a reset code has been sent.',
    };
  }

  /** Verifies a reset code and sets the new password. */
  async resetPassword(email: string, code: string, password: string) {
    const user = await this.prisma.user.findUnique({
      where: { email: email.toLowerCase() },
    });
    if (!user) throw new UnauthorizedException('Invalid credentials');

    await this.otp.verify(user.id, 'RESET', code);
    await this.prisma.user.update({
      where: { id: user.id },
      data: { passwordHash: await bcrypt.hash(password, 12) },
    });

    return { message: 'Password updated. You can now sign in.' };
  }

  /**
   * The mobile app needs to show a user their own regions so an empty patient
   * list is explainable. /users/:id is admin-only, so this is the only route a
   * staff member has to their own assignment.
   */
  async me(userId: string) {
    const user = await this.prisma.user.findUnique({
      where: { id: userId },
      select: {
        id: true,
        name: true,
        email: true,
        role: true,
        isVerified: true,
        photoUrl: true,
        regions: { select: { region: { select: { id: true, name: true } } } },
      },
    });
    if (!user) throw new UnauthorizedException();
    return { ...user, regions: user.regions.map((r) => r.region) };
  }

  async login(dto: LoginDto) {
    const user = await this.prisma.user.findUnique({
      where: { email: dto.email.toLowerCase() },
    });
    if (!user?.passwordHash) {
      throw new UnauthorizedException('Invalid credentials');
    }
    const ok = await bcrypt.compare(dto.password, user.passwordHash);
    if (!ok) throw new UnauthorizedException('Invalid credentials');
    if (!user.emailVerified) {
      throw new UnauthorizedException(
        'Email not verified. Check your inbox for the code.',
      );
    }
    if (!user.isVerified) {
      throw new ForbiddenException('Account pending admin approval');
    }

    const payload: JwtPayload = {
      sub: user.id,
      email: user.email,
      role: user.role,
    };
    return {
      accessToken: await this.jwt.signAsync(payload),
      user: {
        id: user.id,
        name: user.name,
        email: user.email,
        role: user.role,
        photoUrl: user.photoUrl,
      },
    };
  }
}
