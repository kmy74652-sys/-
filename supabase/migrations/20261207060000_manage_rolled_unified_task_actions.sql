begin;

alter type public.task_status add value if not exists 'on_hold';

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

    update public.tasks
    set due_at = p_due_at,
        updated_at = now()
    where id = v_task.id and organization_id = v_task.organization_id;

    insert into public.task_activity_log (task_id, actor_id, action, details)
    values (
      v_task.id,
      auth.uid(),
      'unified_task_due_moved_now',
      jsonb_build_object(
        'previous_due_at', v_task.due_at,
        'new_due_at', p_due_at,
        'rollover_count', v_task.rollover_count,
        'task_id_preserved', true,
        'issuance_record_created', false
      )
    );

    v_next_status := v_task.status::text;
    v_next_priority := v_task.priority::text;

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

    update public.tasks
    set status = v_next_status::public.task_status,
        updated_at = now()
    where id = v_task.id and organization_id = v_task.organization_id;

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

    update public.tasks
    set status = v_next_status::public.task_status,
        updated_at = now()
    where id = v_task.id and organization_id = v_task.organization_id;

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

comment on function public.admin_manage_rolled_unified_task(uuid, uuid, text, timestamptz, text)
is 'Updates or pauses an existing rolled unified task in place; never creates a task row or approved-cycle issuance record.';

commit;
