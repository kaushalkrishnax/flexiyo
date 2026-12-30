export interface PresignGetParams {
  key: string;
  expiresInSeconds: number;
  filename?: string;
}

export interface PresignPort {
  signGetUrl(params: PresignGetParams): Promise<{ url: string; expiresAt: number }>;
}

export function encodeR2ObjectKey(key: string): string {
  return key.split('/').map(encodeURIComponent).join('/');
}
