begin;

-- A task snapshot is the immutable report contract delivered to an employee.
-- Deleting its source template must never delete the snapshot, reports, or drafts.
-- Reject deletion of any template that is still referenced by historical data;
-- only unused designer templates may be removed.
create or replace function public.admin_delete_report_template(
  p_organization_id uuid,
  p_template_id uuid
) returns uuid
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_version_ids uuid[];
begin
  if not public.management_role_allowed(p_organization_id) then
    raise exception using errcode = '42501', message = 'management_role_required';
  end if;

  if not exists (
    select 1
    from public.report_form_templates
    where id = p_template_id
      and organization_id = p_organization_id
  ) then
    raise exception using errcode = 'P0002', message = 'report_template_not_found';
  end if;

  if exists (
    select 1 from public.task_report_form_snapshots
    where template_id = p_template_id
  ) then
    raise exception using errcode = '23503', message = 'report_template_has_snapshots';
  end if;
  if exists (
    select 1 from public.report_submissions
    where form_id = p_template_id
  ) then
    raise exception using errcode = '23503', message = 'report_template_has_submissions';
  end if;
  if exists (
    select 1 from public.employee_dynamic_reports
    where template_id = p_template_id
  ) then
    raise exception using errcode = '23503', message = 'report_template_has_dynamic_reports';
  end if;

  select coalesce(array_agg(id), '{}'::uuid[])
  into v_version_ids
  from public.report_form_versions
  where template_id = p_template_id;

  -- This relation is absent in some production schema generations.
  -- Clear only its current-configuration links when it exists; never delete
  -- immutable task snapshots or employee report data here.
  if to_regclass('public.task_template_report_forms') is not null
     and cardinality(v_version_ids) > 0 then
    execute 'delete from public.task_template_report_forms where version_id = any($1)'
      using v_version_ids;
  end if;

  delete from public.report_form_versions
  where template_id = p_template_id;

  delete from public.report_form_templates
  where id = p_template_id
    and organization_id = p_organization_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'report_template_not_found';
  end if;

  return p_template_id;
end;
$$;

revoke all on function public.admin_delete_report_template(uuid, uuid)
  from public, anon;
grant execute on function public.admin_delete_report_template(uuid, uuid)
  to authenticated;

commit;
