import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { appErrorToResponse, jsonResponse } from '../../core/http.js';
import { readJsonBody } from '../../core/validation.js';
import { authMiddleware } from '../../middleware/auth.js';
import { rateLimitMiddleware } from '../../middleware/rateLimit.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import { gateUnlockSchema } from './data-export.dto.js';
import type { DataExportService } from './data-export.service.js';

const GATE_CSP =
  "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; form-action 'self'";

const GATE_HTML = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>Flexiyo Data Export</title>
<style>
  body{font-family:system-ui,-apple-system,sans-serif;background:#0e0f12;color:#f5f6f8;margin:0;display:flex;min-height:100vh;align-items:center;justify-content:center;padding:20px}
  main{max-width:420px;width:100%;background:#17191f;border:1px solid #262933;border-radius:14px;padding:24px}
  h1{font-size:20px;margin:0 0 8px}
  p{font-size:14px;color:#aeb4c0;line-height:1.5;margin:0 0 16px}
  label{display:block;font-size:13px;margin-bottom:6px;color:#d6dae3}
  input{width:100%;box-sizing:border-box;padding:10px 12px;border-radius:8px;border:1px solid #343946;background:#0e0f12;color:#fff;font-size:15px}
  button{margin-top:14px;width:100%;padding:11px;border:0;border-radius:8px;background:#4f7cff;color:#fff;font-size:15px;font-weight:600;cursor:pointer}
  button:disabled{opacity:.6;cursor:not-allowed}
  #status{margin-top:14px;font-size:13px;color:#f28b82}
  #ready{margin-top:14px;display:none}
  #ready a{display:inline-block;padding:10px 14px;background:#22c55e;color:#052e16;border-radius:8px;text-decoration:none;font-weight:600}
</style>
</head>
<body>
<main>
  <h1>Download Flexiyo Archive</h1>
  <p>Enter your Flexiyo account password to generate a temporary 30-minute download link for your encrypted archive.</p>
  <form id="unlockForm">
    <label for="pw">Account password</label>
    <input id="pw" type="password" autocomplete="current-password" required />
    <button id="submitBtn" type="submit">Unlock Download</button>
  </form>
  <div id="status" role="alert"></div>
  <div id="ready">
    <p id="meta"></p>
    <a id="downloadLink" href="#" rel="noreferrer">Download ZIP</a>
  </div>
</main>
<script>
const form = document.getElementById('unlockForm');
const pwInput = document.getElementById('pw');
const btn = document.getElementById('submitBtn');
const statusEl = document.getElementById('status');
const readyEl = document.getElementById('ready');
const metaEl = document.getElementById('meta');
const linkEl = document.getElementById('downloadLink');
const token = new URLSearchParams(window.location.search).get('token') || '';
form.addEventListener('submit', async (ev) => {
  ev.preventDefault();
  statusEl.textContent = '';
  readyEl.style.display = 'none';
  if (!token) { statusEl.textContent = 'Missing download token.'; return; }
  btn.disabled = true;
  try {
    const res = await fetch('/api/v1/exports/gate/unlock', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ token, password: pwInput.value }),
    });
    const data = await res.json();
    if (!res.ok) { statusEl.textContent = data.error || 'Unable to unlock download.'; return; }
    linkEl.href = data.downloadUrl;
    const mb = (Number(data.sizeBytes || 0) / (1024 * 1024)).toFixed(2);
    metaEl.textContent = data.filename + ' (' + mb + ' MiB). Link valid for 30 minutes.';
    readyEl.style.display = 'block';
    pwInput.value = '';
  } catch {
    statusEl.textContent = 'Network error. Try again.';
  } finally {
    btn.disabled = false;
  }
});
</script>
</body>
</html>`;

export function createDataExportRouter(
  getService: (request: Request, env: Env) => DataExportService,
) {
  const router = Router();

  router.post(
    '/api/v1/exports',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      try {
        const job = await getService(request, env).createExportJob(
          authReq.user.sub,
          authReq.profileId,
        );
        return jsonResponse(job, 202);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/api/v1/exports/current',
    rateLimitMiddleware({ limit: 30, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      try {
        const job = await getService(request, env).getCurrentExport(authReq.user.sub);
        return jsonResponse({ export: job }, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get('/download-export', () => {
    return new Response(GATE_HTML, {
      status: 200,
      headers: {
        'Content-Type': 'text/html; charset=utf-8',
        'Cache-Control': 'no-store',
        'Referrer-Policy': 'no-referrer',
        'X-Content-Type-Options': 'nosniff',
        'X-Frame-Options': 'DENY',
        'Content-Security-Policy': GATE_CSP,
      },
    });
  });

  router.post(
    '/api/v1/exports/gate/unlock',
    rateLimitMiddleware({ limit: 20, windowMs: 60_000 }) as never,
    async (request: IRequest, env: Env): Promise<Response> => {
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = gateUnlockSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed' }, 400);
      }
      const clientIp =
        request.headers.get('CF-Connecting-IP') ||
        request.headers.get('X-Forwarded-For')?.split(',')[0]?.trim() ||
        'unknown';
      try {
        const result = await getService(request, env).unlockExportGate({
          token: parsed.data.token,
          password: parsed.data.password,
          clientIp,
        });
        return jsonResponse(result, 200, {
          'Cache-Control': 'no-store',
          'Referrer-Policy': 'no-referrer',
          'X-Content-Type-Options': 'nosniff',
        });
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  return router;
}
