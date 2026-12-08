begin;

-- Keep approved-cycle history and issue links, but stop a cycle when its
-- approved source task is administratively deleted.
create or replace function public.admin_delete_task(
  p_organization_id uuid,
  p_task_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = public, auth
as $$
begin
  if not public.management_role_allowed(p_organization_id) then
    raise exception using errcode = '42501', message = 'management_role_required';
  end if;

  if not exists (
    select 1
    from public.tasks
    where id = p_task_id
      and organization_id = p_organization_id
  ) then
    raise exception using errcode = 'P0002', message = 'task_not_found';
  end if;

  -- Preserve the approved-cycle row and deactivate its recurrence before the
  -- existing source-task deletion. The task deletion behavior itself is unchanged.
  update public.approved_task_cycles
  set active = false, updated_at = now()
  where source_task_id = p_task_id
    and organization_id = p_organization_id
    and active;

  perform set_config('app.allow_task_delete', 'on', true);

  delete from public.tasks
  where id = p_task_id
    and organization_id = p_organization_id;

  return p_task_id;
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
  where public.has_org_permission(c.organization_id, 'tasks.review', null::uuid)
    and exists (
      select 1
      from public.tasks t
      where t.id = c.source_task_id
        and t.deleted_at is null
    )
  order by c.active desc, c.next_issue_date, c.approved_at desc;
end;
$$;

-- All cycle creation paths populate source_task_id. Its FK uses ON DELETE SET
-- NULL, so a null source identifies a cycle whose approved task was deleted.
-- Preserve the cycle and its existing issue-history rows, but prevent future
-- re-issuance from these deleted sources.
update public.approved_task_cycles c
set active = false, updated_at = now()
where c.active
  and (
    c.source_task_id is null
    or not exists (
      select 1 from public.tasks t where t.id = c.source_task_id
    )
  );

revoke all on function public.admin_delete_task(uuid, uuid) from public, anon;
grant execute on function public.admin_delete_task(uuid, uuid) to authenticated;
revoke all on function public.list_approved_task_cycles() from public, anon;
grant execute on function public.list_approved_task_cycles() to authenticated;

commit;
