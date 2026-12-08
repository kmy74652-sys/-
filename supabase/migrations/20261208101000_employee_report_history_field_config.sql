begin;

-- Return the versioned table-column configuration for reports. This allows the
-- employee history UI/PDF to display the original column labels, without ever
-- applying a later template revision to an older report.
create or replace function public.mobile_list_my_report_history(
  p_limit integer default 50,
  p_offset integer default 0
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_user uuid := auth.uid();
  v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 100);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_result jsonb;
begin
  if v_user is null then
    raise exception using errcode = '28000', message = 'not_authenticated';
  end if;

  with report_rows as (
    select
      r.id::text as id,
      'dynamic'::text as source,
      t.title::text as title,
      r.report_date,
      r.status::text as status,
      public.strip_report_attachment_payload(r.values) as answers,
      r.review_note,
      r.submitted_at,
      r.reviewed_at,
      null::timestamptz as approved_at,
      b.name::text as branch_name,
      r.created_at,
      (r.version_id is not null) as field_schema_exact,
      coalesce((
        select jsonb_agg(
          jsonb_build_object(
            'key', f.field_key,
            'label', f.label,
            'type', f.field_type,
            'config', f.config
          ) order by f.sort_order, f.id
        )
        from public.report_form_version_fields f
        where f.version_id = r.version_id
      ), '[]'::jsonb) as fields
    from public.employee_dynamic_reports r
    left join public.report_form_templates t on t.id = r.template_id
    left join public.branches b on b.id = r.branch_id
    where r.employee_user_id = v_user
      and r.status <> 'draft'

    union all

    -- Legacy submissions have no version_id; don't attach a current schema.
    select
      r.id::text as id,
      'submission'::text as source,
      t.title::text as title,
      r.report_date,
      r.status::text as status,
      public.strip_report_attachment_payload(r.answers) as answers,
      r.review_note,
      r.submitted_at,
      r.reviewed_at,
      r.approved_at,
      r.branch_name::text as branch_name,
      r.created_at,
      false as field_schema_exact,
      '[]'::jsonb as fields
    from public.report_submissions r
    left join public.report_form_templates t on t.id = r.form_id
    where r.employee_id = v_user
      and r.status <> 'draft'

    union all

    select
      r.id::text as id,
      'role'::text as source,
      r.report_title::text as title,
      r.report_date,
      r.status::text as status,
      public.strip_report_attachment_payload(r.values) as answers,
      r.review_note,
      r.submitted_at,
      r.reviewed_at,
      null::timestamptz as approved_at,
      b.name::text as branch_name,
      r.created_at,
      false as field_schema_exact,
      '[]'::jsonb as fields
    from public.employee_role_reports r
    left join public.branches b on b.id = r.branch_id
    where r.employee_user_id = v_user
      and r.status <> 'draft'
  )
  select jsonb_build_object(
    'total_count', (select count(*) from report_rows),
    'approved_count', (select count(*) from report_rows where status = 'approved'),
    'reports', coalesce((
      select jsonb_agg(page.report_item order by page.sent_at desc nulls last, page.created_at desc, page.id desc)
      from (
        select
          jsonb_build_object(
            'id', r.id,
            'source', r.source,
            'title', coalesce(nullif(r.title, ''), 'تقرير'),
            'report_date', r.report_date,
            'status', r.status,
            'answers', coalesce(r.answers, '{}'::jsonb),
            'fields', coalesce(r.fields, '[]'::jsonb),
            'field_schema_exact', r.field_schema_exact,
            'review_note', r.review_note,
            'submitted_at', r.submitted_at,
            'reviewed_at', r.reviewed_at,
            'approved_at', r.approved_at,
            'branch_name', r.branch_name
          ) as report_item,
          coalesce(r.submitted_at, r.reviewed_at, r.approved_at, r.created_at) as sent_at,
          r.created_at,
          r.id
        from report_rows r
        order by coalesce(r.submitted_at, r.reviewed_at, r.approved_at, r.created_at) desc nulls last,
                 r.created_at desc,
                 r.id desc
        limit v_limit offset v_offset
      ) page
    ), '[]'::jsonb)
  ) into v_result;

  return v_result;
end;
$$;

commit;
