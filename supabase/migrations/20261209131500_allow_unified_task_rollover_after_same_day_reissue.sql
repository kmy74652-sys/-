begin;

-- A task may be moved forward more than once on a local date when it was
-- reissued at 02:00 and its execution-window deadline expires later that day.
-- Deduplicate each transition by its source deadline, not just by task/date.
alter table public.unified_task_rollovers
  drop constraint if exists unified_task_rollovers_task_id_rollover_date_key;

create unique index if not exists unified_task_rollovers_task_date_from_due_key
  on public.unified_task_rollovers (task_id, rollover_date, from_due_at);

-- Preserve the deployed function's body, grants, and ownership while changing
-- only its idempotency conflict target. This migration does not update task rows.
do $$
declare
  v_definition text;
  v_updated_definition text;
begin
  select pg_get_functiondef(
    'public.rollover_overdue_unified_tasks()'::regprocedure
  ) into v_definition;

  if position(
    'on conflict (task_id, rollover_date, from_due_at) do nothing'
    in lower(v_definition)
  ) = 0 then
    v_updated_definition := regexp_replace(
      v_definition,
      'on conflict\s*\(task_id,\s*rollover_date\)\s*do nothing',
      'ON CONFLICT (task_id, rollover_date, from_due_at) DO NOTHING',
      'i'
    );

    if v_updated_definition = v_definition then
      raise exception 'Could not locate unified task rollover idempotency clause';
    end if;

    execute v_updated_definition;
  end if;
end;
$$;

commit;
