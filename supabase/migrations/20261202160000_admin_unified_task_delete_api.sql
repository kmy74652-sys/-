begin;

-- Unified-task administrative delete boundary. It intentionally delegates to
-- the existing soft-delete RPC so legacy callers and audit semantics remain
-- unchanged while preventing accidental deletion of unrelated tasks.
create or replace function public.admin_delete_unified_task(
  p_organization_id uuid,
  p_task_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_task public.tasks%rowtype;
begin
  if not public.management_role_allowed(p_organization_id) then
    raise exception using errcode = '42501', message = 'management_role_required';
  end if;

  select * into v_task
  from public.tasks
  where id = p_task_id
    and organization_id = p_organization_id
    and deleted_at is null;

  if not found then
    raise exception using errcode = 'P0002', message = 'task_not_found';
  end if;

  if not (
    v_task.title like 'الجدول الموحد -%'
    or coalesce(v_task.description, '') like '%الجدول الموحد الرسمي:%'
  ) then
    raise exception using errcode = '22023', message = 'not_unified_task';
  end if;

  return public.admin_delete_task(p_organization_id, p_task_id);
end;
$$;

revoke all on function public.admin_delete_unified_task(uuid, uuid) from public, anon;
grant execute on function public.admin_delete_unified_task(uuid, uuid) to authenticated;
comment on function public.admin_delete_unified_task(uuid, uuid) is
  'Soft-deletes a unified task through the existing audited administrative delete path.';

commit;
