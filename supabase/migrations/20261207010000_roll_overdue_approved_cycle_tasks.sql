begin;

alter table public.tasks
  add column if not exists first_missed_due_at timestamptz,
  add column if not exists last_rollover_at timestamptz,
  add column if not exists rollover_count integer not null default 0,
  add column if not exists delay_reason text,
  add column if not exists result_flag text;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'tasks_rollover_count_nonnegative'
      and conrelid = 'public.tasks'::regclass
  ) then
    alter table public.tasks
      add constraint tasks_rollover_count_nonnegative check (rollover_count >= 0);
  end if;
end;
$$;

create index if not exists tasks_rollover_performance_idx
  on public.tasks (organization_id, assigned_to, rollover_count)
  where deleted_at is null and rollover_count > 0;

-- One audit row per moved task and local calendar day. The issue row itself is
-- deliberately not copied or rewritten: the task UUID and issuance count stay stable.
create table if not exists public.approved_task_cycle_rollovers (
  id uuid primary key default gen_random_uuid(),
  cycle_id uuid not null references public.approved_task_cycles(id) on delete cascade,
  issued_task_id uuid not null references public.tasks(id) on delete cascade,
  rollover_date date not null,
  from_due_at timestamptz not null,
  to_due_at timestamptz not null,
  created_at timestamptz not null default now(),
  unique (issued_task_id, rollover_date),
  check (to_due_at > from_due_at)
);

create index if not exists approved_task_cycle_rollovers_cycle_date_idx
  on public.approved_task_cycle_rollovers (cycle_id, rollover_date desc);

alter table public.approved_task_cycle_rollovers enable row level security;
revoke all on public.approved_task_cycle_rollovers from anon;
revoke all on public.approved_task_cycle_rollovers from authenticated;
grant select on public.approved_task_cycle_rollovers to authenticated;
drop policy if exists approved_task_cycle_rollovers_management_read
  on public.approved_task_cycle_rollovers;
create policy approved_task_cycle_rollovers_management_read
  on public.approved_task_cycle_rollovers for select to authenticated
  using (
    exists (
      select 1
      from public.approved_task_cycles c
      where c.id = cycle_id
        and public.has_org_permission(c.organization_id, 'tasks.review', null::uuid)
    )
  );

comment on column public.tasks.first_missed_due_at is
  'Original due timestamp captured the first time an approved recurring task is rolled over.';
comment on column public.tasks.rollover_count is
  'Number of automatic daily rollovers for an approved recurring task; retained after completion for performance analytics.';

create or replace function public.issue_approved_task_cycle(
  p_cycle_id uuid,
  p_issue_date date
) returns uuid
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_cycle public.approved_task_cycles%rowtype;
  v_org public.organizations%rowtype;
  v_source public.tasks%rowtype;
  v_pending public.tasks%rowtype;
  v_task_id uuid;
  v_snapshot_id uuid;
  v_snapshot jsonb;
  v_local_due timestamp;
  v_due_at timestamptz;
  v_new_due_at timestamptz;
  v_rollover_date date;
  v_timezone text;
  v_creator uuid;
  v_idempotency text;
  v_rollover_id uuid;
