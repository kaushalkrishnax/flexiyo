import type { CreateReportRecord, ReporterReportRow } from './reports.types.js';

export interface ReportsRepository {
  findProfile(profileId: string): Promise<{ id: string; username: string; name: string | null } | null>;
  findFlick(flickId: string): Promise<{ id: string; profileId: string; flickUrl: string; captionCiphertext: string | null } | null>;
  findMessageReportRow(
    messageId: string,
    chatId: string,
  ): Promise<{
    id: string;
    createdAt: number;
    vaultId: string | null;
    v0Content: string | null;
    v1Content: string | null;
    v2Content: string | null;
  } | null>;
  listMessageContext(
    chatId: string,
    anchorCreatedAt: number,
    anchorId: string,
  ): Promise<{
    previousCursor: unknown[];
    nextCursor: unknown[];
  }>;
  listChatContext(chatId: string): Promise<unknown[]>;
  findChatTarget(
    chatId: string,
    reporterProfileId: string,
  ): Promise<{ otherProfileId: string } | null>;
  findMessageTarget(
    messageId: string,
    reporterProfileId: string,
  ): Promise<{ chatId: string; ownerProfileId: string | null; ownerUserId: string | null; vaultId: string | null } | null>;
  holdMessage(messageId: string, chatId: string, isGroup: boolean): Promise<boolean>;
  countRecentByReporter(reporterProfileId: string, sinceSec: number): Promise<number>;
  createReport(record: CreateReportRecord): Promise<void>;
  listByReporter(
    reporterProfileId: string,
    limit: number,
    beforeCreatedAt?: number | null,
    beforeId?: string | null,
  ): Promise<ReporterReportRow[]>;
}
