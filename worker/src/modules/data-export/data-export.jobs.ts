import type { DataExportService } from './data-export.service.js';

export async function runBuildExportsJob(service: DataExportService): Promise<void> {
  await service.processNextQueuedJob();
}

export async function runCleanupExpiredExportsJob(service: DataExportService): Promise<void> {
  await service.cleanupExpiredExports();
}
