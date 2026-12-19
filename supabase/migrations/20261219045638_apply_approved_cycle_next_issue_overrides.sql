begin;

-- Apply the one-time next-issue customization when a new approved-cycle task is
-- actually issued. Existing task rows and rollover behavior are left untouched.
create or replace function public.issue_approved_task_cycle(
  p_cycle_id uuid,
  p_issue_date date
) returns uuid
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_cycle public.approved_task_cycles%rowtype;
  v_org public.organizations%rowtype;
  v_source public.tasks%rowtype;
  v_pending public.tasks%rowtype;
  v_task_id uuid;
  v_snapshot_id uuid;
  v_snapshot jsonb;
  v_local_due timestamp;
  v_due_at timestamptz;
  v_new_due_at timestamptz;
  v_rollover_date date;
  v_timezone text;
  v_creator uuid;
  v_idempotency text;
  v_rollover_id uuid;
  v_title text;
  v_description text;
  v_expected_result text;
  v_priority public.task_priority;
  v_task_instructions text;
begin
  select * into v_cycle
  from public.approved_task_cycles
  where id = p_cycle_id
  for update;
  if not found then return null; end if;

  select issued_task_id into v_task_id
  from public.approved_task_cycle_issues
  where cycle_id = p_cycle_id and issue_date = p_issue_date;
  if found then
    select * into v_pending
    from public.tasks
    where id = v_task_id
    for update;
    if not found
       or v_pending.deleted_at is not null
       or v_pending.status::text in ('completed_approved', 'report_submitted')
       or v_pending.due_at is null
       or v_pending.due_at > now() then
      return v_task_id;
    end if;
  else
    select t.* into v_pending
    from public.approved_task_cycle_issues i
    join public.tasks t on t.id = i.issued_task_id
    where i.cycle_id = p_cycle_id
      and i.issue_date < p_issue_date
      and t.deleted_at is null
      and not (
        t.status::text = 'completed_approved'
        or (
          t.status::text = 'report_submitted'
          and exists (
            select 1 from public.task_reports r
            where r.task_id = t.id and r.status = 'approved'
          )
        )
      )
    order by i.issue_date desc, i.created_at desc
    limit 1
    for update of t;

    if found then
      v_task_id := v_pending.id;
      if v_pending.status::text = 'report_submitted' then
        return null;
      end if;
      if v_pending.due_at is null or v_pending.due_at > now() then
        return null;
      end if;
    end if;
  end if;

  if v_task_id is not null then
    v_timezone := coalesce(
      nullif((select o.timezone from public.organizations o where o.id = v_cycle.organization_id), ''),
      'Asia/Aden'
    );
    v_rollover_date := greatest(p_issue_date, (now() at time zone v_timezone)::date, timezone(v_timezone, v_pending.due_at)::date + 1) - 1;
    v_local_due := timezone(v_timezone, v_pending.due_at);
    v_new_due_at := make_timestamptz(
      extract(year from (v_rollover_date + 1))::integer,
      extract(month from (v_rollover_date + 1))::integer,
      extract(day from (v_rollover_date + 1))::integer,
      extract(hour from v_local_due)::integer,
      extract(minute from v_local_due)::integer,
      extract(second from v_local_due)::double precision,
      v_timezone
    );

    insert into public.approved_task_cycle_rollovers (
      cycle_id, issued_task_id, rollover_date, from_due_at, to_due_at
    ) values (
      p_cycle_id, v_task_id, v_rollover_date, v_pending.due_at, v_new_due_at
    ) on conflict (issued_task_id, rollover_date) do nothing
    returning id into v_rollover_id;
    if v_rollover_id is null then return v_task_id; end if;

    perform set_config('alshaari.approved_cycle_rollover', 'on', true);
    update public.tasks
    set first_missed_due_at = coalesce(first_missed_due_at, due_at),
        last_rollover_at = now(),
        rollover_count = rollover_count + 1,
        due_at = v_new_due_at,
        updated_at = now()
    where id = v_task_id;
    perform set_config('alshaari.approved_cycle_rollover', 'off', true);

    insert into public.task_activity_log (task_id, actor_id, action, details)
    values (
      v_task_id, v_cycle.approved_by, 'approved_cycle_task_rolled_over',
      jsonb_build_object(
        'cycle_id', p_cycle_id,
        'rollover_date', v_rollover_date,
        'from_due_at', v_pending.due_at,
        'to_due_at', v_new_due_at,
        'rollover_count', v_pending.rollover_count + 1
      )
    );

    insert into public.notifications (
      organization_id, recipient_user_id, task_id, title, body, severity
    ) values (
      v_cycle.organization_id, v_cycle.employee_user_id, v_task_id,
      'تم ترحيل المهمة المتأخرة',
      'لم تُنجز المهمة في موعدها؛ تم تمديد استحقاق المهمة نفسها إلى ' ||
        to_char(v_rollover_date + 1, 'DD/MM/YYYY') || ' دون إنشاء نسخة جديدة.',
      'warning'
    );

    update public.approved_task_cycles
    set next_issue_date = v_rollover_date + 1,
        updated_at = now()
    where id = p_cycle_id;
    return v_task_id;
  end if;

  if not v_cycle.active then return null; end if;

  select * into v_org from public.organizations where id = v_cycle.organization_id;
  select * into v_source from public.tasks where id = v_cycle.source_task_id;
  v_creator := coalesce(v_cycle.approved_by, v_source.created_by);
  v_title := coalesce(nullif(v_cycle.next_issue_overrides->>'title', ''), v_cycle.title);
  v_description := coalesce(nullif(v_cycle.next_issue_overrides->>'description', ''), v_cycle.description);
  v_expected_result := coalesce(nullif(v_cycle.next_issue_overrides->>'expected_result', ''), v_cycle.expected_result);
  v_priority := coalesce(nullif(v_cycle.next_issue_overrides->>'priority', '')::public.task_priority, v_cycle.priority);
  v_task_instructions := coalesce(nullif(v_cycle.next_issue_overrides->>'task_instructions', ''), v_cycle.task_instructions);
  v_local_due := timezone(
    coalesce(nullif(v_org.timezone, ''), 'Asia/Aden'),
    coalesce(v_source.due_at, now())
  );
  v_due_at := make_timestamptz(
    extract(year from p_issue_date)::integer,
    extract(month from p_issue_date)::integer,
    extract(day from p_issue_date)::integer,
    extract(hour from v_local_due)::integer,
    extract(minute from v_local_due)::integer,
    extract(second from v_local_due)::double precision,
    coalesce(nullif(v_org.timezone, ''), 'Asia/Aden')
  );
  v_idempotency := 'approved-cycle:' || p_cycle_id::text || ':' || p_issue_date::text;

  insert into public.tasks (
    organization_id, branch_id, title, description, expected_result,
    priority, status, assigned_to, created_by, assigned_at, due_at,
    starts_at, task_instructions, report_required, position_code,
    report_flow, idempotency_key
  ) values (
    v_cycle.organization_id, v_cycle.branch_id, v_title,
    v_description, v_expected_result, v_priority,
    'new', v_cycle.employee_user_id, v_creator, now(), v_due_at,
    v_due_at, v_task_instructions, v_cycle.report_required,
    v_cycle.position_code, v_cycle.report_flow, v_idempotency
  ) returning id into v_task_id;

  for v_snapshot in select value from jsonb_array_elements(v_cycle.report_snapshots) loop
    insert into public.task_report_form_snapshots (
      task_id, template_id, version_id, report_required, schema,
      published_by, published_at, title, sort_order, is_required,
      organization_id
    ) values (
      v_task_id,
      nullif(v_snapshot->>'template_id', '')::uuid,
      nullif(v_snapshot->>'version_id', '')::uuid,
      coalesce((v_snapshot->>'report_required')::boolean, v_cycle.report_required),
      coalesce(v_snapshot->'schema', '[]'::jsonb), v_cycle.approved_by,
      now(), v_snapshot->>'title', coalesce((v_snapshot->>'sort_order')::integer, 0),
      coalesce((v_snapshot->>'is_required')::boolean, true), v_cycle.organization_id
    ) returning id into v_snapshot_id;
    if v_snapshot_id is not null and v_snapshot->>'source_order' = '0' then
      perform set_config('alshaari.approved_cycle_issue', 'on', true);
      update public.tasks set report_form_snapshot_id = v_snapshot_id where id = v_task_id;
      perform set_config('alshaari.approved_cycle_issue', 'off', true);
    end if;
  end loop;

  insert into public.approved_task_cycle_issues (cycle_id, issued_task_id, issue_date)
  values (p_cycle_id, v_task_id, p_issue_date);

  insert into public.task_activity_log (task_id, actor_id, action, details)
  values (
    v_task_id, v_cycle.approved_by, 'approved_cycle_task_issued',
    jsonb_build_object(
      'cycle_id', p_cycle_id,
      'issue_date', p_issue_date,
      'source_task_id', v_cycle.source_task_id,
      'source_report_id', v_cycle.source_report_id,
      'used_next_issue_overrides', v_cycle.next_issue_overrides <> '{}'::jsonb
    )
  );

  update public.approved_task_cycles
  set last_issued_date = p_issue_date,
      next_issue_date = p_issue_date + 1,
      next_issue_overrides = '{}'::jsonb,
      updated_at = now()
  where id = p_cycle_id;

  insert into public.notifications (
    organization_id, recipient_user_id, task_id, title, body, severity
  ) values (
    v_cycle.organization_id, v_cycle.employee_user_id, v_task_id,
    'مهمة معتمدة جديدة',
    'تم إصدار مهمة جديدة من المهمة والتقرير المعتمدين ليوم ' || to_char(p_issue_date, 'DD/MM/YYYY') || '.',
    'info'
  );
  return v_task_id;
end;
$$;

commit;