begin
  select * into v_cycle
  from public.approved_task_cycles
  where id = p_cycle_id
  for update;
  if not found then return null; end if;

  -- Repeated calls for today's existing issue remain idempotent, but still
  -- allow that exact task to roll forward if its due time has now passed.
  select issued_task_id into v_task_id
  from public.approved_task_cycle_issues
  where cycle_id = p_cycle_id and issue_date = p_issue_date;
  if found then
    select * into v_pending
    from public.tasks
    where id = v_task_id
    for update;
    if not found
       or v_pending.deleted_at is not null
       or v_pending.status::text in ('completed_approved', 'report_submitted')
       or v_pending.due_at is null
       or v_pending.due_at > now() then
      return v_task_id;
    end if;
  else
    -- Completed tasks and tasks whose submitted report is already approved
    -- no longer block the next daily issue.
    select t.* into v_pending
    from public.approved_task_cycle_issues i
    join public.tasks t on t.id = i.issued_task_id
    where i.cycle_id = p_cycle_id
      and i.issue_date < p_issue_date
      and t.deleted_at is null
      and not (
        t.status::text = 'completed_approved'
        or (
          t.status::text = 'report_submitted'
          and exists (
            select 1 from public.task_reports r
            where r.task_id = t.id and r.status = 'approved'
          )
        )
      )
    order by i.issue_date desc, i.created_at desc
    limit 1
    for update of t;

    if found then
      v_task_id := v_pending.id;

    -- Keep a report awaiting review in its current workflow state; never roll
    -- it forward before management approves or returns it.
      if v_pending.status::text = 'report_submitted' then
        return null;
      end if;

      -- An unfinished task is rolled only after its current deadline has passed.
      if v_pending.due_at is null or v_pending.due_at > now() then
        return null;
      end if;
    end if;
  end if;

  if v_task_id is not null then
    v_timezone := coalesce(
      nullif((select o.timezone from public.organizations o where o.id = v_cycle.organization_id), ''),
      'Asia/Aden'
    );
    v_rollover_date := greatest(
      p_issue_date,
      (now() at time zone v_timezone)::date
    );
    v_local_due := timezone(v_timezone, v_pending.due_at);
    v_new_due_at := make_timestamptz(
      extract(year from (v_rollover_date + 1))::integer,
      extract(month from (v_rollover_date + 1))::integer,
      extract(day from (v_rollover_date + 1))::integer,
      extract(hour from v_local_due)::integer,
      extract(minute from v_local_due)::integer,
      extract(second from v_local_due)::double precision,
      v_timezone
    );

    -- The unique date key protects against duplicate cron invocations. No task
    -- issue row is inserted; only this task's due_at moves forward.
    insert into public.approved_task_cycle_rollovers (
      cycle_id, issued_task_id, rollover_date, from_due_at, to_due_at
    ) values (
      p_cycle_id, v_task_id, v_rollover_date, v_pending.due_at, v_new_due_at
    ) on conflict (issued_task_id, rollover_date) do nothing
    returning id into v_rollover_id;

    if v_rollover_id is null then
      return v_task_id;
    end if;

    update public.tasks
    set first_missed_due_at = coalesce(first_missed_due_at, due_at),
        last_rollover_at = now(),
        rollover_count = rollover_count + 1,
        due_at = v_new_due_at,
        updated_at = now()
    where id = v_task_id;

    insert into public.task_activity_log (task_id, actor_id, action, details)
    values (
      v_task_id,
      v_cycle.approved_by,
      'approved_cycle_task_rolled_over',
      jsonb_build_object(
        'cycle_id', p_cycle_id,
        'rollover_date', v_rollover_date,
        'from_due_at', v_pending.due_at,
        'to_due_at', v_new_due_at,
        'rollover_count', v_pending.rollover_count + 1
      )
    );

    insert into public.notifications (
      organization_id, recipient_user_id, task_id, title, body, severity
    ) values (
      v_cycle.organization_id,
      v_cycle.employee_user_id,
      v_task_id,
      'تم ترحيل المهمة المتأخرة',
      'لم تُنجز المهمة في موعدها؛ تم تمديد استحقاق المهمة نفسها إلى ' ||
        to_char(v_rollover_date + 1, 'DD/MM/YYYY') || ' دون إنشاء نسخة جديدة.',
      'warning'
    );

    update public.approved_task_cycles
    set next_issue_date = v_rollover_date + 1,
        updated_at = now()
    where id = p_cycle_id;

    return v_task_id;
  end if;

  -- A deactivated cycle may finish rolling its already-issued task, but must
  -- never create another daily task.
  if not v_cycle.active then
    return null;
  end if;

  select * into v_org from public.organizations where id = v_cycle.organization_id;
  select * into v_source from public.tasks where id = v_cycle.source_task_id;
  v_creator := coalesce(v_cycle.approved_by, v_source.created_by);
  v_local_due := timezone(
    coalesce(nullif(v_org.timezone, ''), 'Asia/Aden'),
    coalesce(v_source.due_at, now())
  );
  v_due_at := make_timestamptz(
    extract(year from p_issue_date)::integer,
    extract(month from p_issue_date)::integer,
    extract(day from p_issue_date)::integer,
    extract(hour from v_local_due)::integer,
    extract(minute from v_local_due)::integer,
    extract(second from v_local_due)::double precision,
    coalesce(nullif(v_org.timezone, ''), 'Asia/Aden')
  );
  v_idempotency := 'approved-cycle:' || p_cycle_id::text || ':' || p_issue_date::text;

  insert into public.tasks (
    organization_id, branch_id, title, description, expected_result,
    priority, status, assigned_to, created_by, assigned_at, due_at,
    starts_at, task_instructions, report_required, position_code,
    report_flow, idempotency_key
  ) values (
    v_cycle.organization_id, v_cycle.branch_id, v_cycle.title,
    v_cycle.description, v_cycle.expected_result, v_cycle.priority,
    'new', v_cycle.employee_user_id, v_creator, now(), v_due_at,
    v_due_at, v_cycle.task_instructions, v_cycle.report_required,
    v_cycle.position_code, v_cycle.report_flow, v_idempotency
  ) returning id into v_task_id;

  for v_snapshot in select value from jsonb_array_elements(v_cycle.report_snapshots) loop
    insert into public.task_report_form_snapshots (
      task_id, template_id, version_id, report_required, schema,
      published_by, published_at, title, sort_order, is_required,
      organization_id
    ) values (
      v_task_id,
      nullif(v_snapshot->>'template_id', '')::uuid,
      nullif(v_snapshot->>'version_id', '')::uuid,
      coalesce((v_snapshot->>'report_required')::boolean, v_cycle.report_required),
      coalesce(v_snapshot->'schema', '[]'::jsonb), v_cycle.approved_by,
      now(), v_snapshot->>'title', coalesce((v_snapshot->>'sort_order')::integer, 0),
      coalesce((v_snapshot->>'is_required')::boolean, true), v_cycle.organization_id
    ) returning id into v_snapshot_id;
    if v_snapshot_id is not null and v_snapshot->>'source_order' = '0' then
      update public.tasks set report_form_snapshot_id = v_snapshot_id where id = v_task_id;
    end if;
  end loop;

  insert into public.approved_task_cycle_issues (cycle_id, issued_task_id, issue_date)
  values (p_cycle_id, v_task_id, p_issue_date);

  insert into public.task_activity_log (task_id, actor_id, action, details)
  values (
    v_task_id, v_cycle.approved_by, 'approved_cycle_task_issued',
    jsonb_build_object('cycle_id', p_cycle_id, 'issue_date', p_issue_date,
      'source_task_id', v_cycle.source_task_id, 'source_report_id', v_cycle.source_report_id)
  );

  update public.approved_task_cycles
  set last_issued_date = p_issue_date,
      next_issue_date = p_issue_date + 1,
      updated_at = now()
  where id = p_cycle_id;

  insert into public.notifications (
    organization_id, recipient_user_id, task_id, title, body, severity
  ) values (
    v_cycle.organization_id, v_cycle.employee_user_id, v_task_id,
    'مهمة معتمدة جديدة',
    'تم إصدار مهمة جديدة من المهمة والتقرير المعتمدين ليوم ' || to_char(p_issue_date, 'DD/MM/YYYY') || '.',
    'info'
  );
  return v_task_id;
