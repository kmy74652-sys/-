begin;

-- Shared read API for the task list.  The source of truth remains tasks and
-- task_reports; this function only gives every client the same visibility and
-- latest-report rules.
create or replace function public.list_visible_tasks(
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
  due_at timestamptz,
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
  select
    t.id,
    t.organization_id,
    t.title,
    t.description,
    t.due_at,
    t.priority::text,
    t.status::text,
    t.report_required,
    t.report_form_snapshot_id,
    t.assigned_to,
    t.assigned_at,
    t.received_at,
    t.opened_at,
    t.created_at,
    t.updated_at,
    latest_report.id,
    latest_report.status::text,
    latest_report.submitted_at,
    latest_report.reviewed_at,
    latest_report.review_note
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
      p_status is null
      or p_status = ''
      or t.status::text = p_status
      or (p_status = 'pending' and t.status::text in ('new', 'received'))
      or (p_status = 'in_progress' and t.status::text = 'on_hold')
      or (p_status = 'submitted' and t.status::text = 'report_submitted')
      or (p_status = 'approved' and t.status::text in ('completed', 'completed_approved'))
      or (p_status = 'rejected' and t.status::text in ('needs_revision', 'returned'))
    )
    and (
      t.assigned_to = v_user
      or t.created_by = v_user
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

comment on function public.list_visible_tasks(uuid, text, uuid, integer, integer)
is 'Shared task-list read API. Reads tasks and the latest task report without replacing either source table.';

commit;
