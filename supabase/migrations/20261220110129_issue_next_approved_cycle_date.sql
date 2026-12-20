begin;

-- A manual issue request must not return today's already-approved task as if
-- it created a new one. If today's issue is approved, advance to the next
-- scheduled issue date while preserving the one-issue-per-cycle-per-day key.
create or replace function public.issue_approved_task_cycle_now(p_cycle_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_org uuid;
  v_task_id uuid;
  v_timezone text;
  v_today date;
  v_next_issue_date date;
  v_issue_date date;
begin
  select c.organization_id, c.next_issue_date
  into v_org, v_next_issue_date
  from public.approved_task_cycles c
  where c.id = p_cycle_id and c.active and c.deleted_at is null;

  if v_org is null then
    raise exception using errcode = 'P0002', message = 'cycle_not_active';
  end if;
  if not public.has_org_permission(v_org, 'tasks.review', null::uuid) then
    raise exception using errcode = '42501', message = 'cycle_management_not_allowed';
  end if;

  select coalesce(nullif(o.timezone, ''), 'Asia/Aden')
  into v_timezone
  from public.organizations o
  where o.id = v_org;
  v_timezone := coalesce(v_timezone, 'Asia/Aden');
  v_today := (now() at time zone v_timezone)::date;
  v_issue_date := v_today;

  if exists (
    select 1
    from public.approved_task_cycle_issues i
    join public.tasks t on t.id = i.issued_task_id
    where i.cycle_id = p_cycle_id
      and i.issue_date = v_today
      and t.deleted_at is null
      and t.status::text = 'completed_approved'
  ) then
    v_issue_date := greatest(
      coalesce(v_next_issue_date, v_today + 1),
      v_today + 1
    );
  end if;

  v_task_id := public.issue_approved_task_cycle(p_cycle_id, v_issue_date);
  return v_task_id;
end;
$$;

revoke all on function public.issue_approved_task_cycle_now(uuid) from public, anon;
grant execute on function public.issue_approved_task_cycle_now(uuid) to authenticated;

commit;
