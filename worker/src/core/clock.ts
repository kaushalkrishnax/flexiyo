export interface Clock {
  now(): Date;
  nowMs(): number;
  nowSeconds(): number;
}

export class SystemClock implements Clock {
  now(): Date {
    return new Date();
  }

  nowMs(): number {
    return Date.now();
  }

  nowSeconds(): number {
    return Math.floor(Date.now() / 1000);
  }
}

export function utcDayString(now: Date = new Date()): string {
  return now.toISOString().slice(0, 10);
}
