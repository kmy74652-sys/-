begin;

-- Preserve cycle and issue history when a manager removes a cycle from the UI.
alter table public.approved_task_cycles
  add column if not exists deleted_at timestamptz;

create or replace function public.delete_approved_task_cycle(p_cycle_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_org uuid;
begin
  select organization_id into v_org
  from public.approved_task_cycles
  where id = p_cycle_id and deleted_at is null;

  if v_org is null
     or not public.has_org_permission(v_org, 'tasks.review', null::uuid) then
    raise exception using errcode = '42501', message = 'cycle_management_not_allowed';
  end if;

  update public.approved_task_cycles
  set active = false, deleted_at = now(), updated_at = now()
  where id = p_cycle_id and organization_id = v_org and deleted_at is null;

  return found;
end;
$$;

-- The list and visibility rule are in one RPC, so the displayed cards and
-- their count cannot disagree. A cycle returns after all issued tasks are approved.
create or replace function public.list_approved_task_cycles()
returns setof jsonb
language plpgsql
security definer
set search_path = public, auth
as $$
begin
  return query
  select jsonb_build_object(
    'id', c.id,
    'organization_id', c.organization_id,
    'source_task_id', c.source_task_id,
    'source_report_id', c.source_report_id,
    'employee_user_id', c.employee_user_id,
    'employee_name', coalesce(m.display_name, 'موظف'),
    'branch_id', c.branch_id,
    'branch_name', coalesce(b.name, 'كل الفروع'),
    'position_code', c.position_code,
    'title', c.title,
    'description', c.description,
    'expected_result', c.expected_result,
    'priority', c.priority,
    'task_instructions', c.task_instructions,
    'report_required', c.report_required,
    'report_flow', c.report_flow,
    'report_snapshots', c.report_snapshots,
    'active', c.active,
    'approved_at', c.approved_at,
    'next_issue_date', c.next_issue_date,
    'last_issued_date', c.last_issued_date,
    'issued_count', (
      select count(*)
      from public.approved_task_cycle_issues i
      where i.cycle_id = c.id
    ),
    'next_issue_overrides', c.next_issue_overrides,
    'next_issue_title', coalesce(nullif(c.next_issue_overrides->>'title', ''), c.title),
    'next_issue_description', coalesce(nullif(c.next_issue_overrides->>'description', ''), c.description),
    'next_issue_expected_result', coalesce(nullif(c.next_issue_overrides->>'expected_result', ''), c.expected_result),
    'next_issue_priority', coalesce(nullif(c.next_issue_overrides->>'priority', ''), c.priority::text),
    'next_issue_instructions', coalesce(nullif(c.next_issue_overrides->>'task_instructions', ''), c.task_instructions),
    'has_next_issue_override', c.next_issue_overrides <> '{}'::jsonb
  )
  from public.approved_task_cycles c
  left join public.organization_memberships m
    on m.organization_id = c.organization_id and m.user_id = c.employee_user_id
  left join public.branches b on b.id = c.branch_id
  where c.deleted_at is null
    and public.has_org_permission(c.organization_id, 'tasks.review', null::uuid)
    and exists (
      select 1
      from public.tasks source_task
      where source_task.id = c.source_task_id
        and source_task.deleted_at is null
    )
    and not exists (
      select 1
      from public.approved_task_cycle_issues i
      join public.tasks issued_task on issued_task.id = i.issued_task_id
      where i.cycle_id = c.id
        and issued_task.deleted_at is null
        and issued_task.status::text <> 'completed_approved'
    )
  order by c.active desc, c.next_issue_date, c.approved_at desc;
end;
$$;

-- Prevent older clients from reactivating or issuing a soft-deleted cycle.
create or replace function public.set_approved_task_cycle_active(
  p_cycle_id uuid,
  p_active boolean
)
returns boolean
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_org uuid;
begin
  select organization_id into v_org
  from public.approved_task_cycles
  where id = p_cycle_id and deleted_at is null;

  if v_org is null
     or not public.has_org_permission(v_org, 'tasks.review', null::uuid) then
    raise exception using errcode = '42501', message = 'cycle_management_not_allowed';
  end if;

  update public.approved_task_cycles
  set active = p_active, updated_at = now()
  where id = p_cycle_id and organization_id = v_org and deleted_at is null;
  return found;
end;
$$;

create or replace function public.issue_approved_task_cycle_now(p_cycle_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_org uuid;
  v_task_id uuid;
begin
  select organization_id into v_org
  from public.approved_task_cycles
  where id = p_cycle_id and active and deleted_at is null;

  if v_org is null then
    raise exception using errcode = 'P0002', message = 'cycle_not_active';
  end if;
  if not public.has_org_permission(v_org, 'tasks.review', null::uuid) then
    raise exception using errcode = '42501', message = 'cycle_management_not_allowed';
  end if;

  v_task_id := public.issue_approved_task_cycle(
    p_cycle_id,
    (now() at time zone coalesce(
      (select timezone from public.organizations where id = v_org),
      'Asia/Aden'
    ))::date
  );
  return v_task_id;
end;
$$;

revoke all on function public.delete_approved_task_cycle(uuid) from public, anon;
grant execute on function public.delete_approved_task_cycle(uuid) to authenticated;
revoke all on function public.list_approved_task_cycles() from public, anon;
grant execute on function public.list_approved_task_cycles() to authenticated;
revoke all on function public.set_approved_task_cycle_active(uuid, boolean) from public, anon;
grant execute on function public.set_approved_task_cycle_active(uuid, boolean) to authenticated;
revoke all on function public.issue_approved_task_cycle_now(uuid) from public, anon;
grant execute on function public.issue_approved_task_cycle_now(uuid) to authenticated;

commit;
