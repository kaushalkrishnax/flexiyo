import type { Env } from '../types.js';

function parseAllowedOrigins(env: Env): string[] {
  if (!env.ALLOWED_ORIGINS) return [];
  return env.ALLOWED_ORIGINS.split(',')
    .map((entry) => entry.trim().replace(/\/+$/, ''))
    .filter((entry) => entry.length > 0);
}

function isLocalhostOrigin(origin: string): boolean {
  return (
    origin.startsWith('http://localhost:') ||
    origin.startsWith('http://127.0.0.1:')
  );
}

export function corsHeaders(env: Env, request?: Request): Record<string, string> {
  const origin = request?.headers.get('Origin')?.trim().replace(/\/+$/, '');
  const allowedList = parseAllowedOrigins(env);
  const defaultOrigin = allowedList[0] ?? '';
  let allowedOrigin = defaultOrigin;

  if (origin) {
    if (allowedList.includes(origin) || isLocalhostOrigin(origin)) {
      allowedOrigin = origin;
    }
  }

  return {
    'Access-Control-Allow-Origin': allowedOrigin,
    'Access-Control-Allow-Methods': 'GET, POST, PUT, PATCH, DELETE, OPTIONS',
    'Access-Control-Allow-Headers':
      'Authorization, Content-Type, Accept, Origin, X-Requested-With, X-Installation-Id, X-Device-Id, X-Device-Rate-Limit-Hash, X-Profile-Id',
    'Access-Control-Expose-Headers': 'X-Media-Views-Remaining',
    'Access-Control-Allow-Credentials': 'true',
    'Access-Control-Max-Age': '86400',
    Vary: 'Origin',
  };
}

export function withCors(response: Response, env: Env, request?: Request): Response {
  const headers = new Headers(response.headers);
  for (const [key, value] of Object.entries(corsHeaders(env, request))) {
    headers.set(key, value);
  }
  return new Response(response.body, {
    status: response.status,
    statusText: response.statusText,
    headers,
  });
}

export function handlePreflight(env: Env, request?: Request): Response {
  return new Response(null, {
    status: 204,
    headers: corsHeaders(env, request),
  });
}
