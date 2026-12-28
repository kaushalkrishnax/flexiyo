export type AccountResetStatus =
  | 'scheduled'
  | 'waiting_export'
  | 'pending_deletion'
  | 'deleting'
  | 'completed'
  | 'canceled';

export type ResetDeletionPhase = 'pins' | 'media' | 'flick_reactions' | 'flicks' | 'messages';

export const RESET_PHASE_ORDER: readonly ResetDeletionPhase[] = [
  'pins',
  'media',
  'flick_reactions',
  'flicks',
  'messages',
];

export interface ResetCursor {
  phase: ResetDeletionPhase;
  lastCreatedAt?: number;
  lastId?: string;
}

export interface AccountResetJobRecord {
  id: string;
  userId: string;
  profileId: string;
  includeExport: boolean;
  exportJobId: string | null;
  status: AccountResetStatus;
  requestedAt: number;
  resetAt: number;
  canceledAt: number | null;
  completedAt: number | null;
  cursorJson: string | null;
  lockedUntil: number | null;
  lastError: string | null;
  createdAt: number;
  updatedAt: number;
}

export interface AccountResetPublicDto {
  id: string;
  includeExport: boolean;
  exportJobId: string | null;
  status: AccountResetStatus;
  requestedAt: number;
  resetAt: number;
  canceledAt: number | null;
  completedAt: number | null;
  lastError: string | null;
  createdAt: number;
  updatedAt: number;
}

export interface DeletionBudgetRecord {
  monthKey: string;
  readsUsed: number;
  readLimit: number;
  writesUsed: number;
  writeLimit: number;
  updatedAt: number;
}

export interface PhaseBatchResult {
  rowsScanned: number;
  rowsDeletedOrUpdated: number;
  r2KeysToDelete: string[];
  nextCursor: { lastCreatedAt: number; lastId: string } | null;
  done: boolean;
}

export function toAccountResetPublicDto(job: AccountResetJobRecord): AccountResetPublicDto {
  return {
    id: job.id,
    includeExport: job.includeExport,
    exportJobId: job.exportJobId,
    status: job.status,
    requestedAt: job.requestedAt,
    resetAt: job.resetAt,
    canceledAt: job.canceledAt,
    completedAt: job.completedAt,
    lastError: job.lastError,
    createdAt: job.createdAt,
    updatedAt: job.updatedAt,
  };
}

export function parseResetCursor(raw: string | null): ResetCursor {
  if (!raw) return { phase: 'pins' };
  try {
    const parsed = JSON.parse(raw) as Partial<ResetCursor>;
    if (parsed.phase && RESET_PHASE_ORDER.includes(parsed.phase)) {
      return {
        phase: parsed.phase,
        lastCreatedAt: typeof parsed.lastCreatedAt === 'number' ? parsed.lastCreatedAt : undefined,
        lastId: typeof parsed.lastId === 'string' ? parsed.lastId : undefined,
      };
    }
  } catch {
    return { phase: 'pins' };
  }
  return { phase: 'pins' };
}
