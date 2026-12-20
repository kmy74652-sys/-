begin;

-- A task already issued by an approved cycle is an instance, not a new
-- recurring source. Deactivate historical child cycles created by the old
-- recursive approval trigger, but retain every task and issue row for audit.
update public.approved_task_cycles c
set active = false,
    updated_at = now()
where c.active
  and exists (
    select 1
    from public.approved_task_cycle_issues i
    where i.issued_task_id = c.source_task_id
      and i.cycle_id <> c.id
  );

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

  -- Daily issued instances may be approved, but must never recursively create
  -- another recurring cycle that reissues their old base title.
  if exists (
    select 1
    from public.approved_task_cycle_issues i
    where i.issued_task_id = v_task.id
  ) then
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
    v_task.report_required, v_task.report_flow, '[]'::jsonb,
    v_snapshots, v_approved_by, coalesce(new.reviewed_at, now()), v_next_date
  ) on conflict (source_report_id) do nothing;

  return new;
end;
$$;

commit;
