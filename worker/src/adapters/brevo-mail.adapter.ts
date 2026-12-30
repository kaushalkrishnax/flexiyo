import type { MailMessage, MailPort, MailSendResult } from '../ports/mail.port.js';

const BREVO_API_BASE = 'https://api.brevo.com/v3';
const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export interface BrevoMailConfig {
  apiKey?: string;
  senderEmail: string;
  senderName: string;
}

export class BrevoMailAdapter implements MailPort {
  constructor(private readonly config: BrevoMailConfig) {}

  async send(message: MailMessage): Promise<MailSendResult> {
    const apiKey = this.config.apiKey?.trim();
    if (!apiKey) {
      console.warn('[brevo] BREVO_API_KEY not configured, skipping send');
      return { ok: false, reason: 'missing_api_key', error: 'BREVO_API_KEY is not configured' };
    }

    const senderEmail = (this.config.senderEmail || 'noreply@flexiyo.kkrx.dev').trim();
    const senderName = (this.config.senderName || 'Flexiyo').trim();
    if (!EMAIL_RE.test(senderEmail)) {
      console.error('[brevo] invalid BREVO_SENDER_EMAIL', senderEmail);
      return {
        ok: false,
        reason: 'invalid_sender',
        error: 'Invalid BREVO_SENDER_EMAIL configuration',
      };
    }

    try {
      const response = await fetch(`${BREVO_API_BASE}/smtp/email`, {
        method: 'POST',
        headers: {
          accept: 'application/json',
          'api-key': apiKey,
          'content-type': 'application/json',
        },
        body: JSON.stringify({
          sender: {
            email: senderEmail,
            name: senderName,
          },
          to: [{ email: message.to }],
          subject: message.subject,
          htmlContent: message.html,
          textContent: message.text ?? message.subject,
        }),
      });
      if (!response.ok) {
        const errorBody = await response.text().catch(() => '');
        console.error('[brevo] send failed', { status: response.status, body: errorBody });
        return {
          ok: false,
          status: response.status,
          reason: 'http_error',
          error: `Brevo API error (${response.status}): ${errorBody || response.statusText}`,
        };
      }
      return { ok: true, status: response.status };
    } catch (error) {
      console.error('[brevo] send error', error);
      return {
        ok: false,
        reason: 'network_error',
        error: error instanceof Error ? error.message : 'Brevo network error',
      };
    }
  }
}
