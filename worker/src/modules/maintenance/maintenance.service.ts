import type { Clock } from '../../core/clock.js';
import type { StoragePort } from '../../ports/storage.port.js';
import type { MaintenanceRepository } from './maintenance.repository.interface.js';

const PRUNE_LIMIT = 1000;
const HISTORY_TRANSFER_BATCH = 100;

export class MaintenanceService {
  constructor(
    private readonly maintenanceRepo: MaintenanceRepository,
    private readonly storage: StoragePort,
    private readonly clock: Clock,
  ) {}

  async pruneOperationalData(): Promise<void> {
    const nowSec = this.clock.nowSeconds();
    const bucketCutoffSec = nowSec - 60 * 60;
    const companionCutoffSec = nowSec - 30 * 86_400;
    const transferCutoffSec = nowSec - 15 * 60;

    try {
      const expiredTransfers = await this.maintenanceRepo.listExpiredHistoryTransfers(
        transferCutoffSec,
        HISTORY_TRANSFER_BATCH,
      );
      for (const row of expiredTransfers) {
        await this.storage.delete(row.history_r2_key).catch(() => {});
        await this.maintenanceRepo.clearHistoryTransferKey(row.id);
      }
    } catch {
      // Skip cleanup if migration has not yet been applied.
    }

    await this.maintenanceRepo.pruneOperationalBatch({
      nowSec,
      bucketCutoffSec,
      companionCutoffSec,
      limit: PRUNE_LIMIT,
    });
  }

  async deleteExpiredPurgedVaults(): Promise<void> {
    const cutoffSec = this.clock.nowSeconds() - 15 * 86_400;
    await this.maintenanceRepo.deleteExpiredPurgedVaults(cutoffSec);
  }
}