end;
$$;

create or replace function public.issue_daily_approved_task_cycles()
returns integer
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_cycle public.approved_task_cycles%rowtype;
  v_today date;
  v_count integer := 0;
begin
  for v_cycle in
    select c.*
    from public.approved_task_cycles c
    join public.organizations o on o.id = c.organization_id
    where (
        (c.active and c.next_issue_date <= (now() at time zone coalesce(nullif(o.timezone, ''), 'Asia/Aden'))::date)
        or exists (
          select 1
          from public.approved_task_cycle_issues i
          join public.tasks t on t.id = i.issued_task_id
          where i.cycle_id = c.id
            and t.deleted_at is null
            and t.due_at <= now()
            and t.status::text not in ('completed_approved', 'report_submitted')
        )
      )
    for update of c skip locked
  loop
    v_today := (now() at time zone coalesce(
      (select timezone from public.organizations where id = v_cycle.organization_id),
      'Asia/Aden'
    ))::date;
    if public.issue_approved_task_cycle(v_cycle.id, v_today) is not null then
      v_count := v_count + 1;
    end if;
  end loop;
  return v_count;
end;
$$;

drop function if exists public.list_visible_tasks(uuid, text, uuid, integer, integer);
create function public.list_visible_tasks(
  p_organization_id uuid default null,
  p_status text default null,
  p_assigned_to uuid default null,
  p_limit integer default 500,
  p_offset integer default 0
)
returns table (
  id uuid,
  organization_id uuid,
  title text,
  description text,
  branch_id uuid,
  due_at timestamptz,
  first_missed_due_at timestamptz,
  rollover_count integer,
  last_rollover_at timestamptz,
  priority text,
  status text,
  report_required boolean,
  report_form_snapshot_id uuid,
  assigned_to uuid,
  assigned_at timestamptz,
  received_at timestamptz,
  opened_at timestamptz,
  created_at timestamptz,
  updated_at timestamptz,
  report_id uuid,
  report_status text,
  report_submitted_at timestamptz,
  report_reviewed_at timestamptz,
  report_review_note text
)
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_user uuid := auth.uid();
  v_limit integer := least(greatest(coalesce(p_limit, 500), 1), 500);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
