begin;

-- Attach designer-form tasks to the snapshot workflow. Existing snapshots stay immutable.
create or replace function public.publish_task_report_form(
  p_task_id uuid,
  p_template_id uuid,
  p_version_id uuid,
  p_report_required boolean
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_task public.tasks%rowtype;
  v_template public.report_form_templates%rowtype;
  v_version public.report_form_versions%rowtype;
  v_snapshot uuid;
  v_schema jsonb;
begin
  if v_user is null then
    raise exception using errcode='28000', message='not_authenticated';
  end if;

  select * into v_task
  from public.tasks
  where id=p_task_id and deleted_at is null
  for update;
  if not found then
    raise exception using errcode='P0002', message='task_not_found';
  end if;

  if not public.has_org_permission(v_task.organization_id, 'tasks.manage', null::uuid)
     and not public.report_designer_allowed_for_org(v_task.organization_id) then
    raise exception using errcode='42501', message='permission_denied';
  end if;

  if v_task.report_form_snapshot_id is not null
     or exists (
       select 1 from public.task_report_form_snapshots s
       where s.task_id=v_task.id
     ) then
    raise exception using errcode='22023', message='report_form_snapshot_immutable';
  end if;

  select * into v_template
  from public.report_form_templates
  where id=p_template_id
    and organization_id=v_task.organization_id
    and is_active;
  if not found then
    raise exception using errcode='P0002', message='report_form_template_not_found';
  end if;

  select * into v_version
  from public.report_form_versions
  where id=p_version_id and template_id=p_template_id
  for share;
  if not found
     or v_version.status <> 'published'
     or v_version.approved_by is null
     or v_version.approved_at is null then
    raise exception using errcode='22023', message='report_form_version_requires_approval';
  end if;

  if v_task.position_code is null then
    raise exception using errcode='22023', message='task_role_missing';
  end if;
  if v_task.position_code <> v_template.role_code then
    raise exception using errcode='22023', message='report_template_role_mismatch';
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'key',f.field_key,
        'label',f.label,
        'description',f.description,
        'type',f.field_type,
        'required',f.is_required,
        'repeatable',f.repeatable,
        'options',f.options,
        'validation',f.validation,
        'config',f.config
      ) order by f.sort_order
    ),
    '[]'::jsonb
  ) into v_schema
  from public.report_form_version_fields f
  where f.version_id=p_version_id;
  if jsonb_array_length(v_schema)=0 then
    raise exception using errcode='22023', message='report_form_fields_required';
  end if;

  insert into public.task_report_form_snapshots(
    task_id,template_id,version_id,report_required,schema,published_by,
    title,sort_order,is_required,organization_id
  ) values (
    v_task.id,v_template.id,v_version.id,
    coalesce(p_report_required,v_version.report_required),v_schema,v_user,
    v_template.title,0,coalesce(p_report_required,v_version.report_required),
    v_task.organization_id
  ) returning id into v_snapshot;

  update public.tasks
  set report_flow='multi_form',
      report_required=coalesce(p_report_required,v_version.report_required),
      report_form_snapshot_id=v_snapshot,
      updated_at=now()
  where id=v_task.id;

  insert into public.task_activity_log(task_id,actor_id,action,details)
  values (
    v_task.id,v_user,'report_form_published',
    jsonb_build_object('snapshot_id',v_snapshot,'version_id',v_version.id)
  );
  return v_snapshot;
end;
$$;

-- Return snapshot forms and their responses for legacy tasks that already have an attached snapshot.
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
     or v_task.report_form_snapshot_id is not null
     or exists (
       select 1 from public.task_report_form_snapshots s
       where s.task_id = v_task.id
     ) then
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', s.id,
      'task_id', s.task_id,
      'title', coalesce(s.title, t.title),
      'sort_order', s.sort_order,
      'is_required', s.is_required,
      'schema', s.schema
    ) order by s.sort_order, s.id), '[]'::jsonb)
    into v_snapshots
    from public.task_report_form_snapshots s
    left join public.report_form_templates t on t.id = s.template_id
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
      'report_form_snapshot_id', v_task.report_form_snapshot_id,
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

