import type { MaintenanceService } from './maintenance.service.js';

export function runPruneOperationalDataJob(
  maintenanceService: MaintenanceService,
): Promise<void> {
  return maintenanceService.pruneOperationalData();
}
