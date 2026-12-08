-- A no-report task can be approved directly. It still needs an approved
-- daily cycle so it appears in «المهام المعتمدة» and can be issued again.
create or replace function public.capture_approved_no_report_task()
returns trigger
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_timezone text;
  v_next_date date;
  v_approved_by uuid;
begin
  if new.status::text <> 'completed_approved'
     or old.status::text = 'completed_approved'
     or new.report_required = true
     or new.assigned_to is null
     or exists (select 1 from public.task_reports r where r.task_id = new.id)
     or exists (select 1 from public.approved_task_cycles c where c.source_task_id = new.id)
  then
    return new;
  end if;

  select coalesce(nullif(o.timezone, ''), 'Asia/Aden')
  into v_timezone
  from public.organizations o
  where o.id = new.organization_id;
  v_timezone := coalesce(v_timezone, 'Asia/Aden');
  v_next_date := (now() at time zone v_timezone)::date + 1;
  v_approved_by := coalesce(auth.uid(), new.created_by);

  insert into public.approved_task_cycles (
    organization_id, source_task_id, source_report_id, employee_user_id,
    branch_id, position_code, title, description, expected_result, priority,
    task_instructions, report_required, report_flow, report_schema,
    report_snapshots, approved_by, approved_at, next_issue_date
  ) values (
    new.organization_id, new.id, null, new.assigned_to,
    new.branch_id, new.position_code, new.title, new.description,
    new.expected_result, new.priority, new.task_instructions, false,
    coalesce(new.report_flow, 'legacy'), '[]'::jsonb, '[]'::jsonb,
    v_approved_by, coalesce(new.approved_at, now()), v_next_date
  );
  return new;
end;
$$;

drop trigger if exists capture_approved_no_report_task_trigger on public.tasks;
create trigger capture_approved_no_report_task_trigger
after update of status on public.tasks
for each row execute function public.capture_approved_no_report_task();

-- Backfill approved no-report tasks that were approved before this trigger.
insert into public.approved_task_cycles (
  organization_id, source_task_id, source_report_id, employee_user_id,
  branch_id, position_code, title, description, expected_result, priority,
  task_instructions, report_required, report_flow, report_schema,
  report_snapshots, approved_by, approved_at, next_issue_date
)
select
  t.organization_id, t.id, null, t.assigned_to,
  t.branch_id, t.position_code, t.title, t.description, t.expected_result,
  t.priority::public.task_priority, t.task_instructions, false, coalesce(t.report_flow, 'legacy'),
  '[]'::jsonb, '[]'::jsonb, t.created_by,
  coalesce(t.approved_at, t.updated_at, now()),
  ((now() at time zone coalesce(nullif(o.timezone, ''), 'Asia/Aden'))::date + 1)
from public.tasks t
join public.organizations o on o.id = t.organization_id
where t.status::text = 'completed_approved'
  and t.report_required = false
  and t.assigned_to is not null
  and not exists (select 1 from public.task_reports r where r.task_id = t.id)
  and not exists (select 1 from public.approved_task_cycles c where c.source_task_id = t.id);

grant execute on function public.capture_approved_no_report_task() to authenticated;
