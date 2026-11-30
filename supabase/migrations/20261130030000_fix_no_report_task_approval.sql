-- Treat tasks without a required report as task approvals, not report reviews.
-- This also repairs legacy optional tasks that were incorrectly marked report_submitted.

create or replace function public.mobile_record_task_update(
  p_task_id uuid,
  p_status text,
  p_note text default null
)
returns uuid
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_task public.tasks%rowtype;
  v_next text;
  v_action text;
  v_active_assignee boolean;
begin
  if auth.uid() is null then
    raise exception using errcode='28000', message='not_authenticated';
  end if;

  select * into v_task
  from public.tasks
  where id = p_task_id and deleted_at is null
  for update;

  if not found or (v_task.assigned_to <> auth.uid() and v_task.created_by <> auth.uid()) then
    raise exception using errcode='P0002', message='task_not_found';
  end if;

  select exists (
    select 1 from public.organization_memberships m
    where m.organization_id = v_task.organization_id
      and m.user_id = auth.uid()
      and m.is_active = true
      and v_task.assigned_to = auth.uid()
  ) into v_active_assignee;

  if not v_active_assignee
     and not public.has_org_permission(v_task.organization_id, 'tasks.read', null::uuid) then
    raise exception using errcode='42501', message='permission_denied';
  end if;

  if p_status = 'in_progress'
     and v_task.status in ('new', 'received', 'in_progress', 'needs_revision') then
    v_next := 'in_progress';
    v_action := 'started';
  elsif p_status in ('pending', 'received') then
    v_next := 'received';
    v_action := 'received';
  elsif p_status = 'submitted' then
    if v_task.report_required = true then
      if not exists (
        select 1 from public.task_reports r
        where r.task_id = v_task.id and r.submitted_by = auth.uid()
      ) then
        raise exception using errcode='22023', message='task_report_required';
      end if;
      v_next := 'report_submitted';
      v_action := 'report_submitted';
    else
      -- No report is required: submit the task itself for administration approval.
      -- The database enum stores both queues as report_submitted; the UI
      -- distinguishes them using report_required.
      v_next := 'report_submitted';
      v_action := 'task_submitted';
    end if;
  else
    raise exception using errcode='22023', message='invalid_progress_status';
  end if;

  insert into public.task_activity_log(task_id, actor_id, action, details)
  values (
    v_task.id,
    auth.uid(),
    v_action,
    jsonb_build_object(
      'note', nullif(trim(p_note), ''),
      'previous_status', v_task.status,
      'new_status', v_next,
      'report_required', v_task.report_required
    )
  );

  update public.tasks
  set status = v_next::public.task_status,
      started_at = case when v_next = 'in_progress' then coalesce(started_at, now()) else started_at end,
      report_submitted_at = case when v_next = 'report_submitted' then coalesce(report_submitted_at, now()) else report_submitted_at end,
      updated_at = now()
  where id = v_task.id;

  return v_task.id;
end;
$$;

