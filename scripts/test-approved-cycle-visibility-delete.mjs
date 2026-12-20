import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const softDeleteMigration = readFileSync(
  new URL(
    '../supabase/migrations/20261220102008_hide_issued_approved_cycles_and_soft_delete.sql',
    import.meta.url,
  ),
  'utf8',
).toLowerCase();
const visibilityMigration = readFileSync(
  new URL(
    '../supabase/migrations/20261220104323_hide_deduplicated_cycles_for_pending_issues.sql',
    import.meta.url,
  ),
  'utf8',
).toLowerCase();
const issueNowMigration = readFileSync(
  new URL(
    '../supabase/migrations/20261220110129_issue_next_approved_cycle_date.sql',
    import.meta.url,
  ),
  'utf8',
).toLowerCase();
const screen = readFileSync(
  new URL('../apps/flutter/lib/features/tasks/tasks_screen.dart', import.meta.url),
  'utf8',
);

assert.match(softDeleteMigration, /add column if not exists deleted_at timestamptz/);
assert.match(softDeleteMigration, /create or replace function public\.delete_approved_task_cycle/);
assert.match(softDeleteMigration, /set active = false, deleted_at = now\(\), updated_at = now\(\)/);
assert.match(softDeleteMigration, /where c\.deleted_at is null/);
assert.match(softDeleteMigration, /where id = p_cycle_id and deleted_at is null/);
assert.match(softDeleteMigration, /grant execute on function public\.delete_approved_task_cycle\(uuid\) to authenticated/);
assert.doesNotMatch(
  softDeleteMigration,
  /delete\s+from\s+public\.(tasks|approved_task_cycle_issues|approved_task_cycles)/,
  'do not physically delete task, cycle, or issue history',
);
assert.match(softDeleteMigration, /begin;[\s\S]*commit;/);

assert.match(visibilityMigration, /create or replace function public\.list_approved_task_cycles/);
assert.match(visibilityMigration, /pending_cycle\.organization_id = c\.organization_id/);
assert.match(visibilityMigration, /pending_cycle\.employee_user_id = c\.employee_user_id/);
assert.match(visibilityMigration, /pending_cycle\.branch_id is not distinct from c\.branch_id/);
assert.match(visibilityMigration, /regexp_replace\(btrim\(pending_cycle\.title\)/);
assert.match(visibilityMigration, /pending_task\.status::text <> 'completed_approved'/);
assert.match(visibilityMigration, /grant execute on function public\.list_approved_task_cycles\(\) to authenticated/);
assert.match(visibilityMigration, /begin;[\s\S]*commit;/);

assert.match(issueNowMigration, /create or replace function public\.issue_approved_task_cycle_now/);
assert.match(issueNowMigration, /i\.issue_date = v_today[\s\S]*t\.status::text = 'completed_approved'/);
assert.match(issueNowMigration, /v_issue_date := greatest\([\s\S]*v_next_issue_date[\s\S]*v_today \+ 1/);
assert.match(issueNowMigration, /public\.issue_approved_task_cycle\(p_cycle_id, v_issue_date\)/);
assert.match(issueNowMigration, /grant execute on function public\.issue_approved_task_cycle_now\(uuid\) to authenticated/);
assert.match(issueNowMigration, /begin;[\s\S]*commit;/);

assert.match(screen, /'delete_approved_task_cycle'/);
assert.match(screen, /ستبقى المهام التي صدرت سابقًا وسجلها محفوظة/);
assert.match(screen, /tooltip: 'حذف المهمة المعتمدة'/);
assert.match(screen, /Icons\.delete_outline/);
assert.match(screen, /ستختفي بطاقة الدورة حتى يتم اعتمادها/);
assert.match(
  screen,
  /if \(mounted && loadCycles && view == 'approved_cycles'\) \{\s*await _loadApprovedCycles\(force: true\);/,
  'refresh cycle list when returning to the approved-cycle tab',
);
assert.doesNotMatch(screen, /_toggleApprovedCycle|إيقاف الدورة|استئناف الدورة/);

console.log('Approved cycle visibility and soft-delete contract: PASS');
