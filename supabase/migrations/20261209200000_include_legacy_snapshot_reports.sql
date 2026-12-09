begin;

-- Preserve the per-task authorization check while including immutable snapshot
-- reports for older tasks whose report_flow is still "legacy".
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
  end if;

  if coalesce(v_task.report_flow, '') = 'multi_form'
     or v_task.report_form_snapshot_id is not null then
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
      'report_form_snapshot_id', v_task.report_form_snapshot_id,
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
  'Returns authorized task details and snapshot-backed reports for current multi-form and legacy snapshot tasks.';

create or replace function public.get_visible_approved_employee_report_fields(
  p_task_ids uuid[]
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_user uuid := auth.uid();
  v_task_id uuid;
  v_details jsonb;
  v_task jsonb;
  v_report jsonb;
  v_snapshot jsonb;
  v_result jsonb := '[]'::jsonb;
begin
  if v_user is null then
    raise exception using errcode = '28000', message = 'not_authenticated';
  end if;

  if cardinality(coalesce(p_task_ids, array[]::uuid[])) > 50 then
    raise exception using errcode = '22023', message = 'too_many_task_ids';
  end if;

  for v_task_id in
    select requested.task_id
    from unnest(coalesce(p_task_ids, array[]::uuid[]))
      with ordinality as requested(task_id, ord)
    where requested.task_id is not null
    group by requested.task_id
    order by min(requested.ord)
  loop
    v_details := public.get_visible_task_details(v_task_id);
    v_task := v_details -> 'task';

    -- Accept both current multi-form tasks and legacy tasks that still carry
    -- an immutable report snapshot, matching the Flutter visibility guard.
    if not (
      coalesce(v_task ->> 'report_flow', '') = 'multi_form'
      or nullif(v_task ->> 'report_form_snapshot_id', '') is not null
      or jsonb_array_length(coalesce(v_details -> 'snapshots', '[]'::jsonb)) > 0
    ) or coalesce(v_task ->> 'status', '') not in (
      'completed_approved', 'completed', 'approved'
    ) then
      continue;
    end if;

    if exists (
      select 1
      from public.task_report_collections c
      where c.report_task_id = v_task_id
    ) then
      continue;
    end if;

    for v_report in
      select report_row.value
      from jsonb_array_elements(
        coalesce(v_details -> 'reports', '[]'::jsonb)
      ) as report_row(value)
      where report_row.value ->> 'status' = 'approved'
      order by report_row.value ->> 'submitted_at' desc nulls last
    loop
      select snapshot_row.value
      into v_snapshot
      from jsonb_array_elements(
        coalesce(v_details -> 'snapshots', '[]'::jsonb)
      ) as snapshot_row(value)
      where snapshot_row.value ->> 'id' =
        v_report ->> 'report_form_snapshot_id'
      limit 1;

      if v_snapshot is null then
        continue;
      end if;

      v_result := v_result || jsonb_build_array(jsonb_build_object(
        'title', coalesce(v_snapshot ->> 'title', ''),
        'task_title', coalesce(v_task ->> 'title', ''),
        'schema', case
          when jsonb_typeof(v_snapshot -> 'schema') = 'array'
            then v_snapshot -> 'schema'
          else '[]'::jsonb
        end,
        'values', coalesce(v_report -> 'values', '{}'::jsonb),
        'status', 'approved',
        'submitted_at', v_report -> 'submitted_at'
      ));
    end loop;
  end loop;

  return v_result;
end;
$$;

revoke all on function public.get_visible_approved_employee_report_fields(uuid[]) from public, anon;
grant execute on function public.get_visible_approved_employee_report_fields(uuid[]) to authenticated;
comment on function public.get_visible_approved_employee_report_fields(uuid[]) is
  'Returns approved independent report fields for current multi-form tasks and legacy tasks with immutable snapshots, after per-task authorization; omits unified-report tasks.';

commit;
