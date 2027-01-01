export interface MessageContent {
  c: string;
  n: string;
  t: string;
  k: number;
}

export function serializeMessageContent(
  ciphertext: string,
  nonce: string,
  authTag: string,
  keyEpoch: number,
): string {
  return JSON.stringify({ c: ciphertext, n: nonce, t: authTag, k: keyEpoch });
}

export function parseMessageContent(raw: string | null): MessageContent | null {
  if (!raw) return null;
  try {
    const value = JSON.parse(raw) as Partial<MessageContent>;
    if (
      typeof value.c !== 'string'
      || typeof value.n !== 'string'
      || typeof value.t !== 'string'
      || typeof value.k !== 'number'
    ) {
      return null;
    }
    return { c: value.c, n: value.n, t: value.t, k: value.k };
  } catch {
    return null;
  }
}
