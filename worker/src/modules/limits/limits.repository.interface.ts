import type { LimitScope } from './limits.types.js';

export interface LimitsRepository {
  reserve(
    scope: LimitScope,
    userId: string,
    period: string,
    amount: number,
    cap: number,
    nowSec: number,
  ): Promise<number | null>;
  getUsed(scope: LimitScope, userId: string, period: string): Promise<number>;
  addUsage(
    scope: LimitScope,
    userId: string,
    period: string,
    amount: number,
    nowSec: number,
  ): Promise<number>;
  release(
    scope: LimitScope,
    userId: string,
    period: string,
    amount: number,
    nowSec: number,
  ): Promise<void>;
}