begin
  if v_user is null then
    raise exception using errcode = '28000', message = 'not_authenticated';
  end if;
  return query
  select t.id, t.organization_id, t.title, t.description, t.branch_id,
    t.due_at, t.first_missed_due_at, t.rollover_count, t.last_rollover_at,
    t.priority::text, t.status::text, t.report_required,
    t.report_form_snapshot_id, t.assigned_to, t.assigned_at, t.received_at,
    t.opened_at, t.created_at, t.updated_at, latest_report.id,
    latest_report.status::text, latest_report.submitted_at,
    latest_report.reviewed_at, latest_report.review_note
  from public.tasks t
  left join lateral (
    select r.id, r.status, r.submitted_at, r.reviewed_at, r.review_note
    from public.task_reports r
    where r.task_id = t.id
    order by r.submitted_at desc nulls last, r.created_at desc, r.id desc
    limit 1
  ) latest_report on true
  where t.deleted_at is null
    and (p_organization_id is null or t.organization_id = p_organization_id)
    and (p_assigned_to is null or t.assigned_to = p_assigned_to)
    and (
      p_status is null or p_status = '' or t.status::text = p_status
      or (p_status = 'pending' and t.status::text in ('new', 'received'))
      or (p_status = 'in_progress' and t.status::text = 'on_hold')
      or (p_status = 'submitted' and t.status::text = 'report_submitted')
      or (p_status = 'approved' and t.status::text in ('completed', 'completed_approved'))
      or (p_status = 'rejected' and t.status::text in ('needs_revision', 'returned'))
      or (p_status = 'late' and t.rollover_count > 0
          and t.status::text not in ('completed_approved', 'report_submitted', 'needs_revision'))
    )
    and (
      t.assigned_to = v_user or t.created_by = v_user
      or public.has_org_permission(t.organization_id, 'tasks.read_all', null::uuid)
      or public.has_org_permission(t.organization_id, 'tasks.read', null::uuid)
      or public.has_org_permission(t.organization_id, 'tasks.review', null::uuid)
      or public.has_org_permission(t.organization_id, 'tasks.manage', null::uuid)
    )
  order by t.due_at nulls last, t.updated_at desc, t.id desc
  limit v_limit offset v_offset;
end;
$$;
revoke all on function public.list_visible_tasks(uuid, text, uuid, integer, integer) from public, anon;
grant execute on function public.list_visible_tasks(uuid, text, uuid, integer, integer) to authenticated;

