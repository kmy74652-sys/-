begin;

-- تقارير النماذج الديناميكية تحتاج مرحلتي مراجعة واعتماد مثل report_submissions.
alter table public.employee_dynamic_reports
  drop constraint if exists employee_dynamic_reports_status_check;

alter table public.employee_dynamic_reports
  add constraint employee_dynamic_reports_status_check
  check (status in ('draft','submitted','reviewed','approved','returned'));

-- PostgreSQL cannot replace a function while changing its return type.
drop function if exists public.review_employee_dynamic_report(uuid, text, text);

create or replace function public.review_employee_dynamic_report(
  p_report_id uuid,
  p_decision text,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, alshaari_private
as $$
declare
  v_report public.employee_dynamic_reports%rowtype;
  v_can_review boolean;
  v_can_approve boolean;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_status text;
begin
  if auth.uid() is null then
    raise exception using errcode = '28000', message = 'not_authenticated';
  end if;

  select * into v_report
  from public.employee_dynamic_reports
  where id = p_report_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'dynamic_report_not_found';
  end if;

  v_can_review := alshaari_private.has_permission(v_report.organization_id, 'report_submissions.review', v_report.branch_id)
                  or alshaari_private.has_permission(v_report.organization_id, 'reports.read_all', v_report.branch_id)
                  or alshaari_private.has_permission(v_report.organization_id, 'tasks.review', v_report.branch_id);
  v_can_approve := alshaari_private.has_permission(v_report.organization_id, 'report_submissions.approve', v_report.branch_id)
                   or alshaari_private.has_permission(v_report.organization_id, 'reports.read_all', v_report.branch_id);

  if p_decision not in ('reviewed','approved','returned') then
    raise exception using errcode = '22023', message = 'invalid_dynamic_report_decision';
  end if;
  if p_decision = 'reviewed' and (v_report.status <> 'submitted' or not v_can_review) then
    raise exception using errcode = '42501', message = 'dynamic_report_review_not_allowed';
  end if;
  if p_decision = 'approved' and (v_report.status <> 'reviewed' or not v_can_approve) then
    raise exception using errcode = '42501', message = 'dynamic_report_approval_not_allowed';
  end if;
  if p_decision = 'returned' and (v_report.status not in ('submitted','reviewed') or not (v_can_review or v_can_approve)) then
    raise exception using errcode = '42501', message = 'dynamic_report_return_not_allowed';
  end if;
  if p_decision = 'returned' and v_note is null then
    raise exception using errcode = '22023', message = 'return_note_required';
  end if;

  v_status := p_decision;
  update public.employee_dynamic_reports
  set status = v_status,
      review_note = v_note,
      reviewed_at = now(),
      updated_at = now()
  where id = p_report_id
  returning * into v_report;

  return jsonb_build_object(
    'id', v_report.id,
    'status', v_report.status,
    'reviewed_at', v_report.reviewed_at
  );
end;
$$;

revoke all on function public.review_employee_dynamic_report(uuid,text,text) from public, anon, authenticated;
grant execute on function public.review_employee_dynamic_report(uuid,text,text) to authenticated;

commit;
