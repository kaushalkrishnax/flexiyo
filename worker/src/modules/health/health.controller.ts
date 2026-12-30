import { Router } from 'itty-router';
import { jsonResponse } from '../../core/http.js';

export function createHealthRouter() {
  const router = Router();
  router.get('/health', () => jsonResponse({ ok: true }, 200));
  router.get('/api/health', () => jsonResponse({ ok: true }, 200));
  return router;
}
