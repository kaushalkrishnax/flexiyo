import { base64urlDecode, base64urlEncode } from '../ports/crypto.port.js';
import type { EncryptedPepperResult, PepperCipherPort } from '../ports/pepper-cipher.port.js';

interface PepperCipherOptions {
  currentKeyBase64Url?: string;
  currentVersion: number;
  previousKeyBase64Url?: string;
  previousVersion?: number;
}

interface EncryptedEnvelope {
  n: string;
  c: string;
  t: string;
}

export class AesGcmPepperCipherAdapter implements PepperCipherPort {
  private readonly keys = new Map<number, string>();
  private readonly currentVersion: number;

  constructor(options: PepperCipherOptions) {
    this.currentVersion = options.currentVersion;
    if (options.currentKeyBase64Url && options.currentKeyBase64Url.trim().length > 0) {
      this.keys.set(options.currentVersion, options.currentKeyBase64Url.trim());
    }
    if (
      options.previousKeyBase64Url &&
      options.previousKeyBase64Url.trim().length > 0 &&
      options.previousVersion !== undefined &&
      options.previousVersion !== options.currentVersion
    ) {
      this.keys.set(options.previousVersion, options.previousKeyBase64Url.trim());
    }
  }

  isConfigured(): boolean {
    return this.keys.has(this.currentVersion);
  }

  getCurrentVersion(): number {
    return this.currentVersion;
  }

  private async importKey(version: number): Promise<CryptoKey> {
    const encoded = this.keys.get(version);
    if (!encoded) {
      throw new Error(`Missing SERVER_KEK for version ${version}`);
    }
    const raw = base64urlDecode(encoded);
    if (raw.byteLength !== 32) {
      throw new Error('SERVER_KEK must be a 32 byte base64url key');
    }
    return crypto.subtle.importKey('raw', raw, { name: 'AES-GCM' }, false, [
      'encrypt',
      'decrypt',
    ]);
  }

  private aad(userId: string, version: number): Uint8Array {
    return new TextEncoder().encode(`flexiyo:pepper:v1:${userId}:${version}`);
  }

  async encryptPepper(userId: string, pepperBytes: Uint8Array): Promise<EncryptedPepperResult> {
    const key = await this.importKey(this.currentVersion);
    const nonce = crypto.getRandomValues(new Uint8Array(12));
    const sealed = new Uint8Array(
      await crypto.subtle.encrypt(
        {
          name: 'AES-GCM',
          iv: nonce,
          additionalData: this.aad(userId, this.currentVersion),
          tagLength: 128,
        },
        key,
        pepperBytes,
      ),
    );
    const cipherLen = sealed.byteLength - 16;
    const ciphertext = sealed.subarray(0, cipherLen);
    const tag = sealed.subarray(cipherLen);
    const envelope: EncryptedEnvelope = {
      n: base64urlEncode(nonce),
      c: base64urlEncode(ciphertext),
      t: base64urlEncode(tag),
    };
    return {
      perUserPepperEnc: JSON.stringify(envelope),
      serverKekVersion: this.currentVersion,
    };
  }

  async decryptPepper(
    userId: string,
    perUserPepperEnc: string,
    kekVersion: number,
  ): Promise<Uint8Array> {
    const key = await this.importKey(kekVersion);
    const parsed = JSON.parse(perUserPepperEnc) as Partial<EncryptedEnvelope>;
    if (!parsed.n || !parsed.c || !parsed.t) {
      throw new Error('Malformed encrypted pepper envelope');
    }
    const nonce = base64urlDecode(parsed.n);
    const ciphertext = base64urlDecode(parsed.c);
    const tag = base64urlDecode(parsed.t);
    const combined = new Uint8Array(ciphertext.byteLength + tag.byteLength);
    combined.set(ciphertext, 0);
    combined.set(tag, ciphertext.byteLength);
    const clear = await crypto.subtle.decrypt(
      {
        name: 'AES-GCM',
        iv: nonce,
        additionalData: this.aad(userId, kekVersion),
        tagLength: 128,
      },
      key,
      combined,
    );
    return new Uint8Array(clear);
  }
}
