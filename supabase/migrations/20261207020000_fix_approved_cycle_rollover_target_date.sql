begin;

do $$
declare
  v_definition text;
begin
  v_definition := pg_get_functiondef(
    'public.issue_approved_task_cycle(uuid,date)'::regprocedure
  );
  v_definition := regexp_replace(
    v_definition,
    $pattern$v_rollover_date := greatest\([[:space:]]*p_issue_date,[[:space:]]*\(now\(\) at time zone v_timezone\)::date[[:space:]]*\);$pattern$,
    $replacement$v_rollover_date := greatest(p_issue_date, (now() at time zone v_timezone)::date, timezone(v_timezone, v_pending.due_at)::date + 1) - 1;$replacement$
  );
  if position(
    'timezone(v_timezone, v_pending.due_at)::date + 1'
    in v_definition
  ) = 0 then
    raise exception 'Expected corrected rollover date expression was not produced';
  end if;
  execute v_definition;
end;
$$;

commit;
