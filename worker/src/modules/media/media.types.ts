export type ViewPolicy = 'once' | 'twice' | 'unlimited';
export type MediaKind = 'image' | 'voice';

export interface MediaRecord {
  id: string;
  chatId: string;
  senderProfileId: string;
  kind: MediaKind;
  viewPolicy: ViewPolicy;
  size: number;
  mimeType: string | null;
  r2Key: string;
  durationMs: number | null;
  createdAt: number;
  expiresAt: number;
  consumed: number;
}

export interface MediaDto {
  id: string;
  kind: MediaKind;
  viewPolicy: ViewPolicy;
  size: number;
  durationMs: number | null;
  createdAt: number;
}

export interface ExpiredMediaRef {
  id: string;
  r2Key: string;
}

const VIEW_LIMITS: Record<'once' | 'twice', number> = { once: 1, twice: 2 };

export function viewLimit(policy: ViewPolicy): number | null {
  return policy === 'unlimited' ? null : VIEW_LIMITS[policy];
}

export interface ViewDecision {
  allowed: boolean;
  final: boolean;
  remaining: number | null;
}

// Evaluates recipient fetch against view policy using prior consumed views.
export function decideView(policy: ViewPolicy, priorViews: number): ViewDecision {
  if (policy === 'unlimited') {
    return { allowed: true, final: false, remaining: null };
  }
  const limit = VIEW_LIMITS[policy];
  if (priorViews >= limit) {
    return { allowed: false, final: true, remaining: 0 };
  }
  const remaining = limit - (priorViews + 1);
  return { allowed: true, final: remaining === 0, remaining };
}
