import type { GithubRelease, ReleasesPort } from '../ports/releases.port.js';

export class GithubReleasesAdapter implements ReleasesPort {
  constructor(private readonly token?: string) {}

  async listReleases(repo: string): Promise<
    | { ok: true; releases: GithubRelease[] }
    | { ok: false; status: number; detail: string }
  > {
    const res = await fetch(
      `https://api.github.com/repos/${repo}/releases?per_page=30`,
      {
        headers: {
          Accept: 'application/vnd.github+json',
          'User-Agent': 'Flexiyo App',
          ...(this.token ? { Authorization: `Bearer ${this.token}` } : {}),
        },
      },
    );

    if (!res.ok) {
      const detail = await res.text().catch(() => '');
      return { ok: false, status: res.status, detail };
    }

    const releases = (await res.json()) as GithubRelease[];
    return { ok: true, releases };
  }
}
