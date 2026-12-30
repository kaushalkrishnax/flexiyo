import { encodeR2ObjectKey, type PresignGetParams, type PresignPort } from '../ports/presign.port.js';

export interface R2PresignConfig {
  accountId?: string;
  bucketName?: string;
  accessKeyId?: string;
  secretAccessKey?: string;
  nowSeconds?: () => number;
}

function rfc3986Encode(value: string): string {
  return encodeURIComponent(value).replace(/[!'()*]/g, (c) =>
    `%${c.charCodeAt(0).toString(16).toUpperCase()}`,
  );
}

function toAmzDate(epochSeconds: number): { amzDate: string; dateStamp: string } {
  const iso = new Date(epochSeconds * 1000).toISOString();
  const dateStamp = iso.slice(0, 10).replace(/-/g, '');
  const timeStamp = iso.slice(11, 19).replace(/:/g, '');
  return { amzDate: `${dateStamp}T${timeStamp}Z`, dateStamp };
}

function toHex(buffer: ArrayBuffer): string {
  return Array.from(new Uint8Array(buffer), (b) => b.toString(16).padStart(2, '0')).join('');
}

async function hmacSha256(key: ArrayBuffer | Uint8Array, message: string): Promise<ArrayBuffer> {
  const cryptoKey = await crypto.subtle.importKey(
    'raw',
    key,
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  return crypto.subtle.sign('HMAC', cryptoKey, new TextEncoder().encode(message));
}

async function sha256HexBytes(message: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(message));
  return toHex(digest);
}

async function deriveSigningKey(
  secretAccessKey: string,
  dateStamp: string,
  region: string,
  service: string,
): Promise<ArrayBuffer> {
  const kDate = await hmacSha256(new TextEncoder().encode(`AWS4${secretAccessKey}`), dateStamp);
  const kRegion = await hmacSha256(kDate, region);
  const kService = await hmacSha256(kRegion, service);
  return hmacSha256(kService, 'aws4_request');
}

// Pure Web Crypto SigV4 query signer targeting the direct R2 S3 endpoint.
export class R2PresignAdapter implements PresignPort {
  constructor(private readonly config: R2PresignConfig) {}

  async signGetUrl(params: PresignGetParams): Promise<{ url: string; expiresAt: number }> {
    const accountId = this.config.accountId?.trim();
    const bucketName = this.config.bucketName?.trim();
    const accessKeyId = this.config.accessKeyId?.trim();
    const secretAccessKey = this.config.secretAccessKey?.trim();
    if (!accountId || !bucketName || !accessKeyId || !secretAccessKey) {
      throw new Error('Missing R2 presigning credentials');
    }

    const region = 'auto';
    const service = 's3';
    const nowSec = this.config.nowSeconds ? this.config.nowSeconds() : Math.floor(Date.now() / 1000);
    const expires = Math.max(1, Math.min(604_800, Math.floor(params.expiresInSeconds)));
    const { amzDate, dateStamp } = toAmzDate(nowSec);
    const credentialScope = `${dateStamp}/${region}/${service}/aws4_request`;

    const host = `${accountId}.r2.cloudflarestorage.com`;
    const encodedKey = encodeR2ObjectKey(params.key);
    const canonicalUri = `/${encodeURIComponent(bucketName)}/${encodedKey}`;

    const queryEntries: Array<[string, string]> = [
      ['X-Amz-Algorithm', 'AWS4-HMAC-SHA256'],
      ['X-Amz-Credential', `${accessKeyId}/${credentialScope}`],
      ['X-Amz-Date', amzDate],
      ['X-Amz-Expires', String(expires)],
      ['X-Amz-SignedHeaders', 'host'],
    ];
    if (params.filename) {
      queryEntries.push([
        'response-content-disposition',
        `attachment; filename="${params.filename.replace(/["\\\r\n]/g, '')}"`,
      ]);
    }
    queryEntries.sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));

    const canonicalQueryString = queryEntries
      .map(([k, v]) => `${rfc3986Encode(k)}=${rfc3986Encode(v)}`)
      .join('&');
    const canonicalHeaders = `host:${host}\n`;
    const canonicalRequest = [
      'GET',
      canonicalUri,
      canonicalQueryString,
      canonicalHeaders,
      'host',
      'UNSIGNED-PAYLOAD',
    ].join('\n');

    const stringToSign = [
      'AWS4-HMAC-SHA256',
      amzDate,
      credentialScope,
      await sha256HexBytes(canonicalRequest),
    ].join('\n');

    const signingKey = await deriveSigningKey(secretAccessKey, dateStamp, region, service);
    const signature = toHex(await hmacSha256(signingKey, stringToSign));

    const url = `https://${host}${canonicalUri}?${canonicalQueryString}&X-Amz-Signature=${signature}`;
    return { url, expiresAt: nowSec + expires };
  }
}
