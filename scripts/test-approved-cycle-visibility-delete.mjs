import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const migration = readFileSync(
  new URL(
    '../supabase/migrations/20261220102008_hide_issued_approved_cycles_and_soft_delete.sql',
    import.meta.url,
  ),
  'utf8',
).toLowerCase();
const screen = readFileSync(
  new URL('../apps/flutter/lib/features/tasks/tasks_screen.dart', import.meta.url),
  'utf8',
);

assert.match(migration, /add column if not exists deleted_at timestamptz/);
assert.match(migration, /create or replace function public\.delete_approved_task_cycle/);
assert.match(migration, /set active = false, deleted_at = now\(\), updated_at = now\(\)/);
assert.match(migration, /where c\.deleted_at is null/);
assert.match(migration, /and not exists \([\s\S]*approved_task_cycle_issues[\s\S]*issued_task\.status::text <> 'completed_approved'/);
assert.match(migration, /where id = p_cycle_id and deleted_at is null/);
assert.match(migration, /grant execute on function public\.delete_approved_task_cycle\(uuid\) to authenticated/);
assert.doesNotMatch(
  migration,
  /delete\s+from\s+public\.(tasks|approved_task_cycle_issues|approved_task_cycles)/,
  'do not physically delete task, cycle, or issue history',
);
assert.match(migration, /begin;[\s\S]*commit;/);

assert.match(screen, /'delete_approved_task_cycle'/);
assert.match(screen, /ستبقى المهام التي صدرت سابقًا وسجلها محفوظة/);
assert.match(screen, /tooltip: 'حذف المهمة المعتمدة'/);
assert.match(screen, /Icons\.delete_outline/);
assert.match(screen, /ستختفي بطاقة الدورة حتى يتم اعتمادها/);
assert.doesNotMatch(screen, /_toggleApprovedCycle|إيقاف الدورة|استئناف الدورة/);

console.log('Approved cycle visibility and soft-delete contract: PASS');
