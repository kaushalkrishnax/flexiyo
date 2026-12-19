import { IRequest, Router } from 'itty-router';
import type { Env } from '../types.js';
import { rateLimitMiddleware } from '../middleware/rateLimit.js';
import { readJsonBody } from '../utils/http.js';

export const updateRouter = Router({ base: '/api/update' });

// GitHub repository that publishes Flexiyo release APKs (override via UPDATE_GITHUB_REPO).
const DEFAULT_UPDATE_REPO = 'kaushalkrishnax/flexiyo';

export interface ReleaseAsset {
  name: string;
  browser_download_url: string;
  size: number;
  digest?: string | null;
  download_count?: number;
  created_at?: string | null;
}

export function findMatchingApkAsset(
  assets: ReleaseAsset[],
  arch: string,
  version?: string,
): ReleaseAsset | undefined {
  const targetArch = arch || 'arm64-v8a';
  const expectedUpperName = version
    ? `Flexiyo-${version}-${targetArch}-RELEASE.apk`
    : `Flexiyo-${targetArch}-RELEASE.apk`;
  const expectedLowerName = version
    ? `Flexiyo-${version}-${targetArch}-release.apk`
    : `Flexiyo-${targetArch}-release.apk`;
  const expectedShortName = version
    ? `Flexiyo-${version}-${targetArch}.apk`
    : `Flexiyo-${targetArch}.apk`;
  return (
    assets.find(
      (a) =>
        a.name === expectedUpperName ||
        a.name === expectedLowerName ||
        a.name.toLowerCase() === expectedUpperName.toLowerCase() ||
        a.name === expectedShortName ||
        (a.name.endsWith('.apk') && a.name.includes(targetArch) && a.name.startsWith('Flexiyo-')),
    )
  );
}

// True when `latest` is strictly newer than `current`, including prerelease precedence (`beta.2` > `beta.1` and stable > any prerelease).
export function isNewerVersion(latest: string, current: string): boolean {
  const parse = (version: string) => {
    const [withoutBuild, build] = version.trim().replace(/^v/i, '').split('+', 2);
    const [core, prerelease] = withoutBuild.split('-', 2);
    const coreParts = core.split('.').map((part) => Number.parseInt(part, 10));
    return {
      core: [coreParts[0] || 0, coreParts[1] || 0, coreParts[2] || 0],
      prerelease: prerelease?.split('.') ?? [],
      build,
    };
  };

  const l = parse(latest);
  const c = parse(current);
  for (let i = 0; i < l.core.length; i++) {
    if (l.core[i] > c.core[i]) return true;
    if (l.core[i] < c.core[i]) return false;
  }

  if (l.prerelease.length === 0 || c.prerelease.length === 0) {
    return l.prerelease.length === 0 && c.prerelease.length > 0;
  }

  const length = Math.max(l.prerelease.length, c.prerelease.length);
  for (let i = 0; i < length; i++) {
    if (i >= l.prerelease.length) return false;
    if (i >= c.prerelease.length) return true;
    const left = l.prerelease[i];
    const right = c.prerelease[i];
    if (left === right) continue;
    const leftNumber = /^\d+$/.test(left) ? Number(left) : null;
    const rightNumber = /^\d+$/.test(right) ? Number(right) : null;
    if (leftNumber != null && rightNumber != null) {
      return leftNumber > rightNumber;
    }
    if (leftNumber != null) return true;
    if (rightNumber != null) return false;
    return left > right;
  }
  return false;
}

// Parses a release body into `{ section: [items] }` from bold headings and `*` bullets.
export function parseChangelog(body: string): Record<string, string[]> {
  const sections: Record<string, string[]> = {};
  let currentSection = '';

  for (const line of body.split('\n')) {
    const heading = line.match(/^\*\*(.+)\*\*$/);
    if (heading) {
      currentSection = heading[1].trim();
      sections[currentSection] = [];
    } else if (currentSection && line.trim().startsWith('*')) {
      sections[currentSection].push(line.replace(/^\*\s*/, '').trim());
    }
  }

  return sections;
}

function formatBytes(bytes: number): string {
  const mb = bytes / (1024 * 1024);
  return `${mb.toFixed(1)} MB`;
}

// Stable releases (X.Y.Z) are 'high' severity; pre releases (beta/rc) 'low'.
export function getSeverity(version: string): 'high' | 'low' {
  return /^\d+\.\d+\.\d+$/.test(version) ? 'high' : 'low';
}

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

let cachedStableRelease: {
  payload: Record<string, unknown>;
  expiresAt: number;
} | null = null;
const STABLE_RELEASE_CACHE_MS = 10 * 60 * 1000;

