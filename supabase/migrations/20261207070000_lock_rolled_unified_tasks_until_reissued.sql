begin;

-- The internal rollover bypass now permits status changes, but only while a
-- trusted SECURITY DEFINER workflow has explicitly enabled this transaction flag.
do $$
declare
  v_guard_definition text;
begin
  select pg_get_functiondef(p.oid)
  into v_guard_definition
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'alshaari_private'
    and p.proname = 'guard_task_executor_update'
  limit 1;

  if v_guard_definition is null then
    raise exception 'Task executor update guard was not found';
  end if;

  v_guard_definition := regexp_replace(
    v_guard_definition,
    $pattern$ARRAY\['due_at', 'first_missed_due_at', 'last_rollover_at', 'rollover_count'\]$pattern$,
    $replacement$ARRAY['due_at', 'first_missed_due_at', 'last_rollover_at', 'rollover_count', 'status']$replacement$
  );

  if position(
    'ARRAY[''due_at'', ''first_missed_due_at'', ''last_rollover_at'', ''rollover_count'', ''status'']'
    in v_guard_definition
  ) = 0 then
    raise exception 'Task executor guard was not extended to permit internal status changes';
  end if;
  execute v_guard_definition;
end;
$$;

-- A missed unified task remains blocked as late even though its deadline is
-- rolled forward. Preserve manual on-hold status and move only the same row.
create or replace function public.rollover_overdue_unified_tasks()
returns integer
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_task public.tasks%rowtype;
  v_timezone text;
  v_local_due timestamp without time zone;
  v_rollover_date date;
  v_target_date date;
  v_new_due_at timestamptz;
  v_rollover_id uuid;
  v_count integer := 0;
begin
  for v_task in
    select t.*
    from public.tasks t
    where t.deleted_at is null
      and t.idempotency_key like 'unified:%'
      and t.due_at is not null
      and t.due_at <= now()
      and t.status::text not in (
        'completed', 'completed_approved', 'report_submitted', 'cancelled'
      )
    order by t.due_at, t.id
    for update of t skip locked
  loop
    v_timezone := coalesce(
      nullif((select o.timezone from public.organizations o where o.id = v_task.organization_id), ''),
      'Asia/Aden'
    );
    v_rollover_date := (now() at time zone v_timezone)::date;
    v_local_due := timezone(v_timezone, v_task.due_at);
    v_target_date := greatest(v_rollover_date, v_local_due::date + 1);
    v_new_due_at := make_timestamptz(
      extract(year from v_target_date)::integer,
      extract(month from v_target_date)::integer,
      extract(day from v_target_date)::integer,
      extract(hour from v_local_due)::integer,
      extract(minute from v_local_due)::integer,
      extract(second from v_local_due)::double precision,
      v_timezone
    );

    if v_new_due_at <= v_task.due_at then
      continue;
    end if;

    insert into public.unified_task_rollovers (
      organization_id, task_id, source_idempotency_key,
      rollover_date, from_due_at, to_due_at
    ) values (
      v_task.organization_id, v_task.id, v_task.idempotency_key,
      v_rollover_date, v_task.due_at, v_new_due_at
    )
    on conflict (task_id, rollover_date) do nothing
    returning id into v_rollover_id;

    if v_rollover_id is null then
      continue;
    end if;

    perform set_config('alshaari.approved_cycle_rollover', 'on', true);
    update public.tasks
    set first_missed_due_at = coalesce(first_missed_due_at, due_at),
        last_rollover_at = now(),
        rollover_count = rollover_count + 1,
        due_at = v_new_due_at,
        status = case
          when status::text in ('new', 'received', 'in_progress', 'needs_revision', 'late')
            then 'late'::public.task_status
          else status
        end,
        updated_at = now()
    where id = v_task.id;
    perform set_config('alshaari.approved_cycle_rollover', 'off', true);

    insert into public.task_activity_log (task_id, actor_id, action, details)
    values (
      v_task.id,
      null,
      'unified_task_rolled_over',
      jsonb_build_object(
        'source_idempotency_key', v_task.idempotency_key,
        'rollover_date', v_rollover_date,
        'from_due_at', v_task.due_at,
        'to_due_at', v_new_due_at,
        'rollover_count', v_task.rollover_count + 1,
        'previous_status', v_task.status::text,
        'new_status', case
          when v_task.status::text in ('new', 'received', 'in_progress', 'needs_revision', 'late')
            then 'late'
          else v_task.status::text
        end,
        'task_id_preserved', true,
        'issuance_record_created', false
      )
    );

    if v_task.assigned_to is not null then
      insert into public.notifications (
        organization_id, recipient_user_id, task_id, title, body, severity
      ) values (
        v_task.organization_id,
        v_task.assigned_to,
        v_task.id,
        'تم ترحيل المهمة المتأخرة',
        'تم نقل موعد المهمة نفسها إلى ' || to_char(v_target_date, 'DD/MM/YYYY') ||
          ' دون إنشاء نسخة جديدة. تنتظر المهمة إعادة إصدار الإدارة قبل التنفيذ.',
        'warning'
      );
    end if;

    v_count := v_count + 1;
  end loop;

  return v_count;
