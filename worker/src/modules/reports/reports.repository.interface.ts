import type { CreateReportRecord, ReportTargetType } from './reports.types.js';

export interface ResolvedReportTarget {
  ownerUserId: string | null;
}

export interface ReportsRepository {
  resolveTarget(
    targetType: ReportTargetType,
    targetId: string,
    reporterProfileId: string,
  ): Promise<ResolvedReportTarget | null>;
  countRecentByReporter(reporterUserId: string, sinceSec: number): Promise<number>;
  createReport(record: CreateReportRecord): Promise<void>;
}
