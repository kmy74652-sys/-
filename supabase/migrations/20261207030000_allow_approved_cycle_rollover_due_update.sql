begin;

do $$
declare
  v_guard_definition text;
  v_issue_definition text;
begin
  select pg_get_functiondef(p.oid)
  into v_guard_definition
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'alshaari_private'
    and p.proname = 'guard_task_executor_update'
  limit 1;

  if v_guard_definition is null then
    raise exception 'Task executor update guard was not found';
  end if;

  v_guard_definition := regexp_replace(
    v_guard_definition,
    $pattern$AND NOT \([[:space:]]*COALESCE\(current_setting\('alshaari\.approved_cycle_issue',[[:space:]]*true\),[[:space:]]*'off'\)[[:space:]]*=[[:space:]]*'on'[[:space:]]*AND[[:space:]]*COALESCE\(n\.key,[[:space:]]*o\.key\)[[:space:]]*=[[:space:]]*'report_form_snapshot_id'[[:space:]]*\)$pattern$,
    $replacement$AND NOT ((COALESCE(current_setting('alshaari.approved_cycle_issue', true), 'off') = 'on' AND COALESCE(n.key, o.key) = 'report_form_snapshot_id') OR (COALESCE(current_setting('alshaari.approved_cycle_rollover', true), 'off') = 'on' AND COALESCE(n.key, o.key) = ANY (ARRAY['due_at', 'first_missed_due_at', 'last_rollover_at', 'rollover_count'])) )$replacement$
  );
  if position('alshaari.approved_cycle_rollover' in v_guard_definition) = 0 then
    raise exception 'Task update guard rollover exception was not produced';
  end if;
  execute v_guard_definition;

  v_issue_definition := pg_get_functiondef(
    'public.issue_approved_task_cycle(uuid,date)'::regprocedure
  );
  v_issue_definition := regexp_replace(
    v_issue_definition,
    $pattern$update public\.tasks[[:space:]]+set first_missed_due_at = coalesce\(first_missed_due_at, due_at\),[[:space:]]*last_rollover_at = now\(\),[[:space:]]*rollover_count = rollover_count[[:space:]]*[+][[:space:]]*1,[[:space:]]*due_at = v_new_due_at,[[:space:]]*updated_at = now\(\)[[:space:]]*where id = v_task_id;$pattern$,
    $replacement$perform set_config('alshaari.approved_cycle_rollover', 'on', true);
    update public.tasks
    set first_missed_due_at = coalesce(first_missed_due_at, due_at),
        last_rollover_at = now(),
        rollover_count = rollover_count + 1,
        due_at = v_new_due_at,
        updated_at = now()
    where id = v_task_id;
    perform set_config('alshaari.approved_cycle_rollover', 'off', true);$replacement$
  );
  if position(
    'perform set_config(''alshaari.approved_cycle_rollover'', ''on'', true);'
    in v_issue_definition
  ) = 0 or position(
    'perform set_config(''alshaari.approved_cycle_rollover'', ''off'', true);'
    in v_issue_definition
  ) = 0 then
    raise exception 'Approved cycle rollover issuer exception was not produced';
  end if;
  execute v_issue_definition;
end;
$$;

commit;
