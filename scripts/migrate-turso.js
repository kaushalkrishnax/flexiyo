import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createClient } from '../worker/node_modules/@libsql/client/lib-esm/node.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, '..');
const migrationsDir = path.join(rootDir, 'worker', 'migrations');

function parseKeyValueFile(filePath) {
  const out = {};
  if (!fs.existsSync(filePath)) return out;
  for (const rawLine of fs.readFileSync(filePath, 'utf8').split('\n')) {
    const line = rawLine.trim();
    if (!line || line.startsWith('#')) continue;
    const eq = line.indexOf('=');
    if (eq === -1) continue;
    const key = line.slice(0, eq).trim();
    let val = line.slice(eq + 1).trim();
    if (
      (val.startsWith('"') && val.endsWith('"')) ||
      (val.startsWith("'") && val.endsWith("'"))
    ) {
      val = val.slice(1, -1);
    }
    out[key] = val;
  }
  return out;
}

const envVars = {
  ...parseKeyValueFile(path.join(rootDir, 'worker', '.dev.vars')),
  ...parseKeyValueFile(path.join(rootDir, '.env')),
  ...process.env,
};

let dbUrl = envVars.TURSO_DB_URL;
if (!dbUrl) {
  const configPath = path.join(rootDir, 'worker', 'cloudflare.config.ts');
  if (fs.existsSync(configPath)) {
    const match = fs
      .readFileSync(configPath, 'utf8')
      .match(/TURSO_DB_URL:\s*bindings\.text\("([^"]+)"\)/);
    if (match) dbUrl = match[1];
  }
}

const authToken = envVars.TURSO_DB_TOKEN;
if (!dbUrl || !authToken) {
  console.error(
    'Missing TURSO_DB_URL or TURSO_DB_TOKEN. Set them in .env, worker/.dev.vars, or environment variables.',
  );
  process.exit(1);
}

if (dbUrl.startsWith('turso://')) {
  dbUrl = `libsql://${dbUrl.slice('turso://'.length)}`;
}

const client = createClient({ url: dbUrl, authToken });

await client.execute(`
  CREATE TABLE IF NOT EXISTS _turso_migrations (
    name TEXT PRIMARY KEY,
    applied_at INTEGER NOT NULL
  );
`);

const files = fs
  .readdirSync(migrationsDir)
  .filter((f) => f.endsWith('.sql'))
  .sort();

const existingRs = await client.execute('SELECT name FROM _turso_migrations');
const applied = new Set(existingRs.rows.map((r) => String(r.name)));

if (applied.size === 0) {
  const usersTable = await client.execute(
    "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'users' LIMIT 1",
  );
  if (usersTable.rows.length > 0) {
    const now = Math.floor(Date.now() / 1000);
    for (const file of files) {
      if (file <= '0015_users_username_nocase.sql') {
        await client.execute({
          sql: 'INSERT OR IGNORE INTO _turso_migrations (name, applied_at) VALUES (?, ?)',
          args: [file, now],
        });
        applied.add(file);
      }
    }
    console.log('Detected existing schema; marked 0001–0015 as applied.');
  }
}

let ran = 0;
for (const file of files) {
  if (applied.has(file)) continue;
  const sql = fs.readFileSync(path.join(migrationsDir, file), 'utf8');
  console.log(`Applying ${file}...`);
  await client.executeMultiple(sql);
  await client.execute({
    sql: 'INSERT INTO _turso_migrations (name, applied_at) VALUES (?, ?)',
    args: [file, Math.floor(Date.now() / 1000)],
  });
  ran++;
}

console.log(
  ran === 0 ? 'Turso database is up to date.' : `Applied ${ran} migration(s) to Turso.`,
);
client.close();
