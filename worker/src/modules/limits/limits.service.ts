import type { Clock } from '../../core/clock.js';
import type { LimitsRepository } from './limits.repository.interface.js';
import type { LimitScope } from './limits.types.js';

export class LimitsService {
  constructor(
    private readonly limitsRepo: LimitsRepository,
    private readonly clock: Clock,
  ) {}

  reserve(
    scope: LimitScope,
    userId: string,
    period: string,
    amount: number,
    cap: number,
  ): Promise<number | null> {
    return this.limitsRepo.reserve(scope, userId, period, amount, cap, this.clock.nowSeconds());
  }

  getUsed(scope: LimitScope, userId: string, period: string): Promise<number> {
    return this.limitsRepo.getUsed(scope, userId, period);
  }

  addUsage(
    scope: LimitScope,
    userId: string,
    period: string,
    amount: number,
  ): Promise<number> {
    return this.limitsRepo.addUsage(scope, userId, period, amount, this.clock.nowSeconds());
  }

  release(scope: LimitScope, userId: string, period: string, amount: number): Promise<void> {
    return this.limitsRepo.release(scope, userId, period, amount, this.clock.nowSeconds());
  }
}
