import { cloudflareTest, readD1Migrations } from '@cloudflare/vitest-plugin';
import { generateKeyPairSync } from 'node:crypto';
import { defineConfig } from 'vitest/config';

// A throwaway service account lets push tests sign OAuth assertions without
// any real credentials. Tests mock the OAuth/FCM endpoints.
function testServiceAccount(): string {
  const { privateKey } = generateKeyPairSync('rsa', { modulusLength: 2048 });
  const pem = privateKey.export({ type: 'pkcs8', format: 'pem' }).toString();
  return JSON.stringify({
    project_id: 'test-project',
    client_email: 'test-svc@test.iam.gserviceaccount.com',
    private_key: pem,
  });
}

// Real schema for the integration tests: migrations are applied once per test
// runtime (see tests/apply-migrations.ts) instead of hand-rolled table fakes.
export default defineConfig({
  plugins: [
    cloudflareTest(async () => ({
      wrangler: { configPath: './wrangler.toml' },
      remoteBindings: false,
      miniflare: {
        // Production uses Turso; tests exercise the D1 schema locally.
        d1Databases: ['DB'],
        bindings: {
          TEST_MIGRATIONS: await readD1Migrations('./migrations'),
          // Fixed secrets so tests never depend on a local .dev.vars file.
          JWT_SECRET: 'test-secret-at-least-32-characters-long',
          CORS_ORIGIN: 'http://localhost',
          FCM_SERVICE_ACCOUNT: testServiceAccount(),
        },
      },
    })),
  ],
  test: {
    setupFiles: ['./tests/apply-migrations.ts'],
    // Hibernatable WebSockets and per-file storage snapshots are incompatible;
    // tests reset state explicitly, and sequential files avoid migration races.
    isolate: false,
    maxWorkers: 1,
  },
});