-- Permit only the primary attached snapshot on legacy tasks; multi-form tasks may keep multiple snapshots.
create or replace function public.save_task_report_draft(
  p_task_id uuid,
  p_snapshot_id uuid,
  p_values jsonb
)
returns uuid
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_id uuid;
begin
  if auth.uid() is null or p_values is null or jsonb_typeof(p_values) <> 'object' then
    raise exception using errcode='22023', message='invalid_task_report_draft';
  end if;

  if not exists (
    select 1
    from public.tasks t
    join public.task_report_form_snapshots s
      on s.task_id=t.id and s.id=p_snapshot_id
    where t.id=p_task_id
      and t.assigned_to=auth.uid()
      and (t.report_flow='multi_form' or t.report_form_snapshot_id=p_snapshot_id)
  ) then
    raise exception using errcode='42501', message='task_draft_not_allowed';
  end if;

  insert into public.task_report_drafts(task_id,snapshot_id,employee_id,values,updated_at)
  values(p_task_id,p_snapshot_id,auth.uid(),p_values,now())
  on conflict(task_id,snapshot_id,employee_id)
  do update set values=excluded.values,updated_at=now()
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.mobile_submit_task_report_form(
  p_task_id uuid,
  p_snapshot_id uuid,
  p_values jsonb,
  p_idempotency_key text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_task public.tasks%rowtype;
  v_snapshot public.task_report_form_snapshots%rowtype;
  v_report public.task_reports%rowtype;
  v_field jsonb;
  v_raw jsonb;
  v_key text;
  v_type text;
  v_clean jsonb := p_values;
  v_sigs jsonb := '[]';
  v_sig jsonb;
  v_sig_id uuid;
  v_now timestamptz := now();
  v_idem text;
begin
  if auth.uid() is null then
    raise exception using errcode='28000', message='not_authenticated';
  end if;
  if p_values is null or jsonb_typeof(p_values) <> 'object' then
    raise exception using errcode='22023', message='invalid_task_report_payload';
  end if;
  if p_idempotency_key is not null
     and (length(trim(p_idempotency_key))=0 or length(p_idempotency_key)>200) then
    raise exception using errcode='22023', message='invalid_report_idempotency_key';
  end if;

  v_idem := coalesce(nullif(trim(p_idempotency_key),''),
    'report:'||p_task_id||':'||p_snapshot_id||':'||gen_random_uuid());
  select * into v_task from public.tasks
  where id=p_task_id and deleted_at is null for update;
  if not found or v_task.assigned_to <> auth.uid()
     or (v_task.report_flow <> 'multi_form'
         and v_task.report_form_snapshot_id is distinct from p_snapshot_id) then
    raise exception using errcode='P0002', message='task_not_found';
  end if;
  if not exists (
    select 1 from public.organization_memberships m
    where m.organization_id=v_task.organization_id
      and m.user_id=auth.uid() and m.is_active
  ) then
    raise exception using errcode='42501', message='employee_not_active';
  end if;

  select * into v_report
  from public.task_reports
  where submitted_by=auth.uid() and idempotency_key=v_idem;
  if found then
    if v_report.task_id<>p_task_id
       or v_report.report_form_snapshot_id<>p_snapshot_id then
      raise exception using errcode='22023', message='report_idempotency_key_conflict';
    end if;
    return jsonb_build_object('report_id',v_report.id,'task_id',v_report.task_id,
      'snapshot_id',v_report.report_form_snapshot_id,'values',v_report.values);
  end if;

  if v_task.status not in ('in_progress','needs_revision','report_submitted') then
    raise exception using errcode='22023', message='task_must_be_in_progress';
  end if;
  if exists (
    select 1 from public.task_execution_steps s
    where s.task_id=p_task_id and s.is_required and s.completed_at is null
  ) then
    raise exception using errcode='22023', message='required_task_steps_incomplete';
  end if;
  if v_task.proof_required and not exists (
    select 1 from public.task_attachments a
    where a.task_id=p_task_id and a.execution_step_id is null
  ) then
    raise exception using errcode='22023', message='task_proof_required';
  end if;

  select * into v_snapshot
  from public.task_report_form_snapshots
  where id=p_snapshot_id and task_id=p_task_id;
  if not found then
    raise exception using errcode='22023', message='task_report_snapshot_missing';
  end if;
  if exists (
    select 1 from public.task_reports
    where task_id=p_task_id and report_form_snapshot_id=p_snapshot_id
      and status in ('submitted','approved')
  ) then
    raise exception using errcode='22023', message='report_form_already_submitted';
  end if;

  for v_key in select jsonb_object_keys(p_values) loop
    if not exists (
      select 1 from jsonb_array_elements(v_snapshot.schema) f(value)
      where f.value->>'key'=v_key
    ) then
      raise exception using errcode='22023', message='unknown_report_field:'||v_key;
    end if;
  end loop;

  for v_field in select value from jsonb_array_elements(v_snapshot.schema) loop
    v_key := coalesce(v_field->>'key','');
    v_raw := p_values->v_key;
    v_type := coalesce(v_field->>'type','');
    perform public.report_validate_field(v_field,v_raw,p_values,p_task_id);
    if v_type='signature' and jsonb_typeof(v_raw)='object'
       and jsonb_typeof(v_raw->'strokes')='array'
       and jsonb_array_length(v_raw->'strokes')>0 then
      v_sig_id := gen_random_uuid();
      v_clean := jsonb_set(v_clean,array[v_key],jsonb_build_object(
        'signature_attachment_id',v_sig_id,
        'acknowledged',coalesce(v_raw->'acknowledged','false'::jsonb),
        'signed_at',v_now
      ),true);
      v_sigs := v_sigs||jsonb_build_array(jsonb_build_object(
        'id',v_sig_id,'field_key',v_key,'strokes',v_raw->'strokes',
        'consent_text',coalesce(v_field->'config'->>'consent_text',''),
        'acknowledged',coalesce((v_raw->>'acknowledged')::boolean,false)
      ));
    elsif v_type='signature' then
      v_clean := v_clean-v_key;
    end if;
  end loop;

  insert into public.task_reports(
    task_id,submitted_by,status,values,submitted_at,report_form_snapshot_id,
    idempotency_key,organization_id
  ) values (
    p_task_id,auth.uid(),'submitted',v_clean,v_now,p_snapshot_id,v_idem,
    v_task.organization_id
  ) returning * into v_report;

  for v_sig in select value from jsonb_array_elements(v_sigs) loop
    insert into public.task_report_signature_attachments(
      id,task_id,report_id,report_form_snapshot_id,field_key,signed_by,
      consent_text,acknowledged,stroke_paths,signed_at
    ) values (
      (v_sig->>'id')::uuid,p_task_id,v_report.id,p_snapshot_id,
      v_sig->>'field_key',auth.uid(),v_sig->>'consent_text',
      (v_sig->>'acknowledged')::boolean,v_sig->'strokes',v_now
    );
  end loop;

  insert into public.task_activity_log(task_id,actor_id,action,details)
  values(p_task_id,auth.uid(),'report_submitted',jsonb_build_object(
    'report_id',v_report.id,'snapshot_id',p_snapshot_id
  ));
  if not exists (
    select 1 from public.task_report_form_snapshots s
    where s.task_id=p_task_id and s.is_required
      and not exists (
        select 1 from public.task_reports r
        where r.task_id=p_task_id and r.report_form_snapshot_id=s.id
          and r.status in ('submitted','approved')
      )
  ) then
    update public.tasks
    set status='report_submitted',report_submitted_at=v_now,updated_at=v_now
    where id=p_task_id;
  end if;
  return jsonb_build_object('report_id',v_report.id,'task_id',p_task_id,
    'snapshot_id',p_snapshot_id,'values',v_clean);
end;
$$;

create or replace function public.mobile_review_task_form_report(
  p_report_id uuid,
  p_decision text,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_report public.task_reports%rowtype;
  v_task public.tasks%rowtype;
begin
  select * into v_report
  from public.task_reports where id=p_report_id for update;
  if not found then
    raise exception using errcode='P0002', message='report_not_found';
  end if;
  select * into v_task
  from public.tasks where id=v_report.task_id for update;

  if (v_task.report_flow <> 'multi_form'
      and (v_report.report_form_snapshot_id is null
           or v_task.report_form_snapshot_id is distinct from v_report.report_form_snapshot_id))
     or not alshaari_private.has_permission(v_task.organization_id,'tasks.review',null::uuid)
     or v_task.assigned_to=auth.uid() then
    raise exception using errcode='42501', message='review_not_allowed';
  end if;
  if p_decision not in ('approved','returned') or v_report.status <> 'submitted' then
    raise exception using errcode='22023', message='invalid_report_review';
  end if;

  update public.task_reports
  set status=p_decision,
      reviewed_by=auth.uid(),
      reviewed_at=now(),
      review_action=case when p_decision='approved'
        then 'approved'::public.review_action
        else 'returned_for_revision'::public.review_action end,
      review_note=nullif(trim(p_note), '')
  where id=p_report_id
  returning * into v_report;

  insert into public.task_activity_log(task_id,actor_id,action,details)
  values(v_task.id,auth.uid(),'report_'||p_decision,jsonb_build_object(
    'report_id',p_report_id,'snapshot_id',v_report.report_form_snapshot_id,'note',p_note
  ));

  if p_decision='returned' then
    update public.tasks set status='needs_revision',updated_at=now()
    where id=v_task.id;
  elsif not exists (
    select 1 from public.task_report_form_snapshots s
    where s.task_id=v_task.id and s.is_required
      and not exists (
        select 1 from public.task_reports r
        where r.task_id=v_task.id and r.report_form_snapshot_id=s.id
          and r.status='approved'
      )
  ) and not exists (
    select 1 from public.task_reports r
    join public.task_report_form_snapshots s on s.id=r.report_form_snapshot_id
    where r.task_id=v_task.id and not s.is_required and r.status='submitted'
  ) then
    update public.tasks
    set status='completed_approved',approved_at=now(),updated_at=now()
    where id=v_task.id;
  end if;

  return jsonb_build_object('report_id',v_report.id,'status',v_report.status,
    'task_id',v_task.id);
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
    on m.id=ra.membership_id and m.organization_id=ra.organization_id
  where m.user_id=v_user_id and m.is_active
    and ra.role_code in ('owner','admin_followup')
  order by case when ra.role_code='owner' then 0 else 1 end
  limit 1;
  if v_role is null then
    raise exception using errcode='42501', message='permission_denied';
  end if;
  if p_decision not in ('approved','rejected') then
    raise exception using errcode='22023', message='invalid_review_decision';
  end if;

  select * into v_task from public.tasks
  where id=p_task_id and deleted_at is null for update;
  if not found or v_task.assigned_to=v_user_id then
    raise exception using errcode='P0002', message='task_not_found';
  end if;

  select exists (
    select 1 from public.task_reports r
    where r.task_id=v_task.id and r.status='submitted'
  ) into v_has_report;
  if v_task.report_required = true then
    if v_task.status <> 'report_submitted' or not v_has_report then
      raise exception using errcode='P0002', message='task_report_not_found';
    end if;
    select * into v_report from public.task_reports
    where task_id=v_task.id and status='submitted'
    order by submitted_at desc limit 1 for update;
  elsif v_task.status <> 'report_submitted' then
    raise exception using errcode='P0002', message='task_not_submitted';
  end if;

  v_next := case when p_decision='approved'
    then 'completed_approved' else 'needs_revision' end;
  if v_has_report then
    update public.task_reports
    set status=case when p_decision='approved' then 'approved' else 'returned' end,
        reviewed_by=v_user_id,
        reviewed_at=now(),
        review_action=case when p_decision='approved'
          then 'approved'::public.review_action
          else 'returned_for_revision'::public.review_action end,
        review_note=nullif(trim(p_note),''),
        updated_at=now()
    where id=v_report.id;
  end if;

  insert into public.task_activity_log(task_id,actor_id,action,details)
  values(v_task.id,v_user_id,p_decision,jsonb_build_object(
    'note',nullif(trim(p_note),''),
    'report_reviewed',v_has_report,
    'report_required',v_task.report_required
  ));
  update public.tasks
  set status=v_next,
      approved_at=case when v_next='completed_approved' then now() else null end,
      updated_at=now()
  where id=v_task.id;
  return v_task.id;
end;
$$;

revoke all on function public.get_visible_task_details(uuid) from public, anon;
grant execute on function public.get_visible_task_details(uuid) to authenticated;
comment on function public.get_visible_task_details(uuid) is
  'Returns one authorized task details payload, including attached report snapshots for legacy and multi-form tasks.';

commit;
