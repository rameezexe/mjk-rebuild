import { Injectable, Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';

export interface MailMessage {
  to: string;
  subject: string;
  text: string;
}

/**
 * Email is not wired to a provider yet. Until SES is configured at deploy time,
 * messages are logged so the flow is fully testable and an admin can still hand
 * a link to a user. Swap the body of `send` for SES — nothing else changes.
 */
@Injectable()
export class MailService {
  private readonly logger = new Logger(MailService.name);

  constructor(private readonly config: ConfigService) {}

  async send(message: MailMessage): Promise<void> {
    // TODO(deploy): replace with SES SendEmailCommand once the domain is verified.
    this.logger.log(
      `EMAIL → ${message.to}\n  subject: ${message.subject}\n  ${message.text}`,
    );
    await Promise.resolve();
  }

  passwordLink(token: string, purpose: 'CLAIM' | 'RESET'): string {
    const base = this.config
      .get('WEB_URL', 'http://localhost:3100')
      .replace(/\/$/, '');
    return `${base}/set-password?token=${token}&purpose=${purpose.toLowerCase()}`;
  }
}