create or replace view public.employee_performance_analytics
with (security_invoker = true)
as
with task_stats as (
  select
    t.organization_id,
    t.assigned_to as employee_id,
    t.position_code as role_code,
    t.branch_id,
    count(*)::integer as total_tasks,
    count(*) filter (where t.status = 'completed_approved')::integer as completed_tasks,
    count(*) filter (where t.status = 'completed_approved')::integer as verified_tasks,
    count(*) filter (where t.status = 'late' or t.rollover_count > 0)::integer as delayed_tasks,
    count(*) filter (where (t.status = 'late' or t.rollover_count > 0)
      and nullif(trim(t.delay_reason), '') is null)::integer as unexcused_delayed_tasks,
    count(*) filter (where (t.status = 'late' or t.rollover_count > 0)
      and nullif(trim(t.delay_reason), '') is not null)::integer as excused_delayed_tasks,
    count(*) filter (where t.priority = 'critical')::integer as critical_tasks,
    count(*) filter (where t.priority = 'urgent')::integer as urgent_tasks,
    count(*) filter (where t.priority = 'important')::integer as important_tasks,
    count(*) filter (where t.priority = 'normal')::integer as normal_tasks,
    count(*) filter (where t.priority in ('critical', 'urgent'))::integer as high_priority_tasks,
    coalesce(sum(
      case t.priority
        when 'critical' then 3.0
        when 'urgent' then 2.0
        when 'important' then 1.5
        else 1.0
      end
      * case
          when t.result_flag in ('عجز', 'شكوى مصعدة') then 0.5
          else 1.0
        end
      * case
          when t.status = 'completed_approved' and t.rollover_count = 0 then 1.0
          when (t.status = 'late' or t.rollover_count > 0)
            and nullif(trim(t.delay_reason), '') is not null then 0.7
          else 0.0
        end
    ), 0)::numeric as earned_score,
    coalesce(sum(
      case t.priority
        when 'critical' then 3.0
        when 'urgent' then 2.0
        when 'important' then 1.5
        else 1.0
      end
    ), 0)::numeric as max_possible_score
  from public.tasks t
  where t.deleted_at is null
    and t.assigned_to is not null
  group by t.organization_id, t.assigned_to, t.position_code, t.branch_id
), report_stats as (
  select
    t.organization_id,
    t.assigned_to as employee_id,
    count(tr.id)::integer as reports_submitted,
    count(tr.id) filter (where tr.status = 'approved')::integer as reports_approved
  from public.tasks t
  join public.task_reports tr on tr.task_id = t.id
  where t.deleted_at is null
    and t.assigned_to is not null
  group by t.organization_id, t.assigned_to
)
select
  ts.organization_id,
  ts.employee_id,
  m.display_name as employee_name,
  ts.role_code,
  coalesce(r.name_ar, ts.role_code, 'غير محدد') as role_title,
  ts.branch_id,
  coalesce(b.name, 'كل الفروع') as branch_name,
  ts.total_tasks,
  ts.completed_tasks,
  ts.verified_tasks,
  ts.delayed_tasks,
  ts.unexcused_delayed_tasks,
  ts.excused_delayed_tasks,
  ts.critical_tasks,
  ts.urgent_tasks,
  ts.important_tasks,
  ts.normal_tasks,
  ts.high_priority_tasks,
  coalesce(rs.reports_submitted, 0) as reports_submitted,
  coalesce(rs.reports_approved, 0) as reports_approved,
  round(case when ts.max_possible_score > 0 then (ts.earned_score / ts.max_possible_score) * 100 else 0 end, 1) as weighted_score_pct,
  case
    when ts.max_possible_score > 0 and (ts.earned_score / ts.max_possible_score) * 100 >= 90 then 'ممتاز (مرشح لحافز)'
    when ts.max_possible_score > 0 and (ts.earned_score / ts.max_possible_score) * 100 >= 80 then 'جيد جداً'
    when ts.max_possible_score > 0 and (ts.earned_score / ts.max_possible_score) * 100 >= 70 then 'جيد'
    else 'يحتاج متابعة وتدريب'
  end as evaluation_grade
from task_stats ts
left join public.organization_memberships m
  on m.organization_id = ts.organization_id
 and m.user_id = ts.employee_id
 and m.is_active
left join public.roles r on r.code = ts.role_code
left join public.branches b
  on b.organization_id = ts.organization_id
 and b.id = ts.branch_id
left join report_stats rs
  on rs.organization_id = ts.organization_id
 and rs.employee_id = ts.employee_id;

grant select on public.employee_performance_analytics to authenticated;

commit;
