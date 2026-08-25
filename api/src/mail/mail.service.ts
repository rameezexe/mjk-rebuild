import { Injectable, Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import * as nodemailer from 'nodemailer';
import type { Transporter } from 'nodemailer';

export interface MailMessage {
  to: string;
  subject: string;
  text: string;
}

/**
 * Email delivery.
 *
 * When SMTP credentials are present (Gmail app password in dev, SES SMTP in
 * prod) mail goes out for real. With none set — a bare checkout, or CI — every
 * message is logged instead, so the OTP flow stays fully testable without a
 * provider. Set the credential, nothing else changes.
 */
@Injectable()
export class MailService {
  private readonly logger = new Logger(MailService.name);
  private readonly transporter: Transporter | null;
  private readonly from: string;

  constructor(private readonly config: ConfigService) {
    const user = this.config.get<string>('SMTP_USER');
    const pass = this.config.get<string>('SMTP_PASS');
    this.from =
      this.config.get<string>('SMTP_FROM') ??
      (user ? `MJK <${user}>` : 'MJK <no-reply@mjkngo.in>');

    if (user && pass) {
      this.transporter = nodemailer.createTransport({
        host: this.config.get<string>('SMTP_HOST', 'smtp.gmail.com'),
        port: Number(this.config.get('SMTP_PORT', '587')),
        secure: Number(this.config.get('SMTP_PORT', '587')) === 465,
        auth: { user, pass },
      });
      this.logger.log(`SMTP configured for ${user}`);
    } else {
      this.transporter = null;
      this.logger.warn('No SMTP credentials — emails will be logged, not sent.');
    }
  }

  async send(message: MailMessage): Promise<void> {
    if (!this.transporter) {
      this.logger.log(
        `EMAIL (not sent — no SMTP) → ${message.to}\n  subject: ${message.subject}\n  ${message.text}`,
      );
      return;
    }
    try {
      await this.transporter.sendMail({
        from: this.from,
        to: message.to,
        subject: message.subject,
        text: message.text,
      });
    } catch (err) {
      this.logger.error(`Failed to send email to ${message.to}`, err as Error);
      throw err;
    }
  }

  /** A registration or password-reset code, sent as plain text. */
  async sendOtp(
    to: string,
    name: string,
    code: string,
    purpose: 'VERIFY_EMAIL' | 'RESET',
    ttlMinutes: number,
  ): Promise<void> {
    const heading =
      purpose === 'VERIFY_EMAIL'
        ? 'Confirm your MJK email'
        : 'Reset your MJK password';
    const line =
      purpose === 'VERIFY_EMAIL'
        ? 'Use this code to confirm your email and finish creating your account:'
        : 'Use this code to set a new password:';
    await this.send({
      to,
      subject: `${heading} — code ${code}`,
      text:
        `Hello ${name},\n\n` +
        `${line}\n\n` +
        `    ${code}\n\n` +
        `It expires in ${ttlMinutes} minutes. If you did not request this, ` +
        `you can ignore this email.`,
    });
  }

  passwordLink(token: string): string {
    const base = this.config
      .get('WEB_URL', 'http://localhost:3100')
      .replace(/\/$/, '');
    return `${base}/set-password?token=${token}`;
  }
}
