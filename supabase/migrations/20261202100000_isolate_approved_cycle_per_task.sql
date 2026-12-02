begin;

-- A task is the identity of an approval cycle.  The previous index used the
-- normalized title, which incorrectly merged two independent tasks that had
-- the same title for the same employee and branch.
-- Keep all historical rows, but stop only duplicate active cycles for the
-- exact same source task.
with ranked as (
  select
    c.id,
    row_number() over (
      partition by c.organization_id, c.source_task_id
      order by
        c.active desc,
        (select count(*) from public.approved_task_cycle_issues i where i.cycle_id = c.id) desc,
        c.approved_at asc,
        c.created_at asc,
        c.id asc
    ) as rn
  from public.approved_task_cycles c
  where c.source_task_id is not null
)
update public.approved_task_cycles c
set active = false,
    updated_at = now()
from ranked r
where c.id = r.id
  and r.rn > 1
  and c.active = true;

drop index if exists public.approved_task_cycles_active_identity_idx;
create unique index approved_task_cycles_active_identity_idx
  on public.approved_task_cycles (organization_id, source_task_id)
  where active and source_task_id is not null;

-- Report-backed approvals are idempotent for the exact source task.  Do not
-- reject a different task merely because its title matches an older task.
create or replace function public.capture_approved_task_cycle()
returns trigger
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_task public.tasks%rowtype;
  v_snapshots jsonb;
  v_approved_by uuid;
  v_next_date date;
begin
  if new.status <> 'approved' or old.status = 'approved' then
    return new;
  end if;

  select * into v_task
  from public.tasks
  where id = new.task_id;

  if not found or v_task.deleted_at is not null then
    return new;
  end if;

  v_approved_by := coalesce(new.reviewed_by, v_task.created_by);
  v_next_date := (
    now() at time zone coalesce(
      (select timezone from public.organizations where id = v_task.organization_id),
      'Asia/Aden'
    )
  )::date + 1;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'source_order', row_number,
        'template_id', s.template_id,
        'version_id', s.version_id,
        'report_required', s.report_required,
        'schema', s.schema,
        'title', s.title,
        'sort_order', s.sort_order,
        'is_required', s.is_required
      ) order by s.sort_order, s.id
    ),
    '[]'::jsonb
  )
  into v_snapshots
  from (
    select s.*, row_number() over (order by s.sort_order, s.id) - 1 as row_number
    from public.task_report_form_snapshots s
    where s.task_id = v_task.id
  ) s;

  insert into public.approved_task_cycles (
    organization_id, source_task_id, source_report_id, employee_user_id,
    branch_id, position_code, title, description, expected_result, priority,
    task_instructions, report_required, report_flow, report_schema,
    report_snapshots, approved_by, approved_at, next_issue_date
  ) values (
    v_task.organization_id, v_task.id, new.id, v_task.assigned_to,
    v_task.branch_id, v_task.position_code, v_task.title, v_task.description,
    v_task.expected_result, v_task.priority, v_task.task_instructions,
    v_task.report_required, v_task.report_flow, '[]'::jsonb, v_snapshots,
    v_approved_by, coalesce(new.reviewed_at, now()), v_next_date
  )
  on conflict do nothing;

  return new;
end;
$$;

-- No-report approvals use the same task identity and must also be safe when
-- two approval requests arrive at nearly the same time.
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
    new.organization_id, new.id, null, new.assigned_to, new.branch_id,
    new.position_code, new.title, new.description, new.expected_result,
    new.priority, new.task_instructions, false,
    coalesce(new.report_flow, 'legacy'), '[]'::jsonb, '[]'::jsonb,
    v_approved_by, coalesce(new.approved_at, now()), v_next_date
  )
  on conflict do nothing;

  return new;
end;
$$;

commit;
