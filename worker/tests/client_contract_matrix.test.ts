import { describe, expect, it } from 'vitest';

const controllerFiles = import.meta.glob('../src/modules/*/*.controller.ts', {
  query: '?raw',
  import: 'default',
  eager: true,
}) as Record<string, string>;

const dartFiles = import.meta.glob('../../lib/**/*.dart', {
  query: '?raw',
  import: 'default',
  eager: true,
}) as Record<string, string>;

const testFiles = import.meta.glob('./*.test.ts', {
  query: '?raw',
  import: 'default',
  eager: true,
}) as Record<string, string>;

type HttpMethod = 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE';

interface RouteEntry {
  method: HttpMethod;
  path: string;
  regex: RegExp;
}

interface ClientCall {
  method: HttpMethod;
  path: string;
  source: string;
}

function normalizePath(raw: string): string {
  let p = raw.trim();
  const qIdx = p.indexOf('?');
  if (qIdx >= 0) p = p.slice(0, qIdx);
  p = p.replace(/\$query$/, '');
  // Collapse Dart string interpolations and JS route params into a single token segment.
  p = p.replace(/\$\{[^}]+\}/g, ':param');
  p = p.replace(/\$[A-Za-z_][A-Za-z0-9_]*/g, ':param');
  p = p.replace(/:([A-Za-z_][A-Za-z0-9_]*)/g, ':param');
  p = p.replace(/\/+/g, '/');
  if (p.length > 1 && p.endsWith('/')) p = p.slice(0, -1);
  return p;
}

function routePathToRegex(path: string): RegExp {
  const escaped = path
    .split('/')
    .map((seg) => {
      if (seg === ':param') return '[^/]+';
      return seg.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    })
    .join('/');
  return new RegExp(`^${escaped}$`);
}

function extractServerRoutes(): RouteEntry[] {
  const routes: RouteEntry[] = [];
  const methods: HttpMethod[] = ['GET', 'POST', 'PUT', 'PATCH', 'DELETE'];

  for (const source of Object.values(controllerFiles)) {
    const routerMatches = [...source.matchAll(/const\s+(\w+)\s*=\s*Router\(\s*(?:\{\s*base:\s*['"]([^'"]+)['"]\s*\})?\s*\)/g)];
    if (routerMatches.length === 0) continue;

    for (let i = 0; i < routerMatches.length; i += 1) {
      const varName = routerMatches[i][1];
      const base = routerMatches[i][2] ?? '';
      const start = routerMatches[i].index ?? 0;
      const end = i + 1 < routerMatches.length ? (routerMatches[i + 1].index ?? source.length) : source.length;
      const segment = source.slice(start, end);

      const methodRegex = new RegExp(
        `${varName}\\.(get|post|put|patch|delete)\\s*\\(\\s*['"]([^'"]+)['"]`,
        'g',
      );
      for (const m of segment.matchAll(methodRegex)) {
        const method = m[1].toUpperCase() as HttpMethod;
        if (!methods.includes(method)) continue;
        const subPath = m[2];
        const full = normalizePath(`${base}${subPath === '/' ? '' : subPath}`);
        routes.push({ method, path: full, regex: routePathToRegex(full) });
      }
    }
  }
  return routes;
}

function shouldIgnoreClientPath(path: string): boolean {
  if (!path.startsWith('/api/')) return true;
  // Ignore direct static media and WebSocket upgrade endpoints.
  if (path.endsWith('/ws')) return true;
  if (path.includes('/ws/')) return true;
  if (path.startsWith('/api/media/public/')) return true;
  if (path.startsWith('/api/media/file/')) return true;
  return false;
}

function extractClientCalls(): ClientCall[] {
  const calls: ClientCall[] = [];
  const seen = new Set<string>();

  const helpers: Array<{ regex: RegExp; method: HttpMethod }> = [
    { regex: /\b_get\(\s*['"](\/api\/[^'"]+)['"]/g, method: 'GET' },
    { regex: /\b_getFollowList\(\s*['"](\/api\/[^'"]+)['"]/g, method: 'GET' },
    { regex: /\b_post\(\s*['"](\/api\/[^'"]+)['"]/g, method: 'POST' },
    { regex: /\b_authPost\(\s*['"](\/api\/[^'"]+)['"]/g, method: 'POST' },
    { regex: /\b_uploadProfileImage\(\s*['"](\/api\/[^'"]+)['"]/g, method: 'POST' },
    { regex: /\b_put\(\s*['"](\/api\/[^'"]+)['"]/g, method: 'PUT' },
    { regex: /\b_patch\(\s*['"](\/api\/[^'"]+)['"]/g, method: 'PATCH' },
    { regex: /\b_delete\(\s*['"](\/api\/[^'"]+)['"]/g, method: 'DELETE' },
    { regex: /\b_deleteProfileImage\(\s*['"](\/api\/[^'"]+)['"]/g, method: 'DELETE' },
    { regex: /\b_dio\.get(?:<[^>]+>)?\(\s*['"](\/api\/[^'"]+)['"]/g, method: 'GET' },
    { regex: /\b_dio\.post(?:<[^>]+>)?\(\s*['"](\/api\/[^'"]+)['"]/g, method: 'POST' },
    { regex: /\b_dio\.put(?:<[^>]+>)?\(\s*['"](\/api\/[^'"]+)['"]/g, method: 'PUT' },
    { regex: /\b_dio\.patch(?:<[^>]+>)?\(\s*['"](\/api\/[^'"]+)['"]/g, method: 'PATCH' },
    { regex: /\b_dio\.delete(?:<[^>]+>)?\(\s*['"](\/api\/[^'"]+)['"]/g, method: 'DELETE' },
  ];

  for (const [file, content] of Object.entries(dartFiles)) {
    for (const helper of helpers) {
      for (const match of content.matchAll(helper.regex)) {
        const path = normalizePath(match[1]);
        if (shouldIgnoreClientPath(path)) continue;
        const key = `${helper.method} ${path}`;
        if (seen.has(key)) continue;
        seen.add(key);
        calls.push({ method: helper.method, path, source: file });
      }
    }
  }
  return calls;
}

describe('client/server API contract matrix', () => {
  it('every API path called from lib/**/*.dart exists on a server controller with matching HTTP method', () => {
    const routes = extractServerRoutes();
    const calls = extractClientCalls();

    expect(routes.length).toBeGreaterThan(20);
    expect(calls.length).toBeGreaterThan(20);

    const mismatches: string[] = [];
    for (const call of calls) {
      const matched = routes.some(
        (route) => route.method === call.method && route.regex.test(call.path),
      );
      if (!matched) {
        mismatches.push(`${call.method} ${call.path} (${call.source})`);
      }
    }

    expect(mismatches).toEqual([]);
  });

  it('no worker test calls removed /api/users/me or /api/profiles/me routes', () => {
    const forbidden = /['"`]\/api\/(?:users|profiles)\/me(?:['"`?]|$)/;
    const offenders: string[] = [];

    for (const [file, content] of Object.entries(testFiles)) {
      if (file.endsWith('client_contract_matrix.test.ts')) continue;
      if (forbidden.test(content)) {
        offenders.push(file);
      }
    }

    expect(offenders).toEqual([]);
  });
});
