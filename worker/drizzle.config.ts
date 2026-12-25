import { defineConfig } from 'drizzle-kit';

export default defineConfig({
  dialect: 'turso',
  schema: './src/database/schema.ts',
  out: './migrations',
  dbCredentials: {
    url: process.env.TURSO_DB_URL ?? '',
    authToken: process.env.TURSO_DB_TOKEN,
  },
});
