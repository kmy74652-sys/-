begin;

-- Keep one canonical cycle for the same organization, employee, branch and
-- normalized task title. Prefer an active cycle, then the cycle that already
-- has issued tasks, then the oldest approval (historical data is preserved;
-- duplicate cycles are only stopped).
with ranked as (
  select
    c.id,
    row_number() over (
      partition by
        c.organization_id,
        c.employee_user_id,
        coalesce(c.branch_id, '00000000-0000-0000-0000-000000000000'::uuid),
        lower(regexp_replace(trim(coalesce(c.title, '')), '\s+', ' ', 'g'))
      order by
        c.active desc,
        (select count(*) from public.approved_task_cycle_issues i where i.cycle_id = c.id) desc,
        c.approved_at asc,
        c.created_at asc,
        c.id asc
    ) as rn
  from public.approved_task_cycles c
)
update public.approved_task_cycles c
set active = false,
    updated_at = now()
from ranked r
where c.id = r.id
  and r.rn > 1
  and c.active = true;

-- Database-level protection for future duplicate active cycles.
drop index if exists approved_task_cycles_active_identity_idx;
create unique index approved_task_cycles_active_identity_idx
  on public.approved_task_cycles (
    organization_id,
    employee_user_id,
    coalesce(branch_id, '00000000-0000-0000-0000-000000000000'::uuid),
    lower(regexp_replace(trim(coalesce(title, '')), '\s+', ' ', 'g'))
  )
  where active;

-- Defense in depth for concurrent/manual issue requests.
create unique index if not exists approved_task_cycle_issues_cycle_date_unique_idx
  on public.approved_task_cycle_issues (cycle_id, issue_date);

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
  if new.status <> 'approved' or old.status = 'approved' then return new; end if;

  select * into v_task from public.tasks where id = new.task_id;
  if not found or v_task.deleted_at is not null then return new; end if;

  -- The report itself remains historical, but an already active cycle is the
  -- canonical recurring cycle for this employee/branch/task identity.
  if exists (
    select 1
    from public.approved_task_cycles c
    where c.active
      and c.organization_id = v_task.organization_id
      and c.employee_user_id = v_task.assigned_to
      and coalesce(c.branch_id, '00000000-0000-0000-0000-000000000000'::uuid) =
          coalesce(v_task.branch_id, '00000000-0000-0000-0000-000000000000'::uuid)
      and lower(regexp_replace(trim(coalesce(c.title, '')), '\s+', ' ', 'g')) =
          lower(regexp_replace(trim(coalesce(v_task.title, '')), '\s+', ' ', 'g'))
  ) then
    return new;
  end if;

  v_approved_by := coalesce(new.reviewed_by, v_task.created_by);
  v_next_date := (now() at time zone coalesce((select timezone from public.organizations where id = v_task.organization_id), 'Asia/Aden'))::date + 1;

  select coalesce(jsonb_agg(jsonb_build_object(
    'source_order', row_number,
    'template_id', s.template_id,
    'version_id', s.version_id,
    'report_required', s.report_required,
    'schema', s.schema,
    'title', s.title,
    'sort_order', s.sort_order,
    'is_required', s.is_required
  ) order by s.sort_order, s.id), '[]'::jsonb)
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
  )
  on conflict (source_report_id) do nothing;

  return new;
end;
$$;

create or replace function public.list_approved_task_cycles()
returns setof jsonb
language plpgsql
security definer
set search_path = public, auth
as $$
begin
  return query
  with cycle_rows as (
    select
      c.*,
      (select count(*) from public.approved_task_cycle_issues i where i.cycle_id = c.id) as issue_count,
      row_number() over (
        partition by
          c.organization_id,
          c.employee_user_id,
          coalesce(c.branch_id, '00000000-0000-0000-0000-000000000000'::uuid),
          lower(regexp_replace(trim(coalesce(c.title, '')), '\s+', ' ', 'g'))
        order by
          c.active desc,
          (select count(*) from public.approved_task_cycle_issues i2 where i2.cycle_id = c.id) desc,
          c.approved_at asc,
          c.created_at asc,
          c.id asc
      ) as identity_rank
    from public.approved_task_cycles c
  )
  select jsonb_build_object(
    'id', c.id,
    'organization_id', c.organization_id,
    'source_task_id', c.source_task_id,
    'source_report_id', c.source_report_id,
    'employee_user_id', c.employee_user_id,
    'employee_name', coalesce(m.display_name, 'موظف'),
    'branch_id', c.branch_id,
    'branch_name', coalesce(b.name, 'كل الفروع'),
    'title', c.title,
    'description', c.description,
    'expected_result', c.expected_result,
    'priority', c.priority,
    'task_instructions', c.task_instructions,
    'report_required', c.report_required,
    'report_snapshots', c.report_snapshots,
    'active', c.active,
    'approved_at', c.approved_at,
    'next_issue_date', c.next_issue_date,
    'last_issued_date', c.last_issued_date,
    'issued_count', c.issue_count,
    'next_issue_overrides', c.next_issue_overrides,
    'next_issue_title', coalesce(nullif(c.next_issue_overrides->>'title', ''), c.title),
    'next_issue_description', coalesce(nullif(c.next_issue_overrides->>'description', ''), c.description),
    'next_issue_expected_result', coalesce(nullif(c.next_issue_overrides->>'expected_result', ''), c.expected_result),
    'next_issue_priority', coalesce(nullif(c.next_issue_overrides->>'priority', ''), c.priority::text),
    'next_issue_instructions', coalesce(nullif(c.next_issue_overrides->>'task_instructions', ''), c.task_instructions),
    'has_next_issue_override', c.next_issue_overrides <> '{}'::jsonb
  )
  from cycle_rows c
  left join lateral (
    select om.display_name
    from public.organization_memberships om
    where om.organization_id = c.organization_id
      and om.user_id = c.employee_user_id
    order by om.is_active desc, om.created_at desc, om.id desc
    limit 1
  ) m on true
  left join public.branches b on b.id = c.branch_id
  where c.identity_rank = 1
    and (
      public.has_org_permission(c.organization_id, 'tasks.review', null::uuid)
      or public.has_org_permission(c.organization_id, 'tasks.manage', null::uuid)
      or public.has_org_permission(c.organization_id, 'reports.read_all', null::uuid)
    )
  order by c.active desc, c.next_issue_date, c.approved_at desc;
end;
$$;

grant execute on function public.list_approved_task_cycles() to authenticated;

grant execute on function public.capture_approved_task_cycle() to authenticated;

commit;
