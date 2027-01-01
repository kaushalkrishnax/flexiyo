export interface ExpiredHistoryTransferRow {
  id: string;
  history_r2_key: string;
}

export interface MaintenanceRepository {
  listExpiredHistoryTransfers(transferCutoffSec: number, limit: number): Promise<ExpiredHistoryTransferRow[]>;
  clearHistoryTransferKey(id: string): Promise<void>;
  pruneOperationalBatch(params: {
    nowSec: number;
    bucketCutoffSec: number;
    companionCutoffSec: number;
    limit: number;
  }): Promise<void>;
  deleteExpiredPurgedVaults(cutoffSec: number): Promise<void>;
}