end;
$$;

-- Apply the corrected state to the 19 already-rolled open rows. Keep task IDs,
-- idempotency keys, due dates, and rollover counts intact; write only activity.
do $$
declare
  v_task public.tasks%rowtype;
begin
  perform set_config('alshaari.approved_cycle_rollover', 'on', true);
  for v_task in
    select t.*
    from public.tasks t
    where t.deleted_at is null
      and t.idempotency_key like 'unified:%'
      and t.rollover_count > 0
      and t.status::text in ('new', 'received', 'in_progress', 'needs_revision')
    order by t.id
    for update of t
  loop
    update public.tasks
    set status = 'late'::public.task_status,
        updated_at = now()
    where id = v_task.id;

    insert into public.task_activity_log (task_id, actor_id, action, details)
    values (
      v_task.id,
      null,
      'unified_task_rollover_execution_locked',
      jsonb_build_object(
        'previous_status', v_task.status::text,
        'new_status', 'late',
        'rollover_count', v_task.rollover_count,
        'task_id_preserved', true,
        'issuance_record_created', false,
        'reason', 'awaiting_admin_reissue'
      )
    );
  end loop;
  perform set_config('alshaari.approved_cycle_rollover', 'off', true);
end;
$$;

-- Reissue opens the same rolled task for the employee by setting status to new.
-- It does not add a task row or issuance row. Pause/resume status changes also
-- use the same narrowly scoped trigger bypass after management authorization.
create or replace function public.admin_manage_rolled_unified_task(
  p_organization_id uuid,
  p_task_id uuid,
  p_action text,
  p_due_at timestamptz default null,
  p_priority text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_task public.tasks%rowtype;
  v_previous_status text;
  v_next_status text;
  v_next_priority text;
begin
  if not coalesce(public.management_role_allowed(p_organization_id), false) then
    raise exception using errcode = '42501', message = 'management_role_required';
  end if;

  select * into v_task
  from public.tasks t
  where t.id = p_task_id
    and t.organization_id = p_organization_id
    and t.deleted_at is null
    and t.idempotency_key like 'unified:%'
    and t.rollover_count > 0
  for update;

  if not found then
    raise exception using errcode = 'P0002', message = 'rolled_unified_task_not_found';
  end if;

  if p_action = 'issue_now' then
    if p_due_at is null then
      raise exception using errcode = '22023', message = 'due_at_required';
    end if;
    if v_task.status::text = 'on_hold' then
      raise exception using errcode = '22023', message = 'task_is_paused';
    end if;
    if v_task.status::text in ('report_submitted', 'completed_approved', 'cancelled') then
      raise exception using errcode = '22023', message = 'task_cannot_be_reissued';
    end if;

    v_next_status := case
      when v_task.status::text = 'late' then 'new'
      else v_task.status::text
    end;
    v_next_priority := v_task.priority::text;

    perform set_config('alshaari.approved_cycle_rollover', 'on', true);
    update public.tasks
    set due_at = p_due_at,
        status = v_next_status::public.task_status,
        updated_at = now()
    where id = v_task.id and organization_id = v_task.organization_id;
    perform set_config('alshaari.approved_cycle_rollover', 'off', true);

    insert into public.task_activity_log (task_id, actor_id, action, details)
    values (
      v_task.id,
      auth.uid(),
      'unified_task_due_moved_now',
      jsonb_build_object(
        'previous_due_at', v_task.due_at,
        'new_due_at', p_due_at,
        'previous_status', v_task.status::text,
        'new_status', v_next_status,
        'rollover_count', v_task.rollover_count,
        'task_id_preserved', true,
        'issuance_record_created', false
      )
    );

  elsif p_action = 'customize' then
    if p_due_at is null then
      raise exception using errcode = '22023', message = 'due_at_required';
    end if;
    if p_priority is not null
       and p_priority not in ('low', 'normal', 'high', 'urgent') then
      raise exception using errcode = '22023', message = 'invalid_task_priority';
    end if;

    update public.tasks
    set due_at = p_due_at,
        priority = coalesce(nullif(trim(p_priority), '')::public.task_priority, priority),
        updated_at = now()
    where id = v_task.id and organization_id = v_task.organization_id;

    insert into public.task_activity_log (task_id, actor_id, action, details)
    values (
      v_task.id,
      auth.uid(),
      'unified_task_customized',
      jsonb_build_object(
        'previous_due_at', v_task.due_at,
        'new_due_at', p_due_at,
        'previous_priority', v_task.priority::text,
        'new_priority', coalesce(nullif(trim(p_priority), ''), v_task.priority::text),
        'rollover_count', v_task.rollover_count,
        'task_id_preserved', true,
        'issuance_record_created', false
      )
    );

    v_next_status := v_task.status::text;
    v_next_priority := coalesce(nullif(trim(p_priority), ''), v_task.priority::text);

  elsif p_action = 'pause' then
    if v_task.status::text = 'on_hold' then
      return jsonb_build_object(
        'task_id', v_task.id,
        'action', p_action,
        'status', v_task.status::text,
        'due_at', v_task.due_at,
        'priority', v_task.priority::text,
        'rollover_count', v_task.rollover_count
      );
    end if;
    if v_task.status::text in ('report_submitted', 'completed_approved', 'cancelled') then
      raise exception using errcode = '22023', message = 'task_cannot_be_paused';
    end if;

    v_previous_status := v_task.status::text;
    v_next_status := 'on_hold';
    v_next_priority := v_task.priority::text;

    insert into public.task_activity_log (task_id, actor_id, action, details)
    values (
      v_task.id,
      auth.uid(),
      'unified_task_paused',
      jsonb_build_object(
        'previous_status', v_previous_status,
        'new_status', v_next_status,
        'rollover_count', v_task.rollover_count,
        'task_id_preserved', true,
        'issuance_record_created', false
      )
    );

    perform set_config('alshaari.approved_cycle_rollover', 'on', true);
    update public.tasks
    set status = v_next_status::public.task_status,
        updated_at = now()
    where id = v_task.id and organization_id = v_task.organization_id;
    perform set_config('alshaari.approved_cycle_rollover', 'off', true);

  elsif p_action = 'resume' then
    if v_task.status::text <> 'on_hold' then
      return jsonb_build_object(
        'task_id', v_task.id,
        'action', p_action,
        'status', v_task.status::text,
        'due_at', v_task.due_at,
        'priority', v_task.priority::text,
        'rollover_count', v_task.rollover_count
      );
    end if;

    select l.details ->> 'previous_status'
    into v_previous_status
    from public.task_activity_log l
    where l.task_id = v_task.id
      and l.action = 'unified_task_paused'
    order by l.created_at desc, l.id desc
    limit 1;

    if coalesce(v_previous_status, '') not in ('new', 'received', 'in_progress', 'late', 'needs_revision') then
      v_previous_status := 'in_progress';
    end if;
    v_next_status := v_previous_status;
    v_next_priority := v_task.priority::text;

    insert into public.task_activity_log (task_id, actor_id, action, details)
    values (
      v_task.id,
      auth.uid(),
      'unified_task_resumed',
      jsonb_build_object(
        'previous_status', 'on_hold',
        'new_status', v_next_status,
        'rollover_count', v_task.rollover_count,
        'task_id_preserved', true,
        'issuance_record_created', false
      )
    );

    perform set_config('alshaari.approved_cycle_rollover', 'on', true);
    update public.tasks
    set status = v_next_status::public.task_status,
        updated_at = now()
    where id = v_task.id and organization_id = v_task.organization_id;
    perform set_config('alshaari.approved_cycle_rollover', 'off', true);

  else
    raise exception using errcode = '22023', message = 'invalid_rolled_unified_task_action';
  end if;

  return jsonb_build_object(
    'task_id', v_task.id,
    'action', p_action,
    'status', v_next_status,
    'due_at', coalesce(p_due_at, v_task.due_at),
    'priority', v_next_priority,
    'rollover_count', v_task.rollover_count
  );
end;
$$;

revoke all on function public.admin_manage_rolled_unified_task(uuid, uuid, text, timestamptz, text)
from public, anon;
grant execute on function public.admin_manage_rolled_unified_task(uuid, uuid, text, timestamptz, text)
to authenticated;

-- Keep report submission blocked even for clients that bypass the Flutter UI.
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
  v_task public.tasks%rowtype;
  v_user uuid := auth.uid();
  v_result uuid;
begin
  if v_user is null then
    raise exception using errcode = '28000', message = 'not_authenticated';
  end if;

  select * into v_task
  from public.tasks
  where id = p_task_id and deleted_at is null;

  if not found or v_task.assigned_to <> v_user then
    raise exception using errcode = 'P0002', message = 'task_not_found';
  end if;

  if v_task.idempotency_key like 'unified:%'
     and v_task.rollover_count > 0
     and v_task.status::text = 'late' then
    raise exception using errcode = '22023', message = 'task_waiting_for_admin_reissue';
  end if;
  if v_task.idempotency_key like 'unified:%'
     and v_task.rollover_count > 0
     and v_task.status::text = 'on_hold' then
    raise exception using errcode = '22023', message = 'task_paused_by_admin';
  end if;

  if v_task.report_required = false and v_task.report_form_snapshot_id is null then
    v_result := public.mobile_record_task_update(p_task_id, 'submitted', null);
    return jsonb_build_object(
      'task_id', v_result,
      'report_required', false,
      'report_created', false
    );
  end if;

  return public.mobile_submit_task_report_validated(p_task_id, p_values, p_idempotency_key);
end;
$$;

-- A rolled task in late state cannot be started, received, or submitted by its
-- assignee. Management must reissue it first (which changes it to new).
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

  if v_task.idempotency_key like 'unified:%'
     and v_task.rollover_count > 0
     and v_task.status::text = 'late' then
    raise exception using errcode='22023', message='task_waiting_for_admin_reissue';
  end if;
  if v_task.idempotency_key like 'unified:%'
     and v_task.rollover_count > 0
     and v_task.status::text = 'on_hold' then
    raise exception using errcode='22023', message='task_paused_by_admin';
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

revoke all on function public.mobile_record_task_update(uuid, text, text)
from public, anon;
grant execute on function public.mobile_record_task_update(uuid, text, text)
to authenticated;

commit;
