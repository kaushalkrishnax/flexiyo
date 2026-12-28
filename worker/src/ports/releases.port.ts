export interface ReleaseAsset {
  name: string;
  browser_download_url: string;
  size: number;
  digest?: string | null;
  download_count?: number;
  created_at?: string | null;
}

export interface GithubRelease {
  tag_name?: string;
  name?: string | null;
  published_at?: string | null;
  html_url?: string | null;
  body?: string | null;
  draft?: boolean;
  assets?: ReleaseAsset[];
}

export interface ReleasesPort {
  listReleases(repo: string): Promise<
    | { ok: true; releases: GithubRelease[] }
    | { ok: false; status: number; detail: string }
  >;
}