updateRouter.get(
  '/stable-latest',
  // @ts-ignore
  rateLimitMiddleware({ limit: 60, windowMs: 60_000 }),
  // @ts-ignore
  async (_request: IRequest, env: Env): Promise<Response> => {
    const now = Date.now();
    if (cachedStableRelease && cachedStableRelease.expiresAt > now) {
      return new Response(JSON.stringify(cachedStableRelease.payload), {
        status: 200,
        headers: {
          'Content-Type': 'application/json',
          'Cache-Control': 'public, max-age=300',
        },
      });
    }

    const repo = (env.UPDATE_GITHUB_REPO || DEFAULT_UPDATE_REPO).trim();
    if (!repo) {
      return json({ error: 'Update repository not configured' }, 500);
    }

    try {
      const res = await fetch(`https://api.github.com/repos/${repo}/releases/latest`, {
        headers: {
          Accept: 'application/vnd.github+json',
          'User-Agent': 'Flexiyo App',
          ...(env.GITHUB_TOKEN ? { Authorization: `Bearer ${env.GITHUB_TOKEN}` } : {}),
        },
      });
      if (!res.ok) {
        return json({ error: 'GitHub API failed' }, 502);
      }
      const release = (await res.json()) as {
        tag_name?: string;
        name?: string | null;
        published_at?: string | null;
        html_url?: string | null;
        draft?: boolean;
        prerelease?: boolean;
        assets?: ReleaseAsset[];
      };
      if (release.draft === true || release.prerelease === true || !release.tag_name) {
        return json({ error: 'No stable release found' }, 404);
      }
      const version = release.tag_name.replace(/^v/i, '');
      const assets = release.assets ?? [];
      const apk =
        findMatchingApkAsset(assets, 'arm64-v8a', version) ??
        assets.find((a) => a.name.toLowerCase().endsWith('.apk'));
      const payload: Record<string, unknown> = {
        version,
        name: release.name ?? `Flexiyo ${version}`,
        publishedAt: release.published_at ?? null,
        releaseUrl: release.html_url ?? `https://github.com/${repo}/releases/latest`,
        apkUrl: apk?.browser_download_url ?? release.html_url ?? null,
        apk: apk
          ? {
              url: apk.browser_download_url,
              name: apk.name,
              size: apk.size,
              sizeFormatted: formatBytes(apk.size),
            }
          : null,
      };
      cachedStableRelease = { payload, expiresAt: now + STABLE_RELEASE_CACHE_MS };
      return new Response(JSON.stringify(payload), {
        status: 200,
        headers: {
          'Content-Type': 'application/json',
          'Cache-Control': 'public, max-age=300',
        },
      });
    } catch {
      return json({ error: 'Failed to fetch latest stable release' }, 500);
    }
  },
);

updateRouter.post(
  '/check',
  // @ts-ignore
  rateLimitMiddleware({ limit: 30, windowMs: 60_000 }),
  // @ts-ignore
  async (request: IRequest, env: Env, _ctx: ExecutionContext): Promise<Response> => {
    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const body = bodyResult.body;

    const { version, arch, platform } = (body ?? {}) as {
      version?: unknown;
      arch?: unknown;
      platform?: unknown;
    };

    if (platform !== 'android') {
      return json({ error: 'Updates are only supported on Android' }, 400);
    }

    if (typeof version !== 'string' || version.trim().length === 0) {
      return json({ error: 'Version required' }, 400);
    }

    const repo = (env.UPDATE_GITHUB_REPO || DEFAULT_UPDATE_REPO).trim();
    if (!repo) {
      return json({ error: 'Update repository not configured' }, 500);
    }

    try {
      const res = await fetch(
        `https://api.github.com/repos/${repo}/releases?per_page=30`,
        {
        headers: {
          Accept: 'application/vnd.github+json',
          'User-Agent': 'Flexiyo App',
          ...(env.GITHUB_TOKEN
            ? { Authorization: `Bearer ${env.GITHUB_TOKEN}` }
            : {}),
        },
        },
      );

      if (!res.ok) {
        console.error('GitHub API failed:', res.status, await res.text());
        return json({ error: 'GitHub API failed' }, 502);
      }

      const data = (await res.json()) as Array<{
        tag_name?: string;
        name?: string | null;
        published_at?: string | null;
        html_url?: string | null;
        body?: string | null;
        draft?: boolean;
        assets?: ReleaseAsset[];
      }>;
      const releases = data
        .filter((release) => !release.draft && release.tag_name && release.assets)
        .sort((a, b) =>
          String(b.published_at ?? '').localeCompare(String(a.published_at ?? '')),
        );
      if (releases.length === 0) {
        return json({ error: 'No published releases found' }, 404);
      }

      const archKey = typeof arch === 'string' ? arch : '';
      const selected = releases
        .map((release) => {
          const latestVersion = release.tag_name!.replace(/^v/i, '');
          return {
            release,
            latestVersion,
            apk: findMatchingApkAsset(release.assets!, archKey, latestVersion),
          };
        })
        .find((candidate) => candidate.apk);
      if (!selected || !selected.apk) {
        return json({ error: `No APK found for arch: ${archKey || 'unknown'}` }, 404);
      }

      const { release, latestVersion } = selected;
      const apk: ReleaseAsset = selected.apk as ReleaseAsset;

      const releaseInfo = {
        version: latestVersion,
        latestVersion,
        name: release.name ?? null,
        publishedAt: release.published_at ?? null,
        releaseUrl: release.html_url ?? null,
        changelog: parseChangelog(String(release.body ?? '')),
        severity: getSeverity(latestVersion),
        apkUrl: apk.browser_download_url,
        apk: {
          url: apk.browser_download_url,
          name: apk.name,
          size: apk.size,
          sizeFormatted: formatBytes(apk.size),
          digest: apk.digest ?? null,
          downloadCount: apk.download_count ?? 0,
          createdAt: apk.created_at ?? null,
        },
      };

      return json({
        updateAvailable: isNewerVersion(latestVersion, version),
        ...releaseInfo,
      });
    } catch (e) {
      console.error('Update check failed:', e);
      return json({ error: 'Update check failed' }, 500);
    }
  },
);