create or replace function public.mobile_submit_task_report(
  p_task_id uuid,
  p_values jsonb,
  p_idempotency_key text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_task public.tasks%rowtype;
  v_report public.task_reports%rowtype;
  v_snapshot public.task_report_form_snapshots%rowtype;
  v_field jsonb;
  v_raw jsonb;
  v_key text;
  v_type text;
  v_clean_values jsonb := p_values;
  v_signatures jsonb := '[]'::jsonb;
  v_signature_id uuid;
  v_signature jsonb;
  v_idempotency_key text;
  v_now timestamptz := now();
begin
  if v_user_id is null then
    raise exception using errcode='28000', message='not_authenticated';
  end if;
  if p_values is null or jsonb_typeof(p_values) <> 'object' then
    raise exception using errcode='22023', message='invalid_task_report_payload';
  end if;
  if p_idempotency_key is not null
     and (length(trim(p_idempotency_key)) = 0 or length(p_idempotency_key) > 200) then
    raise exception using errcode='22023', message='invalid_report_idempotency_key';
  end if;

  v_idempotency_key := coalesce(nullif(trim(p_idempotency_key), ''), 'report:' || p_task_id::text || ':' || gen_random_uuid()::text);

  select * into v_task
  from public.tasks
  where id = p_task_id and deleted_at is null
  for update;

  if not found or v_task.assigned_to <> v_user_id then
    raise exception using errcode='P0002', message='task_not_found';
  end if;
  if not exists (
    select 1 from public.organization_memberships m
    where m.organization_id = v_task.organization_id
      and m.user_id = v_user_id
      and m.is_active
  ) then
    raise exception using errcode='42501', message='employee_not_active';
  end if;

  select * into v_report
  from public.task_reports
  where submitted_by = v_user_id and idempotency_key = v_idempotency_key;
  if found then
    if v_report.task_id <> v_task.id then
      raise exception using errcode='22023', message='report_idempotency_key_conflict';
    end if;
    return jsonb_build_object('report', jsonb_build_object(
      'id', v_report.id, 'task_id', v_report.task_id, 'submitted_by', v_report.submitted_by,
      'values', v_report.values, 'created_at', v_report.created_at
    ));
  end if;

  if v_task.status not in ('in_progress', 'needs_revision') then
    raise exception using errcode='22023', message='task_must_be_in_progress';
  end if;

  -- Defensive guard for old clients/offline queue: never create a report for an optional task.
  if v_task.report_required = false and v_task.report_form_snapshot_id is null then
    insert into public.task_activity_log(task_id, actor_id, action, details)
    values (v_task.id, v_user_id, 'task_submitted', jsonb_build_object('report_required', false));
    update public.tasks
    set status = 'report_submitted', updated_at = v_now
    where id = v_task.id;
    return jsonb_build_object('task_id', v_task.id, 'report_required', false, 'report_created', false);
  end if;

  if v_task.report_required and v_task.report_form_snapshot_id is null then
    raise exception using errcode='22023', message='task_report_snapshot_missing';
  end if;

  if v_task.report_form_snapshot_id is not null then
    select * into v_snapshot
    from public.task_report_form_snapshots
    where id = v_task.report_form_snapshot_id and task_id = v_task.id;
    if not found then
      raise exception using errcode='22023', message='task_report_snapshot_missing';
    end if;

    for v_key in select jsonb_object_keys(p_values) loop
      if not exists (
        select 1 from jsonb_array_elements(v_snapshot.schema) f(value)
        where f.value->>'key' = v_key
      ) then
        raise exception using errcode='22023', message='unknown_report_field:' || v_key;
      end if;
    end loop;

    for v_field in select value from jsonb_array_elements(v_snapshot.schema) loop
      v_key := coalesce(v_field->>'key', '');
      v_type := coalesce(v_field->>'type', '');
      v_raw := p_values->v_key;
      perform public.report_validate_field(v_field, v_raw, p_values, v_task.id);
      if v_type = 'signature'
         and jsonb_typeof(v_raw) = 'object'
         and jsonb_typeof(v_raw->'strokes') = 'array'
         and jsonb_array_length(v_raw->'strokes') > 0 then
        v_signature_id := gen_random_uuid();
        v_clean_values := jsonb_set(
          v_clean_values,
          array[v_key],
          jsonb_build_object(
            'signature_attachment_id', v_signature_id,
            'acknowledged', coalesce(v_raw->'acknowledged', 'false'::jsonb),
            'signed_at', v_now
          ),
          true
        );
        v_signatures := v_signatures || jsonb_build_array(jsonb_build_object(
          'id', v_signature_id,
          'field_key', v_key,
          'strokes', v_raw->'strokes',
          'consent_text', coalesce(v_field->'config'->>'consent_text', ''),
          'acknowledged', coalesce((v_raw->>'acknowledged')::boolean, false)
        ));
      elsif v_type = 'signature' then
        v_clean_values := v_clean_values - v_key;
      end if;
    end loop;
  else
    if exists (
      select 1 from public.task_report_fields f
      where f.task_id = v_task.id and f.field_type = 'signature'
    ) then
      raise exception using errcode='22023', message='report_signature_requires_snapshot';
    end if;
    for v_key in select jsonb_object_keys(p_values) loop
      if not exists (
        select 1 from public.task_report_fields f
        where f.task_id = v_task.id and f.field_key = v_key
      ) then
        raise exception using errcode='22023', message='unknown_report_field:' || v_key;
      end if;
    end loop;
    for v_field in select jsonb_build_object(
      'field_key', f.field_key, 'label', f.label, 'required', f.is_required
    ) as value from public.task_report_fields f where f.task_id = v_task.id loop
      v_key := v_field.value->>'field_key';
      if coalesce((v_field.value->>'required')::boolean, false)
         and (p_values->v_key is null or p_values->v_key = 'null'::jsonb
           or (jsonb_typeof(p_values->v_key) = 'string' and trim(p_values->>v_key) = '')) then
        raise exception using errcode='22023', message='required_report_field_missing:' || coalesce(v_field.value->>'label', v_key);
      end if;
    end loop;
  end if;

  insert into public.task_reports(
    task_id, submitted_by, status, values, submitted_at, report_form_snapshot_id, idempotency_key
  ) values (
    v_task.id, v_user_id, 'submitted', v_clean_values, v_now,
    v_task.report_form_snapshot_id, v_idempotency_key
  ) returning * into v_report;

  for v_signature in select value from jsonb_array_elements(v_signatures) loop
    insert into public.task_report_signature_attachments(
      id, task_id, report_id, report_form_snapshot_id, field_key, signed_by,
      consent_text, acknowledged, stroke_paths, signed_at
    ) values (
      (v_signature->>'id')::uuid, v_task.id, v_report.id, v_task.report_form_snapshot_id,
      v_signature->>'field_key', v_user_id, coalesce(v_signature->>'consent_text', ''),
      coalesce((v_signature->>'acknowledged')::boolean, false), v_signature->'strokes', v_now
    );
  end loop;

  insert into public.task_activity_log(task_id, actor_id, action, details)
  values (v_task.id, v_user_id, 'report_submitted', jsonb_build_object(
    'report_id', v_report.id, 'snapshot_id', v_task.report_form_snapshot_id
  ));

  update public.tasks
  set status = 'report_submitted', report_submitted_at = v_now, updated_at = v_now
  where id = v_task.id;

  return jsonb_build_object('report', jsonb_build_object(
    'id', v_report.id, 'task_id', v_report.task_id, 'submitted_by', v_report.submitted_by,
    'values', v_report.values, 'created_at', v_report.created_at
  ));
end;
$$;

create or replace function public.mobile_review_task(
  p_task_id uuid,
  p_decision text,
  p_note text default null
)
returns uuid
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_user_id uuid := auth.uid();
  v_task public.tasks%rowtype;
  v_report public.task_reports%rowtype;
  v_role text;
  v_next public.task_status;
  v_has_report boolean;
begin
  if v_user_id is null then
    raise exception using errcode='28000', message='not_authenticated';
  end if;

  select ra.role_code into v_role
  from public.role_assignments ra
  join public.organization_memberships m
    on m.id = ra.membership_id and m.organization_id = ra.organization_id
  where m.user_id = v_user_id and m.is_active
    and ra.role_code in ('owner', 'admin_followup')
  order by case when ra.role_code = 'owner' then 0 else 1 end
  limit 1;

  if v_role is null then
    raise exception using errcode='42501', message='permission_denied';
  end if;
  if p_decision not in ('approved', 'rejected') then
    raise exception using errcode='22023', message='invalid_review_decision';
  end if;

  select * into v_task
  from public.tasks
  where id = p_task_id and deleted_at is null
  for update;

  if not found or v_task.assigned_to = v_user_id then
    raise exception using errcode='P0002', message='task_not_found';
  end if;

  select exists (
    select 1 from public.task_reports r
    where r.task_id = v_task.id and r.status = 'submitted'
  ) into v_has_report;

  if v_task.report_required = true then
    if v_task.status <> 'report_submitted' or not v_has_report then
      raise exception using errcode='P0002', message='task_report_not_found';
    end if;
    select * into v_report
    from public.task_reports
    where task_id = v_task.id and status = 'submitted'
    order by submitted_at desc
    limit 1
    for update;
  elsif v_task.status <> 'report_submitted' then
    raise exception using errcode='P0002', message='task_not_submitted';
  end if;

  v_next := case when p_decision = 'approved' then 'completed_approved' else 'needs_revision' end;

  if v_has_report then
    update public.task_reports
    set status = case when p_decision = 'approved' then 'approved' else 'returned' end,
        reviewed_by = v_user_id,
        reviewed_at = now(),
        review_action = case when p_decision = 'approved' then 'approved' else 'returned_for_revision' end,
        review_note = nullif(trim(p_note), ''),
        updated_at = now()
    where id = v_report.id;
  end if;

  insert into public.task_activity_log(task_id, actor_id, action, details)
  values (
    v_task.id,
    v_user_id,
    p_decision,
    jsonb_build_object(
      'note', nullif(trim(p_note), ''),
      'report_reviewed', v_has_report,
      'report_required', v_task.report_required
    )
  );

  update public.tasks
  set status = v_next,
      approved_at = case when v_next = 'completed_approved' then now() else null end,
      updated_at = now()
  where id = v_task.id;

  return v_task.id;
end;
$$;

-- Repair legacy optional tasks that were incorrectly placed in the report queue.
update public.tasks t
set status = 'report_submitted', updated_at = now()
where t.report_required = false
  and t.status = 'report_submitted'
  and not exists (select 1 from public.task_reports r where r.task_id = t.id);
