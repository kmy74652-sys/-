BEGIN;

CREATE OR REPLACE FUNCTION public.mobile_list_my_report_history(
  p_limit integer DEFAULT 50,
  p_offset integer DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, auth
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 100);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_result jsonb;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION USING errcode = '28000', message = 'not_authenticated';
  END IF;

  WITH independent_rows AS (
    SELECT
      r.id::text AS id,
      'dynamic'::text AS source,
      t.title::text AS title,
      r.report_date,
      r.status::text AS status,
      public.strip_report_attachment_payload(r.values) AS answers,
      r.review_note,
      r.submitted_at,
      r.reviewed_at,
      NULL::timestamptz AS approved_at,
      b.name::text AS branch_name,
      r.created_at,
      (r.version_id IS NOT NULL) AS field_schema_exact,
      coalesce((
        SELECT jsonb_agg(jsonb_build_object(
          'key', f.field_key,
          'label', f.label,
          'type', f.field_type,
          'config', f.config
        ) ORDER BY f.sort_order, f.id)
        FROM public.report_form_version_fields f
        WHERE f.version_id = r.version_id
      ), '[]'::jsonb) AS fields
    FROM public.employee_dynamic_reports r
    LEFT JOIN public.report_form_templates t ON t.id = r.template_id
    LEFT JOIN public.branches b ON b.id = r.branch_id
    WHERE r.employee_user_id = v_user AND r.status <> 'draft'

    UNION ALL

    SELECT
      r.id::text AS id,
      'submission'::text AS source,
      t.title::text AS title,
      r.report_date,
      r.status::text AS status,
      public.strip_report_attachment_payload(r.answers) AS answers,
      r.review_note,
      r.submitted_at,
      r.reviewed_at,
      r.approved_at,
      r.branch_name::text AS branch_name,
      r.created_at,
      false AS field_schema_exact,
      '[]'::jsonb AS fields
    FROM public.report_submissions r
    LEFT JOIN public.report_form_templates t ON t.id = r.form_id
    WHERE r.employee_id = v_user AND r.status <> 'draft'

    UNION ALL

    SELECT
      r.id::text AS id,
      'role'::text AS source,
      r.report_title::text AS title,
      r.report_date,
      r.status::text AS status,
      public.strip_report_attachment_payload(r.values) AS answers,
      r.review_note,
      r.submitted_at,
      r.reviewed_at,
      NULL::timestamptz AS approved_at,
      b.name::text AS branch_name,
      r.created_at,
      false AS field_schema_exact,
      '[]'::jsonb AS fields
    FROM public.employee_role_reports r
    LEFT JOIN public.branches b ON b.id = r.branch_id
    WHERE r.employee_user_id = v_user AND r.status <> 'draft'
  ),
  -- All task-linked reports for the authenticated employee form one card,
  -- even when the reports use different immutable template versions.
  task_groups AS (
    SELECT
      ('task-group:' || r.submitted_by::text) AS id,
      'task_group'::text AS source,
      'تقارير المهام'::text AS title,
      max((coalesce(r.submitted_at, r.created_at) AT TIME ZONE 'Asia/Aden')::date) AS report_date,
      CASE
        WHEN bool_and(r.status = 'approved') THEN 'approved'
        WHEN bool_or(r.status = 'returned') THEN 'returned'
        WHEN bool_or(r.status = 'reviewed') THEN 'reviewed'
        ELSE 'submitted'
      END::text AS status,
      '{}'::jsonb AS answers,
      NULL::text AS review_note,
      max(r.submitted_at) AS submitted_at,
      max(r.reviewed_at) AS reviewed_at,
      NULL::timestamptz AS approved_at,
      NULL::text AS branch_name,
      max(r.created_at) AS created_at,
      true AS field_schema_exact,
      '[]'::jsonb AS fields,
      jsonb_agg(jsonb_build_object(
        'id', r.id::text,
        'source', 'task',
        'title', coalesce(nullif(s.title, ''), 'تقرير المهمة'),
        'report_date', (coalesce(r.submitted_at, r.created_at) AT TIME ZONE 'Asia/Aden')::date,
        'status', r.status,
        'answers', coalesce(public.strip_report_attachment_payload(r.values), '{}'::jsonb),
        'fields', coalesce(s.schema, '[]'::jsonb),
        'field_schema_exact', (s.id IS NOT NULL),
        'review_note', r.review_note,
        'submitted_at', r.submitted_at,
        'reviewed_at', r.reviewed_at,
        'approved_at', NULL,
        'branch_name', NULL
      ) ORDER BY coalesce(r.submitted_at, r.created_at) DESC, r.created_at DESC, r.id DESC) AS entries,
      count(*)::integer AS entry_count,
      count(*) FILTER (WHERE r.status = 'approved')::integer AS approved_entry_count
    FROM public.task_reports r
    LEFT JOIN public.task_report_form_snapshots s
      ON s.id = r.report_form_snapshot_id AND s.task_id = r.task_id
    WHERE r.submitted_by = v_user AND r.status <> 'draft'
    GROUP BY r.submitted_by
  ),
  report_rows AS (
    SELECT
      i.id, i.source, coalesce(nullif(i.title, ''), 'تقرير')::text AS title,
      i.report_date, i.status, coalesce(i.answers, '{}'::jsonb) AS answers,
      i.review_note, i.submitted_at, i.reviewed_at, i.approved_at,
      i.branch_name, i.created_at, i.field_schema_exact, coalesce(i.fields, '[]'::jsonb) AS fields,
      NULL::jsonb AS entries, 1::integer AS entry_count,
      CASE WHEN i.status = 'approved' THEN 1 ELSE 0 END::integer AS approved_entry_count
    FROM independent_rows i

    UNION ALL

    SELECT
      g.id, g.source, g.title, g.report_date, g.status, g.answers,
      g.review_note, g.submitted_at, g.reviewed_at, g.approved_at,
      g.branch_name, g.created_at, g.field_schema_exact, g.fields,
      g.entries, g.entry_count, g.approved_entry_count
    FROM task_groups g
  )
  SELECT jsonb_build_object(
    'total_count', (SELECT count(*) FROM report_rows),
    'report_count',
      (SELECT count(*) FROM independent_rows) +
      (SELECT count(*) FROM public.task_reports r WHERE r.submitted_by = v_user AND r.status <> 'draft'),
    'approved_count',
      (SELECT count(*) FROM independent_rows WHERE status = 'approved') +
      (SELECT count(*) FROM public.task_reports r WHERE r.submitted_by = v_user AND r.status = 'approved'),
    'reports', coalesce((
      SELECT jsonb_agg(page.report_item ORDER BY page.sent_at DESC NULLS LAST, page.created_at DESC, page.id DESC)
      FROM (
        SELECT
          jsonb_build_object(
            'id', r.id,
            'source', r.source,
            'title', r.title,
            'report_date', r.report_date,
            'status', r.status,
            'answers', r.answers,
            'fields', r.fields,
            'field_schema_exact', r.field_schema_exact,
            'review_note', r.review_note,
            'submitted_at', r.submitted_at,
            'reviewed_at', r.reviewed_at,
            'approved_at', r.approved_at,
            'branch_name', r.branch_name,
            'entries', r.entries,
            'entry_count', r.entry_count,
            'approved_entry_count', r.approved_entry_count
          ) AS report_item,
          coalesce(r.submitted_at, r.reviewed_at, r.approved_at, r.created_at) AS sent_at,
          r.created_at,
          r.id
        FROM report_rows r
        ORDER BY coalesce(r.submitted_at, r.reviewed_at, r.approved_at, r.created_at) DESC NULLS LAST,
                 r.created_at DESC, r.id DESC
        LIMIT v_limit OFFSET v_offset
      ) page
    ), '[]'::jsonb)
  ) INTO v_result;

  RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.mobile_get_my_report_attachment(
  p_source text,
  p_report_id uuid,
  p_field_key text,
  p_index integer DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, auth
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_answers jsonb;
  v_value jsonb;
  v_item jsonb;
  v_index integer := coalesce(p_index, 0);
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION USING errcode = '28000', message = 'not_authenticated';
  END IF;
  IF p_report_id IS NULL OR nullif(btrim(coalesce(p_field_key, '')), '') IS NULL THEN
    RAISE EXCEPTION USING errcode = '22023', message = 'invalid_report_attachment_reference';
  END IF;
  IF v_index < 0 THEN
    RAISE EXCEPTION USING errcode = '22023', message = 'invalid_report_attachment_index';
  END IF;

  IF p_source = 'dynamic' THEN
    SELECT r.values INTO v_answers
    FROM public.employee_dynamic_reports r
    WHERE r.id = p_report_id AND r.employee_user_id = v_user AND r.status <> 'draft';
  ELSIF p_source = 'submission' THEN
    SELECT r.answers INTO v_answers
    FROM public.report_submissions r
    WHERE r.id = p_report_id AND r.employee_id = v_user AND r.status <> 'draft';
  ELSIF p_source = 'role' THEN
    SELECT r.values INTO v_answers
    FROM public.employee_role_reports r
    WHERE r.id = p_report_id AND r.employee_user_id = v_user AND r.status <> 'draft';
  ELSIF p_source = 'task' THEN
    SELECT r.values INTO v_answers
    FROM public.task_reports r
    WHERE r.id = p_report_id AND r.submitted_by = v_user AND r.status <> 'draft';
  ELSE
    RAISE EXCEPTION USING errcode = '22023', message = 'invalid_report_source';
  END IF;

  IF v_answers IS NULL THEN
    RAISE EXCEPTION USING errcode = 'P0002', message = 'report_not_found';
  END IF;
  v_value := v_answers -> p_field_key;
  IF jsonb_typeof(v_value) = 'array' THEN
    v_item := v_value -> v_index;
  ELSIF jsonb_typeof(v_value) = 'object' AND v_index = 0 THEN
    v_item := v_value;
  END IF;
  IF jsonb_typeof(v_item) <> 'object'
     OR NOT (v_item ? 'contentBase64' OR v_item ? 'content_base64' OR v_item ? 'url' OR v_item ? 'publicUrl' OR v_item ? 'public_url') THEN
    RAISE EXCEPTION USING errcode = 'P0002', message = 'report_attachment_not_found';
  END IF;
  RETURN v_item;
END;
$$;

REVOKE ALL ON FUNCTION public.mobile_list_my_report_history(integer, integer) FROM public, anon;
REVOKE ALL ON FUNCTION public.mobile_get_my_report_attachment(text, uuid, text, integer) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.mobile_list_my_report_history(integer, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mobile_get_my_report_attachment(text, uuid, text, integer) TO authenticated;

COMMIT;
