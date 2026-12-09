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
const unifiedFixPath = new URL(
  '../supabase/migrations/20261207040000_rollover_unified_tasks_and_due_labels.sql',
  import.meta.url,
);
const scopeFixPath = new URL(
  '../supabase/migrations/20261207050000_keep_unrolled_late_labels_in_ledger.sql',
  import.meta.url,
);
const taskActionsPath = new URL(
  '../supabase/migrations/20261207060000_manage_rolled_unified_task_actions.sql',
  import.meta.url,
);
const lockFixPath = new URL(
  '../supabase/migrations/20261207070000_lock_rolled_unified_tasks_until_reissued.sql',
  import.meta.url,
);
const dailyIssueFixPath = new URL(
  '../supabase/migrations/20261207080000_fix_approved_cycle_issue_snapshot_guard.sql',
  import.meta.url,
);
const autoReissuePath = new URL(
  '../supabase/migrations/20261207090000_auto_reissue_rolled_unified_tasks.sql',
  import.meta.url,
);
const executionRolloverSchedulePath = new URL(
  '../supabase/migrations/20261209125000_schedule_unified_rollovers_by_execution_time.sql',
  import.meta.url,
);
const sameDayRolloverFixPath = new URL(
  '../supabase/migrations/20261209131500_allow_unified_task_rollover_after_same_day_reissue.sql',
  import.meta.url,
);
const sql = readFileSync(migrationPath, 'utf8').toLowerCase();
const targetFix = readFileSync(targetFixPath, 'utf8').toLowerCase();
const guardFix = readFileSync(guardFixPath, 'utf8').toLowerCase();
const unifiedFix = readFileSync(unifiedFixPath, 'utf8').toLowerCase();
const scopeFix = readFileSync(scopeFixPath, 'utf8').toLowerCase();
const taskActions = readFileSync(taskActionsPath, 'utf8').toLowerCase();
const lockFix = readFileSync(lockFixPath, 'utf8').toLowerCase();
const dailyIssueFix = readFileSync(dailyIssueFixPath, 'utf8').toLowerCase();
const autoReissue = readFileSync(autoReissuePath, 'utf8').toLowerCase();
const executionRolloverSchedule = readFileSync(executionRolloverSchedulePath, 'utf8').toLowerCase();
const sameDayRolloverFix = readFileSync(sameDayRolloverFixPath, 'utf8').toLowerCase();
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

