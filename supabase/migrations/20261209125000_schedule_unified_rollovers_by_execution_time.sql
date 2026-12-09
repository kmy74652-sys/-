begin;

-- Run the existing same-row unified-task rollover as deadlines are missed,
-- rather than leaving overdue tasks on their old due time until the next 02:00
-- daily cycle. The daily issuance/reissue schedule remains unchanged.
do $scheduler$
begin
  if to_regnamespace('cron') is not null then
    perform cron.unschedule(jobid)
    from cron.job
    where jobname = 'alshaari-unified-task-execution-rollover';

    perform cron.schedule(
      'alshaari-unified-task-execution-rollover',
      '* * * * *',
      $job$select public.rollover_overdue_unified_tasks();$job$
    );
  end if;
end;
$scheduler$;

commit;
