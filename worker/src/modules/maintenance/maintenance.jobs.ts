import type { MaintenanceService } from './maintenance.service.js';

export function runPruneOperationalDataJob(
  maintenanceService: MaintenanceService,
): Promise<void> {
  return maintenanceService.pruneOperationalData();
}

export function runDeleteExpiredPurgedVaultsJob(
  maintenanceService: MaintenanceService,
): Promise<void> {
  return maintenanceService.deleteExpiredPurgedVaults();
}
