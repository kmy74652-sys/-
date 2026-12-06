begin;

-- The executor guard already permits this one column only while the trusted
-- approved-cycle issuer enables its transaction-local issue flag. A later
-- rollover migration replaced the issuer body and dropped that flag.
do $migration$
declare
  v_definition text;
  v_old text := $old$
    if v_snapshot_id is not null and v_snapshot->>'source_order' = '0' then
      update public.tasks set report_form_snapshot_id = v_snapshot_id where id = v_task_id;
    end if;$old$;
  v_new text := $new$
    if v_snapshot_id is not null and v_snapshot->>'source_order' = '0' then
      perform set_config('alshaari.approved_cycle_issue', 'on', true);
      update public.tasks set report_form_snapshot_id = v_snapshot_id where id = v_task_id;
      perform set_config('alshaari.approved_cycle_issue', 'off', true);
    end if;$new$;
begin
  v_definition := pg_get_functiondef(
    'public.issue_approved_task_cycle(uuid,date)'::regprocedure
  );
  if position(v_new in v_definition) > 0 then
    null;
  elsif position(v_old in v_definition) = 0 then
    raise exception 'Approved-cycle snapshot assignment block was not found';
  else
    execute replace(v_definition, v_old, v_new);
  end if;
end;
$migration$;

-- pg_cron uses GMT in this project. 23:00 UTC is 02:00 the next day in
-- Asia/Aden (UTC+03:00); retain the existing daily job name and command.
do $scheduler$
begin
  if to_regnamespace('cron') is not null then
    perform cron.unschedule(jobid)
    from cron.job
    where jobname = 'alshaeri-approved-task-daily-reissue';

    perform cron.schedule(
      'alshaeri-approved-task-daily-reissue',
      '0 23 * * *',
      $job$select public.issue_daily_approved_task_cycles();$job$
    );
  end if;
end;
$scheduler$;

commit;
