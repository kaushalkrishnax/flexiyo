export interface MailMessage {
  to: string;
  subject: string;
  html: string;
  text?: string;
}

export interface MailSendResult {
  ok: boolean;
  status?: number;
  error?: string;
  reason?: 'missing_api_key' | 'invalid_sender' | 'http_error' | 'network_error';
}

export interface MailPort {
  send(message: MailMessage): Promise<MailSendResult>;
}
