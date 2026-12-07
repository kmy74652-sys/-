begin;

-- Reopen only existing rolled unified dispatch rows. This preserves the task ID,
-- idempotency key, rollover counter, and issue history; it creates no task or
-- approved-cycle issue row. A non-null due date is used for the authorized
-- initial bulk reissue; the daily scheduler passes NULL to keep the rolled due
-- date selected by rollover_overdue_unified_tasks().
create or replace function public.reissue_rolled_unified_tasks(
  p_due_at timestamptz default null
)
returns integer
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_task public.tasks%rowtype;
  v_next_due_at timestamptz;
  v_action text;
  v_reason text;
  v_count integer := 0;
begin
  v_action := case
    when p_due_at is null then 'unified_task_auto_reissued'
    else 'unified_task_due_moved_now'
  end;
  v_reason := case
    when p_due_at is null then 'daily_2am_auto_reissue'
    else 'authorized_all_employee_reissue'
  end;

  for v_task in
    select t.*
    from public.tasks t
    where t.deleted_at is null
      and t.idempotency_key like 'unified:%'
      and t.rollover_count > 0
      and t.status::text = 'late'
    order by t.organization_id, t.assigned_to, t.due_at, t.id
    for update of t skip locked
  loop
    v_next_due_at := coalesce(p_due_at, v_task.due_at);

    perform set_config('alshaari.approved_cycle_rollover', 'on', true);
    update public.tasks
    set due_at = v_next_due_at,
        status = 'new'::public.task_status,
        updated_at = now()
    where id = v_task.id
      and organization_id = v_task.organization_id;
    perform set_config('alshaari.approved_cycle_rollover', 'off', true);

    insert into public.task_activity_log (task_id, actor_id, action, details)
    values (
      v_task.id,
      null,
      v_action,
      jsonb_build_object(
        'previous_due_at', v_task.due_at,
        'new_due_at', v_next_due_at,
        'previous_status', v_task.status::text,
        'new_status', 'new',
        'rollover_count', v_task.rollover_count,
        'task_id_preserved', true,
        'issuance_record_created', false,
        'reason', v_reason
      )
    );

    v_count := v_count + 1;
  end loop;

  perform set_config('alshaari.approved_cycle_rollover', 'off', true);
  return v_count;
end;
$$;

revoke all on function public.reissue_rolled_unified_tasks(timestamptz)
from public, anon, authenticated;

-- Keep the existing daily cycle issuer and same-row rollover, then reissue any
-- rolled task still marked late. Paused tasks are not selected by this function.
create or replace function public.issue_daily_approved_task_cycles_with_auto_reissue()
returns integer
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_count integer;
  v_reissued_count integer;
begin
  v_count := public.issue_daily_approved_task_cycles();
  v_reissued_count := public.reissue_rolled_unified_tasks(null);
  return v_count + v_reissued_count;
end;
$$;

revoke all on function public.issue_daily_approved_task_cycles_with_auto_reissue()
from public, anon, authenticated;

-- Retain one named daily job. pg_cron is GMT here, so 23:00 UTC is 02:00
-- in Asia/Aden. The wrapper runs existing cycle issuance/rollover first, then
-- reissues eligible rolled rows without creating a copy or cycle issue row.
do $scheduler$
begin
  if to_regnamespace('cron') is not null then
    perform cron.unschedule(jobid)
    from cron.job
    where jobname = 'alshaeri-approved-task-daily-reissue';

    perform cron.schedule(
      'alshaeri-approved-task-daily-reissue',
      '0 23 * * *',
      $job$select public.issue_daily_approved_task_cycles_with_auto_reissue();$job$
    );
  end if;
end;
$scheduler$;

commit;
