export type ReportTargetType = 'flick' | 'profile' | 'chat' | 'message';

export interface CreateReportRecord {
  id: string;
  reporterProfileId: string;
  reportedProfileId: string | null;
  reporterSessionId: number | null;
  type: ReportTargetType;
  content: string;
  createdAt: number;
}
