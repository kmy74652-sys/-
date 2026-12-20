begin;

-- UI deduplicates approved cycles by organization, employee, branch and title.
-- Hide the whole displayed group if any matching cycle has an issued task that
-- is not approved, including issues linked to an older duplicate cycle.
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
      from public.approved_task_cycles pending_cycle
      join public.approved_task_cycle_issues pending_issue
        on pending_issue.cycle_id = pending_cycle.id
      join public.tasks pending_task
        on pending_task.id = pending_issue.issued_task_id
      where pending_cycle.organization_id = c.organization_id
        and pending_cycle.employee_user_id = c.employee_user_id
        and pending_cycle.branch_id is not distinct from c.branch_id
        and lower(regexp_replace(btrim(pending_cycle.title), '[[:space:]]+', ' ', 'g'))
          = lower(regexp_replace(btrim(c.title), '[[:space:]]+', ' ', 'g'))
        and pending_task.deleted_at is null
        and pending_task.status::text <> 'completed_approved'
    )
  order by c.active desc, c.next_issue_date, c.approved_at desc;
end;
$$;

revoke all on function public.list_approved_task_cycles() from public, anon;
grant execute on function public.list_approved_task_cycles() to authenticated;

commit;
