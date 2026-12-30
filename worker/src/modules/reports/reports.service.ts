import { AppError } from '../../core/app-error.js';
import type { Clock } from '../../core/clock.js';
import type { CreateReportInput } from './reports.dto.js';
import type { ReportsRepository } from './reports.repository.interface.js';

const MAX_REPORTS_PER_HOUR = 15;
const RATE_WINDOW_SEC = 3600;

export class ReportsService {
  constructor(
    private readonly repo: ReportsRepository,
    private readonly clock: Clock,
  ) {}

  async submitReport(
    reporterUserId: string,
    reporterProfileId: string,
    input: CreateReportInput,
  ): Promise<{ id: string; status: 'open'; createdAt: number }> {
    const nowSec = this.clock.nowSeconds();
    const recentCount = await this.repo.countRecentByReporter(
      reporterUserId,
      nowSec - RATE_WINDOW_SEC,
    );
    if (recentCount >= MAX_REPORTS_PER_HOUR) {
      throw new AppError(
        'RATE_LIMITED',
        'Too many reports submitted recently. Please try again later.',
        429,
      );
    }

    const target = await this.repo.resolveTarget(
      input.targetType,
      input.targetId,
      reporterProfileId,
    );
    if (!target) {
      throw new AppError('NOT_FOUND', 'Reported target was not found', 404);
    }

    if (target.ownerUserId && target.ownerUserId === reporterUserId) {
      throw new AppError('INVALID_TARGET', 'You cannot report your own content', 400);
    }

    const id = crypto.randomUUID();
    const details = input.details && input.details.length > 0 ? input.details : null;
    const rawContext = input.context ? JSON.stringify(input.context) : null;
    const contextJson =
      rawContext && rawContext.length <= 200_000 ? rawContext : null;

    await this.repo.createReport({
      id,
      reporterUserId,
      targetType: input.targetType,
      targetId: input.targetId,
      targetOwnerUserId: target.ownerUserId,
      reason: input.reason,
      details,
      contextJson,
      createdAt: nowSec,
    });

    return {
      id,
      status: 'open',
      createdAt: nowSec,
    };
  }
}
