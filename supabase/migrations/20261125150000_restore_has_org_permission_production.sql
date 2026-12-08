-- Restore the permission helper required by task RPCs.
-- Support both the production role_code model and the legacy Staging role_id model.
-- This changes no tables, role assignments, permissions, or RLS policies.
create or replace function public.has_org_permission(
  p_organization_id uuid,
  p_permission text,
  p_branch_id uuid default null
)
returns boolean
language plpgsql
stable
security definer
set search_path = public, auth
as $$
begin
  if auth.uid() is null then
    return false;
  end if;

  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public'
      and table_name = 'role_permissions'
      and column_name = 'role_code'
  ) then
    return exists (
      select 1
      from public.organization_memberships m
      join public.role_assignments ra
        on ra.organization_id = m.organization_id
       and ra.membership_id = m.id
      join public.role_permissions rp
        on rp.role_code = ra.role_code
       and rp.permission_code = p_permission
      where m.organization_id = p_organization_id
        and m.user_id = auth.uid()
        and m.is_active = true
        and (p_branch_id is null or ra.branch_id = p_branch_id)
    );
  end if;

  return exists (
    select 1
    from public.organization_memberships m
    join public.role_assignments ra
      on ra.organization_id = m.organization_id
     and ra.membership_id = m.id
    join public.roles r
      on r.code = ra.role_code
     and r.institution_id = m.organization_id
    join public.role_permissions rp
      on rp.role_id = r.id
     and rp.institution_id = r.institution_id
     and rp.permission_code = p_permission
    where m.organization_id = p_organization_id
      and m.user_id = auth.uid()
      and m.is_active = true
      and (p_branch_id is null or ra.branch_id = p_branch_id)
  );
end;
$$;

revoke all on function public.has_org_permission(uuid, text, uuid)
from public, anon, authenticated;
grant execute on function public.has_org_permission(uuid, text, uuid)
to authenticated;
