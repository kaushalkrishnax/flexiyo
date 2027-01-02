import { is } from 'drizzle-orm';
import { getTableConfig, SQLiteTable } from 'drizzle-orm/sqlite-core';
import { describe, expect, it } from 'vitest';
import { TURSO_INDEX_STATEMENTS } from '../src/database/indexes.js';
import * as schema from '../src/database/schema.js';
import { db } from './support.js';

const SQLITE_INTERNAL_TABLES = new Set([
  'd1_migrations',
  'sqlite_sequence',
  'sqlite_stat1',
  'sqlite_stat4',
]);

async function getMigratedSchema(): Promise<Map<string, Set<string>>> {
  const tableRows = await db
    .prepare(
      `SELECT name FROM sqlite_master
       WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name NOT LIKE '_cf_%'
       ORDER BY name`,
    )
    .all<{ name: string }>();

  const result = new Map<string, Set<string>>();
  for (const row of tableRows.results) {
    if (SQLITE_INTERNAL_TABLES.has(row.name)) continue;
    const cols = await db.prepare(`PRAGMA table_info("${row.name}")`).all<{ name: string }>();
    result.set(row.name, new Set(cols.results.map((c) => c.name)));
  }
  return result;
}

function getDrizzleSchema(): Map<string, Set<string>> {
  const result = new Map<string, Set<string>>();
  for (const exported of Object.values(schema)) {
    if (!is(exported, SQLiteTable)) continue;
    const config = getTableConfig(exported);
    result.set(config.name, new Set(config.columns.map((c) => c.name)));
  }
  return result;
}

describe('database schema sync (migrations vs drizzle schema.ts & indexes.ts)', () => {
  it('worker/src/database/schema.ts declares the exact table and column set of migrations 0001..latest', async () => {
    const migrated = await getMigratedSchema();
    const declared = getDrizzleSchema();

    const missingTables = [...migrated.keys()].filter((t) => !declared.has(t)).sort();
    const extraTables = [...declared.keys()].filter((t) => !migrated.has(t)).sort();

    const missingColumns: string[] = [];
    const extraColumns: string[] = [];

    for (const [table, migratedCols] of migrated.entries()) {
      const declaredCols = declared.get(table);
      if (!declaredCols) continue;
      for (const col of migratedCols) {
        if (!declaredCols.has(col)) missingColumns.push(`${table}.${col}`);
      }
      for (const col of declaredCols) {
        if (!migratedCols.has(col)) extraColumns.push(`${table}.${col}`);
      }
    }

    missingColumns.sort();
    extraColumns.sort();

    expect(
      {
        missingTables,
        extraTables,
        missingColumns,
        extraColumns,
      },
      'schema.ts must match migrated SQLite schema exactly',
    ).toEqual({
      missingTables: [],
      extraTables: [],
      missingColumns: [],
      extraColumns: [],
    });
  });

  it('worker/src/database/indexes.ts statements target only existing tables and columns', async () => {
    const migrated = await getMigratedSchema();
    const errors: string[] = [];

    for (const stmt of TURSO_INDEX_STATEMENTS) {
      const match = stmt.match(
        /CREATE\s+(?:UNIQUE\s+)?INDEX\s+(?:IF\s+NOT\s+EXISTS\s+)?(\w+)\s+ON\s+(\w+)\s*\(([^)]+)\)(?:\s+WHERE\s+(.+))?/i,
      );
      if (!match) {
        errors.push(`Unparseable index statement: ${stmt}`);
        continue;
      }
      const [, indexName, tableName, colsRaw, whereClause] = match;
      const tableCols = migrated.get(tableName);
      if (!tableCols) {
        errors.push(`Index ${indexName} targets missing table: ${tableName}`);
        continue;
      }

      const colTokens = colsRaw.split(',').map((part) => {
        const cleaned = part
          .trim()
          .replace(/\s+(ASC|DESC)$/i, '')
          .replace(/\s+COLLATE\s+\w+$/i, '')
          .trim();
        return cleaned;
      });

      for (const col of colTokens) {
        if (!tableCols.has(col)) {
          errors.push(`Index ${indexName} references missing column: ${tableName}.${col}`);
        }
      }

      if (whereClause) {
        const stripped = whereClause.replace(/'[^']*'/g, '');
        const ids = stripped.match(/\b[a-z_][a-z0-9_]*\b/gi) ?? [];
        const sqlKeywords = new Set([
          'AND',
          'OR',
          'NOT',
          'IS',
          'NULL',
          'IN',
          'TRUE',
          'FALSE',
          'LIKE',
        ]);
        for (const id of ids) {
          if (sqlKeywords.has(id.toUpperCase())) continue;
          if (!tableCols.has(id)) {
            errors.push(`Index ${indexName} WHERE references missing column: ${tableName}.${id}`);
          }
        }
      }
    }

    expect(errors).toEqual([]);
  });
});
