import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const migrationPath = new URL(
  '../supabase/migrations/20261220100138_prevent_issued_approved_cycle_recursion.sql',
  import.meta.url,
);
const sql = readFileSync(migrationPath, 'utf8').toLowerCase();
const captureStart = sql.indexOf(
  'create or replace function public.capture_approved_task_cycle()',
);
const captureEnd = sql.indexOf('\n$$;', captureStart);
assert(captureStart >= 0 && captureEnd > captureStart, 'approval capture trigger exists');
const capture = sql.slice(captureStart, captureEnd);

assert.match(
  sql,
  /update public\.approved_task_cycles c\s+set active = false[\s\S]*i\.issued_task_id = c\.source_task_id[\s\S]*i\.cycle_id <> c\.id/,
  'deactivate only active child cycles sourced from an already-issued task',
);
assert.match(
  capture,
  /i\.issued_task_id = v_task\.id[\s\S]*then\s+return new/,
  'an approved daily instance cannot create a recursive cycle',
);
assert.match(capture, /on conflict \(source_report_id\) do nothing/, 'approval capture remains idempotent');
assert.doesNotMatch(sql, /delete\s+from\s+public\.(tasks|approved_task_cycle_issues)/, 'retain task and issue history');
assert.match(sql, /begin;[\s\S]*commit;/, 'migration is transactional');

console.log('Approved cycle recursion contract: PASS');
