begin;

-- Unified-table dispatches are existing task rows identified by their stable
-- idempotency key. Keep that key and task UUID untouched; audit only the move.
create table if not exists public.unified_task_rollovers (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  task_id uuid not null references public.tasks(id) on delete cascade,
  source_idempotency_key text not null,
  rollover_date date not null,
  from_due_at timestamptz not null,
  to_due_at timestamptz not null,
  created_at timestamptz not null default now(),
  unique (task_id, rollover_date),
  check (to_due_at > from_due_at)
);

create index if not exists unified_task_rollovers_org_date_idx
  on public.unified_task_rollovers (organization_id, rollover_date desc);

create index if not exists tasks_unified_due_rollover_idx
  on public.tasks (organization_id, due_at)
  where idempotency_key like 'unified:%' and deleted_at is null;

alter table public.unified_task_rollovers enable row level security;
revoke all on public.unified_task_rollovers from public, anon, authenticated;
grant select on public.unified_task_rollovers to authenticated;
drop policy if exists unified_task_rollovers_management_read
  on public.unified_task_rollovers;
create policy unified_task_rollovers_management_read
  on public.unified_task_rollovers for select to authenticated
  using (public.has_org_permission(organization_id, 'tasks.review', null::uuid));

comment on table public.unified_task_rollovers is
  'Append-only audit of moving an overdue unified-table task forward without creating a task or issuance record.';
comment on column public.unified_task_rollovers.source_idempotency_key is
  'Snapshot of the unchanged unified dispatch key that identifies the original issuance.';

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
    -- Old missed dates catch up to today; a deadline already missed today moves
    -- to tomorrow. In both cases, keep the original local due time.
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

    -- A repeated scheduler call on the same local day is a no-op.
    if v_rollover_id is null then
      continue;
    end if;

    perform set_config('alshaari.approved_cycle_rollover', 'on', true);
    update public.tasks
    set first_missed_due_at = coalesce(first_missed_due_at, due_at),
        last_rollover_at = now(),
        rollover_count = rollover_count + 1,
        due_at = v_new_due_at,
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
        'rollover_count', v_task.rollover_count + 1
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
          ' دون إنشاء نسخة جديدة.',
        'warning'
      );
    end if;

    v_count := v_count + 1;
  end loop;

  return v_count;
end;
$$;

revoke all on function public.rollover_overdue_unified_tasks() from public, anon, authenticated;

-- Keep the existing daily cycle issuer intact, then roll only already-issued
-- unified tasks. This does not create unified task rows or cycle issue rows.
do $$
declare
  v_definition text;
begin
  v_definition := pg_get_functiondef(
    'public.issue_daily_approved_task_cycles()'::regprocedure
  );
  v_definition := regexp_replace(
    v_definition,
    $pattern$return v_count;[[:space:]]*end;$pattern$,
    $replacement$v_count := v_count + public.rollover_overdue_unified_tasks();
  return v_count;
end;$replacement$,
    'g'
  );
  if position('public.rollover_overdue_unified_tasks()' in v_definition) = 0 then
    raise exception 'The daily approved-task dispatcher was not extended for unified rollovers';
  end if;
  execute v_definition;
end;
$$;

-- Include overdue open tasks in the late filter immediately, not only after
-- they have received a rollover marker. Preserve review/submission workflow labels.
do $$
declare
  v_definition text;
begin
  v_definition := pg_get_functiondef(
    'public.list_visible_tasks(uuid,text,uuid,integer,integer)'::regprocedure
  );
  v_definition := regexp_replace(
    v_definition,
    $pattern$p_status = 'late' and t\.rollover_count > 0[[:space:]]+and t\.status::text not in \('completed_approved', 'report_submitted', 'needs_revision'\)$pattern$,
    $replacement$p_status = 'late' and (t.rollover_count > 0 or t.status::text = 'late' or (t.due_at is not null and t.due_at <= now()))
          and t.status::text not in ('completed_approved', 'report_submitted', 'needs_revision')$replacement$,
    'g'
  );
  if position('t.due_at is not null and t.due_at <= now()' in v_definition) = 0 then
    raise exception 'The visible task late filter was not extended';
  end if;
  execute v_definition;
end;
$$;

commit;
