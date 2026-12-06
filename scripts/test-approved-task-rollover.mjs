import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const migrationPath = new URL(
  '../supabase/migrations/20261207010000_roll_overdue_approved_cycle_tasks.sql',
  import.meta.url,
);
const targetFixPath = new URL(
  '../supabase/migrations/20261207020000_fix_approved_cycle_rollover_target_date.sql',
  import.meta.url,
);
const guardFixPath = new URL(
  '../supabase/migrations/20261207030000_allow_approved_cycle_rollover_due_update.sql',
  import.meta.url,
);
const sql = readFileSync(migrationPath, 'utf8').toLowerCase();
const targetFix = readFileSync(targetFixPath, 'utf8').toLowerCase();
const guardFix = readFileSync(guardFixPath, 'utf8').toLowerCase();
const functionStart = sql.indexOf('create or replace function public.issue_approved_task_cycle(');
const functionEnd = sql.indexOf('\n$$;', functionStart);
assert(functionStart >= 0 && functionEnd > functionStart, 'issue function exists');
const issueFunction = sql.slice(functionStart, functionEnd);

assert.match(sql, /unique\s*\(issued_task_id,\s*rollover_date\)/, 'one rollover per task/day');
assert.match(sql, /first_missed_due_at\s*=\s*coalesce\(first_missed_due_at,\s*due_at\)/, 'preserve original due date');
assert.match(sql, /rollover_count\s*=\s*rollover_count\s*\+\s*1/, 'increment rollover marker');
assert.match(sql, /t\.deleted_at\s+is\s+null/, 'exclude deleted/cancelled task rows');
assert.match(issueFunction, /t\.status::text\s*=\s*'completed_approved'/, 'completed task releases the cycle');
assert.match(issueFunction, /if\s+v_pending\.status::text\s*=\s*'report_submitted'\s+then\s+return\s+null/, 'pending review is not rolled');
assert.match(issueFunction, /due_at\s*=\s*v_new_due_at/, 'move due date on the same task');
assert.match(issueFunction, /return\s+v_task_id/, 'return the existing task identifier');

const pendingBranchStart = issueFunction.indexOf('if found then');
const newIssueStart = issueFunction.indexOf('select * into v_org', pendingBranchStart);
assert(pendingBranchStart >= 0 && newIssueStart > pendingBranchStart, 'rollover branch precedes new issue path');
assert.doesNotMatch(
  issueFunction.slice(pendingBranchStart, newIssueStart),
  /insert\s+into\s+public\.approved_task_cycle_issues/,
  'rollover branch does not create a new issuance row',
);
assert.doesNotMatch(
  issueFunction.slice(pendingBranchStart, newIssueStart),
  /insert\s+into\s+public\.tasks\s*\(/,
  'rollover branch does not create a new task row',
);
assert.match(issueFunction, /insert\s+into\s+public\.approved_task_cycle_rollovers/, 'write the rollover audit');
assert.match(sql, /t\.rollover_count\s*>\s*0/, 'performance SQL includes rolled tasks');
assert.match(targetFix, /timezone\(v_timezone, v_pending\.due_at\)::date\s*\+\s*1/, 'target the next day after the missed due date');
assert.match(targetFix, /pg_get_functiondef\(/, 'patch the deployed function without replacing its permissions');
assert.match(targetFix, /regexp_replace\(/, 'apply the date correction across database formatting differences');
assert.match(targetFix, /execute\s+v_definition/, 'replace the deployed function while preserving its permissions');
assert.match(guardFix, /alshaari\.approved_cycle_rollover/, 'use a dedicated internal rollover flag');
for (const column of ['due_at', 'first_missed_due_at', 'last_rollover_at', 'rollover_count']) {
  assert.match(guardFix, new RegExp(`'${column}'`), `guard allows only the required ${column} column`);
}
assert.match(guardFix, /set_config\('alshaari\.approved_cycle_rollover', 'on', true\)/, 'enable the bypass only around rollover update');
assert.match(guardFix, /set_config\('alshaari\.approved_cycle_rollover', 'off', true\)/, 'disable the bypass immediately after rollover update');

console.log('Approved task rollover SQL contract: PASS');
