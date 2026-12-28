import type { AccountResetService } from './account-reset.service.js';

export async function runAdvanceResetsJob(service: AccountResetService): Promise<void> {
  await service.advanceDueResets();
}

export async function runBudgetedResetDeletionJob(service: AccountResetService): Promise<void> {
  await service.processBudgetedDeletionBatch();
}
