begin;

-- Fix assignment of independent reports: submitted_at is NOT NULL and has a now() default.
-- Do not explicitly write NULL for draft assignments; preserve the existing timestamp on reuse.
create or replace function public.assign_independent_report_to_employee(
  p_organization_id uuid,
  p_template_id uuid,
  p_version_id uuid,
  p_employee_user_id uuid,
  p_report_date date,
  p_branch_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_user uuid := auth.uid();
  v_template public.report_form_templates%rowtype;
  v_version public.report_form_versions%rowtype;
  v_membership public.organization_memberships%rowtype;
  v_report_id uuid;
  v_status text;
begin
  if v_user is null then
    raise exception using errcode = '28000', message = 'not_authenticated';
  end if;

  if not public.report_designer_allowed_for_org(p_organization_id) then
    raise exception using errcode = '42501', message = 'permission_denied';
  end if;

  select * into v_template
  from public.report_form_templates
  where id = p_template_id
    and organization_id = p_organization_id
    and is_active;
  if not found then
    raise exception using errcode = 'P0002', message = 'report_form_template_not_found';
  end if;

  select * into v_version
  from public.report_form_versions
  where id = p_version_id
    and template_id = p_template_id
    and status = 'published'
    and approved_by is not null
    and approved_at is not null;
  if not found then
    raise exception using errcode = '22023', message = 'report_form_version_requires_approval';
  end if;

  if not exists (
    select 1
    from public.report_form_version_fields
    where version_id = p_version_id
  ) then
    raise exception using errcode = '22023', message = 'report_form_fields_required';
  end if;

  select * into v_membership
  from public.organization_memberships
  where organization_id = p_organization_id
    and user_id = p_employee_user_id
    and is_active;
  if not found then
    raise exception using errcode = '22023', message = 'employee_membership_not_found';
  end if;

  if p_branch_id is not null and not exists (
    select 1
    from public.branches
    where id = p_branch_id
      and organization_id = p_organization_id
      and is_active
  ) then
    raise exception using errcode = '22023', message = 'report_branch_not_found';
  end if;

  if not exists (
    select 1
    from public.role_assignments ra
    where ra.organization_id = p_organization_id
      and ra.membership_id = v_membership.id
      and ra.role_code = v_template.role_code
      and (p_branch_id is null or ra.branch_id = p_branch_id)
  ) then
    raise exception using errcode = '22023', message = 'employee_report_role_assignment_invalid';
  end if;

  select id, status into v_report_id, v_status
  from public.employee_dynamic_reports
  where template_id = p_template_id
    and version_id = p_version_id
    and employee_user_id = p_employee_user_id
    and report_date = p_report_date
  for update;

  if v_status in ('submitted', 'approved') then
    raise exception using errcode = '22023', message = 'dynamic_report_already_submitted';
  end if;

  if v_report_id is null then
    insert into public.employee_dynamic_reports (
      organization_id,
      template_id,
      version_id,
      employee_user_id,
      role_code,
      branch_id,
      report_date,
      status,
      values,
      review_note
    ) values (
      p_organization_id,
      p_template_id,
      p_version_id,
      p_employee_user_id,
      v_template.role_code,
      p_branch_id,
      p_report_date,
      'draft',
      '{}'::jsonb,
      null
    )
    returning id into v_report_id;
  else
    update public.employee_dynamic_reports
    set status = 'draft',
        review_note = null,
        updated_at = now(),
        branch_id = coalesce(p_branch_id, branch_id),
        reviewed_at = null,
        submitted_at = coalesce(submitted_at, now())
    where id = v_report_id;
  end if;

  return v_report_id;
end;
$$;

revoke all on function public.assign_independent_report_to_employee(uuid, uuid, uuid, uuid, date, uuid)
  from public, anon;
grant execute on function public.assign_independent_report_to_employee(uuid, uuid, uuid, uuid, date, uuid)
  to authenticated;

commit;
