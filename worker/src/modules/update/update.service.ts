import type { AppConfig } from '../../core/config.js';
import { AppError } from '../../core/app-error.js';
import type { ReleaseAsset, ReleasesPort } from '../../ports/releases.port.js';
import type { CheckUpdateInput, CheckUpdateOutputDto } from './update.dto.js';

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
  return assets.find(
    (a) =>
      a.name === expectedUpperName ||
      a.name === expectedLowerName ||
      a.name.toLowerCase() === expectedUpperName.toLowerCase() ||
      a.name === expectedShortName ||
      (a.name.endsWith('.apk') && a.name.includes(targetArch) && a.name.startsWith('Flexiyo-')),
  );
}

// True when latest is strictly newer than current including prerelease precedence.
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

// Stable releases X.Y.Z are high severity; prereleases are low.
export function getSeverity(version: string): 'high' | 'low' {
  return /^\d+\.\d+\.\d+$/.test(version) ? 'high' : 'low';
}

export class UpdateService {
  constructor(
    private readonly releasesPort: ReleasesPort,
    private readonly config: Pick<AppConfig, 'updateGithubRepo'>,
  ) {}

  async checkForUpdate(input: CheckUpdateInput): Promise<CheckUpdateOutputDto> {
    if (input.platform !== 'android') {
      throw new AppError('UNSUPPORTED_PLATFORM', 'Updates are only supported on Android', 400);
    }

    if (typeof input.version !== 'string' || input.version.trim().length === 0) {
      throw new AppError('VERSION_REQUIRED', 'Version required', 400);
    }

    const repo = this.config.updateGithubRepo.trim();
    if (!repo) {
      throw new AppError('UPDATE_REPO_MISSING', 'Update repository not configured', 500);
    }

    let result;
    try {
      result = await this.releasesPort.listReleases(repo);
    } catch (e) {
      console.error('Update check failed:', e);
      throw new AppError('UPDATE_CHECK_FAILED', 'Update check failed', 500);
    }

    if (!result.ok) {
      console.error('GitHub API failed:', result.status, result.detail);
      throw new AppError('GITHUB_API_FAILED', 'GitHub API failed', 502);
    }

    const releases = result.releases
      .filter((release) => !release.draft && release.tag_name && release.assets)
      .sort((a, b) =>
        String(b.published_at ?? '').localeCompare(String(a.published_at ?? '')),
      );

    if (releases.length === 0) {
      throw new AppError('NO_RELEASES', 'No published releases found', 404);
    }

    const archKey = typeof input.arch === 'string' ? input.arch : '';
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
      throw new AppError('NO_APK_FOR_ARCH', `No APK found for arch: ${archKey || 'unknown'}`, 404);
    }

    const { release, latestVersion, apk } = selected;
    return {
      updateAvailable: isNewerVersion(latestVersion, input.version),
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
  }
}
