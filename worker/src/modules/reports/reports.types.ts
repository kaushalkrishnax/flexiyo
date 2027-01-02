export type ReportTargetType = 'flick' | 'profile' | 'chat' | 'message';

export type ReportReason =
  | 'csae_csam'
  | 'harassment'
  | 'hate_speech'
  | 'nudity'
  | 'spam'
  | 'impersonation'
  | 'other';

export interface CreateReportRecord {
  id: string;
  reporterProfileId: string;
  reportedProfileId: string | null;
  reporterSessionId: number | null;
  type: ReportTargetType;
  reason: ReportReason;
  details: string | null;
  content: string;
  createdAt: number;
}

export interface ReporterReportRow {
  id: string;
  type: ReportTargetType;
  reason: string | null;
  status: string;
  createdAt: number;
  updatedAt: number;
  resolvedAt: number | null;
  resolutionNote: string | null;
  targetUsername: string | null;
  targetName: string | null;
}

export interface ReportTimelineEvent {
  status: string;
  at: number;
}

export interface ReporterReportItem {
  id: string;
  type: ReportTargetType;
  reason: string;
  status: string;
  createdAt: number;
  updatedAt: number;
  targetLabel: string;
  timeline: ReportTimelineEvent[];
  resolvedNote?: string;
}
