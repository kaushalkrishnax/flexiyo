export type ReportTargetType = 'flick' | 'profile' | 'chat' | 'message' | 'group' | 'group_message';

export type ReportReason =
  | 'csae_csam'
  | 'harassment'
  | 'spam'
  | 'hate_speech'
  | 'nudity'
  | 'impersonation'
  | 'other';

export interface CreateReportRecord {
  id: string;
  reporterUserId: string;
  targetType: ReportTargetType;
  targetId: string;
  targetOwnerUserId: string | null;
  reason: ReportReason;
  details: string | null;
  contextJson?: string | null;
  createdAt: number;
}
