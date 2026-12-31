const BASE62_ALPHABET = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
const BASE = 62n;
const SHORT_ID_LENGTH = 22;
const UUID_HEX_REGEX = /^[0-9a-f]{32}$/i;
const SHORT_ID_REGEX = /^[0-9A-Za-z]{22}$/;
const MAX_UINT128 = (1n << 128n) - 1n;

export function uuidToBase62(uuid: string): string {
  const hex = uuid.replace(/-/g, '').toLowerCase();
  if (!UUID_HEX_REGEX.test(hex)) {
    throw new Error(`Invalid UUID: ${uuid}`);
  }
  let value = BigInt(`0x${hex}`);
  if (value === 0n) {
    return '0'.repeat(SHORT_ID_LENGTH);
  }
  const chars: string[] = [];
  while (value > 0n) {
    const remainder = Number(value % BASE);
    chars.push(BASE62_ALPHABET[remainder]!);
    value /= BASE;
  }
  while (chars.length < SHORT_ID_LENGTH) {
    chars.push('0');
  }
  return chars.reverse().join('');
}

export function base62ToUuid(shortId: string): string | null {
  if (!SHORT_ID_REGEX.test(shortId)) return null;
  let value = 0n;
  for (let i = 0; i < shortId.length; i += 1) {
    const idx = BASE62_ALPHABET.indexOf(shortId[i]!);
    if (idx < 0) return null;
    value = value * BASE + BigInt(idx);
  }
  if (value > MAX_UINT128) return null;
  const hex = value.toString(16).padStart(32, '0');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

export function isBase62ShortId(value: string): boolean {
  return SHORT_ID_REGEX.test(value);
}

export function resolveIdOrShortId(value: string): string | null {
  const trimmed = value.trim();
  if (/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(trimmed)) {
    return trimmed.toLowerCase();
  }
  return base62ToUuid(trimmed);
}

export function isValidIdOrShortId(value: string): boolean {
  return resolveIdOrShortId(value) !== null;
}
