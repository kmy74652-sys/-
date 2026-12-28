begin;

-- UI-only availability per employee membership. This table does not alter role
-- permissions, task access, RLS on business data, or action authorization.
create table if not exists public.employee_screen_access (
  organization_id uuid not null references public.organizations(id) on delete cascade,
  membership_id uuid primary key references public.organization_memberships(id) on delete cascade,
  screen_access jsonb not null default '{}'::jsonb
    check (jsonb_typeof(screen_access) = 'object'),
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);

alter table public.employee_screen_access enable row level security;
revoke all on public.employee_screen_access from public, anon, authenticated;

create or replace function public.get_employee_screen_access(
  p_organization_id uuid,
  p_membership_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_target_id uuid;
  v_target_user_id uuid;
  v_requester_id uuid := auth.uid();
  v_access jsonb;
begin
  if v_requester_id is null then
    raise exception using errcode = '28000', message = 'not_authenticated';
  end if;

  if p_membership_id is null then
    select m.id, m.user_id
      into v_target_id, v_target_user_id
    from public.organization_memberships m
    where m.organization_id = p_organization_id
      and m.user_id = v_requester_id
      and m.is_active
    order by m.created_at
    limit 1;
  else
    select m.id, m.user_id
      into v_target_id, v_target_user_id
    from public.organization_memberships m
    where m.id = p_membership_id
      and m.organization_id = p_organization_id
      and m.is_active;
  end if;

  if v_target_id is null then
    raise exception using errcode = 'P0002', message = 'employee_membership_not_found';
  end if;

  if v_target_user_id is distinct from v_requester_id
     and not public.has_org_permission(p_organization_id, 'employees.manage', null::uuid) then
    raise exception using errcode = '42501', message = 'employee_screen_access_management_required';
  end if;

  select esa.screen_access
    into v_access
  from public.employee_screen_access esa
  where esa.organization_id = p_organization_id
    and esa.membership_id = v_target_id;

  return coalesce(v_access, '{}'::jsonb);
end;
$$;

create or replace function public.set_employee_screen_access(
  p_organization_id uuid,
  p_membership_id uuid,
  p_screen_access jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_valid_keys text[] := array[
    'screen.tasks', 'tasks.current', 'tasks.ledger', 'tasks.report_log',
    'tasks.approved_cycles', 'tasks.details', 'screen.task_management',
    'screen.task_creation', 'screen.reports', 'screen.independent_reports',
    'screen.performance', 'screen.report_designer', 'screen.hr',
    'screen.attachments', 'screen.campaign_calculator', 'screen.agreements',
    'screen.administration'
  ];
  v_key text;
  v_is_manager boolean;
  v_access jsonb;
begin
  if auth.uid() is null then
    raise exception using errcode = '28000', message = 'not_authenticated';
  end if;
  if not public.has_org_permission(p_organization_id, 'employees.manage', null::uuid) then
    raise exception using errcode = '42501', message = 'employee_screen_access_management_required';
  end if;
  if p_screen_access is null or jsonb_typeof(p_screen_access) <> 'object' then
    raise exception using errcode = '22023', message = 'invalid_employee_screen_access';
  end if;

  for v_key in select jsonb_object_keys(p_screen_access)
  loop
    if not (v_key = any(v_valid_keys))
       or jsonb_typeof(p_screen_access -> v_key) <> 'boolean' then
      raise exception using errcode = '22023', message = 'invalid_employee_screen_access_key_or_value';
    end if;
  end loop;

  if not exists (
    select 1
    from public.organization_memberships m
    where m.id = p_membership_id
      and m.organization_id = p_organization_id
      and m.is_active
  ) then
    raise exception using errcode = 'P0002', message = 'employee_membership_not_found';
  end if;

  select exists (
    select 1
    from public.role_assignments ra
    where ra.organization_id = p_organization_id
      and ra.membership_id = p_membership_id
      and (
        ra.role_code in ('owner', 'admin_followup')
        or exists (
          select 1
          from public.role_permissions rp
          where rp.role_code = ra.role_code
            and rp.permission_code = 'employees.manage'
        )
      )
  ) into v_is_manager;
  if v_is_manager then
    raise exception using errcode = '42501', message = 'management_account_screen_access_not_editable';
  end if;

  insert into public.employee_screen_access (
    organization_id, membership_id, screen_access, updated_by, updated_at
  ) values (
    p_organization_id, p_membership_id, p_screen_access, auth.uid(), now()
  )
  on conflict (membership_id) do update
    set organization_id = excluded.organization_id,
        screen_access = excluded.screen_access,
        updated_by = excluded.updated_by,
        updated_at = excluded.updated_at;

  select esa.screen_access into v_access
  from public.employee_screen_access esa
  where esa.organization_id = p_organization_id
    and esa.membership_id = p_membership_id;
  return v_access;
end;
$$;

revoke all on function public.get_employee_screen_access(uuid, uuid) from public, anon;
revoke all on function public.set_employee_screen_access(uuid, uuid, jsonb) from public, anon;
grant execute on function public.get_employee_screen_access(uuid, uuid) to authenticated;
grant execute on function public.set_employee_screen_access(uuid, uuid, jsonb) to authenticated;

commit;