const unifiedStart = unifiedFix.indexOf('create or replace function public.rollover_overdue_unified_tasks()');
const unifiedEnd = unifiedFix.indexOf('\n$$;', unifiedStart);
assert(unifiedStart >= 0 && unifiedEnd > unifiedStart, 'unified rollover function exists');
const unifiedFunction = unifiedFix.slice(unifiedStart, unifiedEnd);
assert.match(unifiedFunction, /t\.idempotency_key like 'unified:%'/, 'only existing unified-table dispatches are selected');
assert.match(unifiedFunction, /t\.due_at <= now\(\)/, 'only overdue unified tasks are rolled');
assert.match(unifiedFunction, /t\.status::text not in \([\s\S]*'completed_approved',[\s\S]*'report_submitted'/, 'completed and submitted tasks are not rolled');
assert.match(unifiedFix, /unique \(task_id, rollover_date\)/, 'a task rolls at most once per local date');
assert.match(unifiedFunction, /source_idempotency_key/, 'the original unified issue key is retained in the audit');
assert.match(unifiedFunction, /due_at = v_new_due_at/, 'move the existing task deadline');
assert.doesNotMatch(unifiedFunction, /insert\s+into\s+public\.tasks\s*\(/, 'unified rollover does not create a task copy');
assert.doesNotMatch(unifiedFunction, /insert\s+into\s+public\.approved_task_cycle_issues/, 'unified rollover does not create an issuance row');
assert.doesNotMatch(unifiedFunction, /idempotency_key\s*=/, 'unified rollover does not replace the original issue key');
assert.match(unifiedFunction, /set_config\('alshaari\.approved_cycle_rollover', 'on', true\)/, 'unified rollover uses the guarded internal update');
assert.match(unifiedFunction, /set_config\('alshaari\.approved_cycle_rollover', 'off', true\)/, 'unified update disables the guard exception immediately');
assert.match(unifiedFix, /v_count := v_count \+ public\.rollover_overdue_unified_tasks\(\)/, 'the daily scheduler invokes unified rollover');
assert.match(scopeFix, /p_status = ''late'' and t\.rollover_count > 0/, 'the generic RPC keeps its prior late filter');
assert.match(scopeFix, /ledger-specific due-date labeling is handled in flutter/, 'due-date labels are scoped to the ledger UI');

const actionsStart = taskActions.indexOf(
  'create or replace function public.admin_manage_rolled_unified_task(',
);
const actionsEnd = taskActions.indexOf('\n$$;', actionsStart);
assert(actionsStart >= 0 && actionsEnd > actionsStart, 'rolled unified task action RPC exists');
const actionsFunction = taskActions.slice(actionsStart, actionsEnd);
assert.match(actionsFunction, /t\.idempotency_key like 'unified:%'/, 'actions are restricted to unified-table tasks');
assert.match(actionsFunction, /t\.rollover_count > 0/, 'actions are restricted to tasks already rolled over');
assert.match(actionsFunction, /update public\.tasks/, 'actions update the existing task row');
assert.doesNotMatch(actionsFunction, /insert\s+into\s+public\.tasks\s*\(/, 'actions never create a task copy');
assert.doesNotMatch(actionsFunction, /insert\s+into\s+public\.approved_task_cycle_issues/, 'actions never create a cycle issuance row');
for (const action of ['issue_now', 'customize', 'pause', 'resume']) {
  assert.match(actionsFunction, new RegExp(`p_action = '${action}'`), `RPC supports ${action}`);
}
assert.match(actionsFunction, /task_id_preserved', true/, 'action audit records preserved task identity');
assert.match(actionsFunction, /issuance_record_created', false/, 'action audit records no issuance creation');

const lockedRolloverStart = lockFix.indexOf(
  'create or replace function public.rollover_overdue_unified_tasks()',
);
const lockedRolloverEnd = lockFix.indexOf('\n$$;', lockedRolloverStart);
assert(lockedRolloverStart >= 0 && lockedRolloverEnd > lockedRolloverStart, 'locked unified rollover function exists');
const lockedRollover = lockFix.slice(lockedRolloverStart, lockedRolloverEnd);
assert.match(lockedRollover, /status = case[\s\S]*then 'late'::public\.task_status/, 'rollover locks the existing task as late');
assert.match(lockFix, /task_waiting_for_admin_reissue/, 'employee RPCs reject rolled tasks until admin reissue');
assert.match(lockFix, /when v_task\.status::text = 'late' then 'new'/, 'issue-now reopens the same task for execution');
assert.match(lockFix, /status = v_next_status::public\.task_status/, 'reissue writes status on the same task row');
assert.match(lockFix, /rollover_count > 0[\s\S]*status::text in \('new', 'received', 'in_progress', 'needs_revision'\)/, 'backfill targets rolled open tasks only');
assert.match(lockFix, /task_id_preserved', true/, 'lock and reissue audits retain task identity');
assert.match(lockFix, /issuance_record_created', false/, 'lock and reissue create no issuance record');
assert.doesNotMatch(lockFix, /insert\s+into\s+public\.tasks\s*\(/, 'lock workflow never creates a task row');
assert.doesNotMatch(lockFix, /insert\s+into\s+public\.approved_task_cycle_issues/, 'lock workflow never creates an issuance row');

assert.match(dailyIssueFix, /set_config\('alshaari\.approved_cycle_issue', 'on', true\)/, 'daily issue enables the existing narrow snapshot-link guard');
assert.match(dailyIssueFix, /update public\.tasks set report_form_snapshot_id = v_snapshot_id[\s\S]*set_config\('alshaari\.approved_cycle_issue', 'off', true\)/, 'snapshot guard is disabled immediately after its single-column update');
assert.match(dailyIssueFix, /cron\.schedule\([\s\S]*'0 23 \* \* \*'/, 'daily issue is scheduled at 02:00 Asia/Aden while cron uses GMT');
assert.match(dailyIssueFix, /issue_daily_approved_task_cycles\(\)/, 'the scheduled job calls the daily dispatcher');

const autoReissueStart = autoReissue.indexOf(
  'create or replace function public.reissue_rolled_unified_tasks(',
);
const autoReissueEnd = autoReissue.indexOf('\n$$;', autoReissueStart);
assert(autoReissueStart >= 0 && autoReissueEnd > autoReissueStart, 'same-row auto-reissue function exists');
const autoReissueFunction = autoReissue.slice(autoReissueStart, autoReissueEnd);
assert.match(autoReissueFunction, /t\.idempotency_key like 'unified:%'/, 'auto-reissue is limited to unified dispatches');
assert.match(autoReissueFunction, /t\.rollover_count > 0/, 'only already rolled tasks are reissued');
assert.match(autoReissueFunction, /t\.status::text = 'late'/, 'only late tasks are reissued; paused tasks remain paused');
assert.match(autoReissueFunction, /due_at = v_next_due_at/, 'manual bulk reissue sets the requested due date');
assert.match(autoReissueFunction, /status = 'new'::public\.task_status/, 'reissue restores the executable new status');
assert.match(autoReissueFunction, /rollover_count', v_task\.rollover_count/, 'reissue preserves the rollover counter');
assert.match(autoReissueFunction, /task_id_preserved', true/, 'reissue audit preserves the task identity');
assert.match(autoReissueFunction, /issuance_record_created', false/, 'reissue creates no issuance record');
assert.doesNotMatch(autoReissueFunction, /insert\s+into\s+public\.tasks\s*\(/, 'reissue creates no task copy');
assert.doesNotMatch(autoReissueFunction, /insert\s+into\s+public\.approved_task_cycle_issues/, 'reissue creates no cycle issue row');
assert.match(autoReissueFunction, /set_config\('alshaari\.approved_cycle_rollover', 'on', true\)/, 'auto-reissue uses the guarded internal update');
assert.match(autoReissueFunction, /set_config\('alshaari\.approved_cycle_rollover', 'off', true\)/, 'auto-reissue disables the guard exception');

const dailyAutoStart = autoReissue.indexOf(
  'create or replace function public.issue_daily_approved_task_cycles_with_auto_reissue()',
);
const dailyAutoEnd = autoReissue.indexOf('\n$$;', dailyAutoStart);
assert(dailyAutoStart >= 0 && dailyAutoEnd > dailyAutoStart, 'daily auto-reissue wrapper exists');
const dailyAutoFunction = autoReissue.slice(dailyAutoStart, dailyAutoEnd);
assert.match(dailyAutoFunction, /issue_daily_approved_task_cycles\(\)/, 'daily cycles run before auto-reissue');
assert.match(dailyAutoFunction, /reissue_rolled_unified_tasks\(null\)/, 'daily auto-reissue preserves the rolled due date');
assert.match(autoReissue, /cron\.schedule\([\s\S]*'0 23 \* \* \*'[\s\S]*issue_daily_approved_task_cycles_with_auto_reissue/, 'daily auto-reissue remains scheduled at 02:00 Asia/Aden');
assert.match(executionRolloverSchedule, /cron\.schedule\([\s\S]*'\* \* \* \* \*'[\s\S]*public\.rollover_overdue_unified_tasks\(\)/, 'unified tasks are rolled on a separate per-minute execution-time schedule');
assert.match(executionRolloverSchedule, /alshaari-unified-task-execution-rollover/, 'execution-time rollover uses a stable named cron job');
assert.doesNotMatch(executionRolloverSchedule, /reissue_rolled_unified_tasks/, 'execution-time rollover does not auto-reissue tasks');
assert.match(sameDayRolloverFix, /drop constraint if exists unified_task_rollovers_task_id_rollover_date_key/, 'remove the once-per-task/day blocker without deleting audit rows');
assert.match(sameDayRolloverFix, /unique index if not exists unified_task_rollovers_task_date_from_due_key[\s\S]*\(task_id, rollover_date, from_due_at\)/, 'deduplicate by the specific due time transition');
assert.match(sameDayRolloverFix, /pg_get_functiondef\(/, 'preserve the deployed function body and privileges while patching its conflict target');
assert.match(sameDayRolloverFix, /on conflict \(task_id, rollover_date, from_due_at\) do nothing/, 'allow a second deadline transition on the same local date');
assert.match(sameDayRolloverFix, /this migration does not update task rows/, 'schema repair does not change existing production task data');

console.log('Approved and unified task rollover SQL contract: PASS');
