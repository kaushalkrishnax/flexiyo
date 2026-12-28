import { AppError, toLegacyErrorBody } from './app-error.js';

export function jsonResponse(
  payload: unknown,
  status = 200,
  extraHeaders?: Record<string, string>,
): Response {
  return new Response(JSON.stringify(payload), {
    status,
    headers: {
      'Content-Type': 'application/json',
      ...(extraHeaders ?? {}),
    },
  });
}

export function errorResponse(
  error: string,
  status = 400,
  extra?: Record<string, unknown>,
): Response {
  return jsonResponse({ error, ...(extra ?? {}) }, status);
}

export function appErrorToResponse(error: AppError): Response {
  return jsonResponse(toLegacyErrorBody(error), error.status);
}
