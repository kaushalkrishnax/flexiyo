export class AppError extends Error {
  readonly code: string;
  readonly status: number;
  readonly details?: Record<string, unknown>;

  constructor(
    code: string,
    message: string,
    status = 400,
    details?: Record<string, unknown>,
  ) {
    super(message);
    this.name = 'AppError';
    this.code = code;
    this.status = status;
    this.details = details;
  }

  toGraphQLExtensions(): { code: string; status: number } & Record<string, unknown> {
    return {
      code: this.code,
      status: this.status,
      ...(this.details ?? {}),
    };
  }
}

export function isAppError(error: unknown): error is AppError {
  return error instanceof AppError;
}

export function toLegacyErrorBody(error: AppError): Record<string, unknown> {
  if (error.details && 'legacyBody' in error.details) {
    return error.details.legacyBody as Record<string, unknown>;
  }
  return { error: error.message };
}
