begin;

create or replace function public.get_visible_task_details(p_task_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_user uuid := auth.uid();
  v_task public.tasks%rowtype;
  v_can_read boolean;
  v_employee_name text;
  v_fields jsonb := '[]'::jsonb;
  v_steps jsonb := '[]'::jsonb;
  v_snapshots jsonb := '[]'::jsonb;
  v_reports jsonb := '[]'::jsonb;
  v_drafts jsonb := '[]'::jsonb;
begin
  if v_user is null then
    raise exception using errcode = '28000', message = 'not_authenticated';
  end if;

  select * into v_task
  from public.tasks t
  where t.id = p_task_id and t.deleted_at is null;

  if not found then
    raise exception using errcode = 'P0002', message = 'task_not_found';
  end if;

  v_can_read := v_task.assigned_to = v_user
    or v_task.created_by = v_user
    or public.has_org_permission(v_task.organization_id, 'tasks.read', null::uuid)
    or public.has_org_permission(v_task.organization_id, 'tasks.manage', null::uuid);
  if not v_can_read then
    raise exception using errcode = '42501', message = 'permission_denied';
  end if;

  select m.display_name into v_employee_name
  from public.organization_memberships m
  where m.organization_id = v_task.organization_id
    and m.user_id = v_task.assigned_to
    and m.is_active
  limit 1;

  if coalesce(v_task.report_flow, '') <> 'multi_form' then
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', f.id,
      'label', f.label,
      'field_key', f.field_key,
      'field_type', f.field_type,
      'is_required', f.is_required,
      'options', f.options,
      'sort_order', f.sort_order
    ) order by f.sort_order), '[]'::jsonb)
    into v_fields
    from public.task_report_fields f
    where f.task_id = v_task.id;

    select coalesce(jsonb_agg(jsonb_build_object(
      'id', s.id,
      'title', s.title,
      'instructions', s.instructions,
      'sort_order', s.sort_order,
      'is_required', s.is_required,
      'evidence_required', s.evidence_required,
      'evidence_instructions', s.evidence_instructions,
      'completed_at', s.completed_at
    ) order by s.sort_order), '[]'::jsonb)
    into v_steps
    from public.task_execution_steps s
    where s.task_id = v_task.id;
  else
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', s.id,
      'task_id', s.task_id,
      'title', s.title,
      'sort_order', s.sort_order,
      'is_required', s.is_required,
      'schema', s.schema
    ) order by s.sort_order, s.id), '[]'::jsonb)
    into v_snapshots
    from public.task_report_form_snapshots s
    where s.task_id = v_task.id;

    select coalesce(jsonb_agg(jsonb_build_object(
      'id', r.id,
      'report_form_snapshot_id', r.report_form_snapshot_id,
      'values', r.values,
      'status', r.status,
      'review_note', r.review_note,
      'submitted_at', r.submitted_at
    ) order by r.submitted_at desc nulls last), '[]'::jsonb)
    into v_reports
    from public.task_reports r
    where r.task_id = v_task.id;

    select coalesce(jsonb_agg(jsonb_build_object(
      'snapshot_id', d.snapshot_id,
      'values', d.values,
      'updated_at', d.updated_at
    ) order by d.updated_at desc nulls last), '[]'::jsonb)
    into v_drafts
    from public.task_report_drafts d
    where d.task_id = v_task.id;
  end if;

  return jsonb_build_object(
    'task', jsonb_build_object(
      'id', v_task.id,
      'title', v_task.title,
      'description', v_task.description,
      'due_at', v_task.due_at,
      'priority', v_task.priority,
      'status', v_task.status,
      'task_instructions', v_task.task_instructions,
      'proof_required', v_task.proof_required,
      'proof_instructions', v_task.proof_instructions,
      'report_flow', v_task.report_flow,
      'report_required', v_task.report_required,
      'employee_name', v_employee_name
    ),
    'fields', v_fields,
    'steps', v_steps,
    'snapshots', v_snapshots,
    'reports', v_reports,
    'drafts', v_drafts
  );
end;
$$;

revoke all on function public.get_visible_task_details(uuid) from public, anon;
grant execute on function public.get_visible_task_details(uuid) to authenticated;
comment on function public.get_visible_task_details(uuid) is
  'Returns one authorized task details payload for the mobile details screen, including the assigned employee name.';

commit;
