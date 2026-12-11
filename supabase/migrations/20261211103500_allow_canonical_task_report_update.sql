BEGIN;

-- Keep the legacy task-report types while accepting every canonical type
-- emitted by the DOUNHI report designer during unified-task report updates.
CREATE OR REPLACE FUNCTION public.admin_update_unified_task_report(
  p_organization_id uuid,
  p_task_id uuid,
  p_report_mode text,
  p_report_template_id uuid DEFAULT NULL::uuid,
  p_report_version_id uuid DEFAULT NULL::uuid,
  p_report_schema jsonb DEFAULT NULL::jsonb
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
declare
  v_task public.tasks%rowtype;
  v_snapshot_id uuid;
  v_field jsonb;
  v_key text;
  v_type text;
begin
  if not public.management_role_allowed(p_organization_id) then
    raise exception using errcode='42501', message='management_role_required';
  end if;

  select * into v_task
  from public.tasks
  where id = p_task_id
    and organization_id = p_organization_id
    and deleted_at is null
    and (title like 'الجدول الموحد -%' or coalesce(description, '') like '%الجدول الموحد الرسمي:%')
  for update;

  if not found then
    raise exception using errcode='P0002', message='unified_task_not_found';
  end if;

  if p_report_mode = 'none' then
    update public.tasks
    set report_required = false,
        report_flow = 'legacy',
        report_form_snapshot_id = null,
        updated_at = now()
    where id = v_task.id;
    return v_task.id;
  end if;

  if p_report_mode = 'ready' then
    if p_report_template_id is null or p_report_version_id is null then
      raise exception using errcode='22023', message='report_form_version_required';
    end if;
    perform public.publish_task_report_form(v_task.id, p_report_template_id, p_report_version_id, true);
    return v_task.id;
  end if;

  if p_report_mode not in ('auto', 'general') then
    raise exception using errcode='22023', message='invalid_report_mode';
  end if;
  if jsonb_typeof(p_report_schema) <> 'array'
     or jsonb_array_length(p_report_schema) = 0
     or jsonb_array_length(p_report_schema) > 30 then
    raise exception using errcode='22023', message='invalid_auto_report_schema';
  end if;

  for v_field in select value from jsonb_array_elements(p_report_schema) loop
    v_key := coalesce(v_field->>'key', '');
    v_type := coalesce(v_field->>'type', '');
    if jsonb_typeof(v_field) <> 'object'
       or length(trim(v_key)) < 2
       or length(v_key) > 80
       or length(trim(coalesce(v_field->>'label', ''))) < 2
       or v_type not in (
         'text','textarea','number','date','time','select','checkbox','rating',
         'percentage','money','calculated','attachment',
         'short_text','long_text','multiselect','boolean','table','image','file',
         'signature','decision_notes','multi_select','notes'
       ) then
      raise exception using errcode='22023', message='invalid_auto_report_field';
    end if;
  end loop;

  select id into v_snapshot_id
  from public.task_report_form_snapshots
  where task_id = v_task.id
  for update;
  if v_snapshot_id is null then
    insert into public.task_report_form_snapshots(
      task_id, template_id, version_id, report_required, schema, published_by
    ) values (
      v_task.id, null, null, true, p_report_schema, auth.uid()
    ) returning id into v_snapshot_id;
  else
    update public.task_report_form_snapshots
    set template_id = null,
        version_id = null,
        report_required = true,
        schema = p_report_schema,
        published_by = auth.uid(),
        published_at = now()
    where id = v_snapshot_id;
  end if;

  update public.tasks
  set report_flow = 'multi_form',
      report_required = true,
      report_form_snapshot_id = v_snapshot_id,
      updated_at = now()
  where id = v_task.id;

  insert into public.task_activity_log(task_id, actor_id, action, details)
  values (
    v_task.id, auth.uid(), 'report_form_attached',
    jsonb_build_object('snapshot_id', v_snapshot_id, 'report_mode', p_report_mode)
  );

  return v_task.id;
end;
$$;

COMMIT;
