import { z } from 'zod';

export const checkUpdateSchema = z.object({
  version: z.string().min(1),
  arch: z.string().optional(),
  platform: z.literal('android'),
});

export interface CheckUpdateInput {
  version?: unknown;
  arch?: unknown;
  platform?: unknown;
}

export interface UpdateApkInfoDto {
  url: string;
  name: string;
  size: number;
  sizeFormatted: string;
  digest: string | null;
  downloadCount: number;
  createdAt: string | null;
}

export interface CheckUpdateOutputDto {
  updateAvailable: boolean;
  version: string;
  latestVersion: string;
  name: string | null;
  publishedAt: string | null;
  releaseUrl: string | null;
  changelog: Record<string, string[]>;
  severity: 'high' | 'low';
  apkUrl: string;
  apk: UpdateApkInfoDto;
}
