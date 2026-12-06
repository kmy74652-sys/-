BEGIN;

CREATE OR REPLACE FUNCTION public.customize_approved_task_cycle_next_issue(
  p_cycle_id uuid,
  p_title text,
  p_description text,
  p_expected_result text,
  p_priority text,
  p_task_instructions text,
  p_report_template_id uuid DEFAULT NULL,
  p_report_version_id uuid DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_cycle public.approved_task_cycles%ROWTYPE;
  v_template public.report_form_templates%ROWTYPE;
  v_version public.report_form_versions%ROWTYPE;
  v_schema jsonb;
  v_new_snapshot jsonb;
  v_new_snapshots jsonb;
BEGIN
  SELECT * INTO v_cycle
  FROM public.approved_task_cycles
  WHERE id = p_cycle_id AND active
  FOR UPDATE;

  IF NOT FOUND OR NOT public.has_org_permission(v_cycle.organization_id, 'tasks.review', NULL::uuid) THEN
    RAISE EXCEPTION USING errcode = '42501', message = 'cycle_management_not_allowed';
  END IF;

  IF (p_report_template_id IS NULL) <> (p_report_version_id IS NULL) THEN
    RAISE EXCEPTION USING errcode = '22023', message = 'report_form_template_and_version_required';
  END IF;

  PERFORM public.update_approved_task_cycle_next_issue(
    p_cycle_id, p_title, p_description, p_expected_result, p_priority, p_task_instructions
  );

  IF p_report_template_id IS NOT NULL THEN
    SELECT * INTO v_template
    FROM public.report_form_templates
    WHERE id = p_report_template_id
      AND organization_id = v_cycle.organization_id
      AND is_active;
    IF NOT FOUND THEN
      RAISE EXCEPTION USING errcode = '22023', message = 'report_form_template_not_found';
    END IF;

    SELECT * INTO v_version
    FROM public.report_form_versions
    WHERE id = p_report_version_id
      AND template_id = p_report_template_id
      AND status = 'published'
      AND approved_by IS NOT NULL
      AND approved_at IS NOT NULL;
    IF NOT FOUND THEN
      RAISE EXCEPTION USING errcode = '22023', message = 'report_form_version_requires_approval';
    END IF;

    IF v_cycle.position_code IS NOT NULL AND v_template.role_code <> v_cycle.position_code THEN
      RAISE EXCEPTION USING errcode = '22023', message = 'report_template_role_mismatch';
    END IF;

    SELECT coalesce(
      jsonb_agg(
        jsonb_build_object(
          'key', f.field_key,
          'label', f.label,
          'type', f.field_type,
          'required', f.is_required,
          'repeatable', f.repeatable,
          'validation', f.validation,
          'options', f.options,
          'config', f.config
        ) ORDER BY f.sort_order, f.field_key
      ),
      '[]'::jsonb
    )
    INTO v_schema
    FROM public.report_form_version_fields f
    WHERE f.version_id = p_report_version_id;

    IF jsonb_array_length(v_schema) = 0 THEN
      RAISE EXCEPTION USING errcode = '22023', message = 'report_form_fields_required';
    END IF;

    v_new_snapshot := jsonb_build_object(
      'source_order', '0',
      'template_id', p_report_template_id,
      'version_id', p_report_version_id,
      'report_required', v_cycle.report_required,
      'schema', v_schema,
      'title', v_template.title,
      'sort_order', 0,
      'is_required', v_cycle.report_required
    );

    IF jsonb_array_length(v_cycle.report_snapshots) = 0 THEN
      v_new_snapshots := jsonb_build_array(v_new_snapshot);
    ELSE
      SELECT jsonb_agg(
        CASE WHEN item.ordinality = 1 THEN v_new_snapshot ELSE item.value END
        ORDER BY item.ordinality
      )
      INTO v_new_snapshots
      FROM jsonb_array_elements(v_cycle.report_snapshots) WITH ORDINALITY AS item(value, ordinality);
    END IF;

    UPDATE public.approved_task_cycles
    SET report_snapshots = v_new_snapshots,
        updated_at = now()
    WHERE id = p_cycle_id;
  END IF;

  RETURN jsonb_build_object(
    'id', p_cycle_id,
    'report_template_id', p_report_template_id,
    'report_version_id', p_report_version_id,
    'report_snapshot_updated', p_report_template_id IS NOT NULL
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.list_approved_task_cycles()
RETURNS SETOF jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
BEGIN
  RETURN QUERY
  SELECT jsonb_build_object(
    'id', c.id,
    'organization_id', c.organization_id,
    'source_task_id', c.source_task_id,
    'source_report_id', c.source_report_id,
    'employee_user_id', c.employee_user_id,
    'employee_name', coalesce(m.display_name, 'موظف'),
    'branch_id', c.branch_id,
    'branch_name', coalesce(b.name, 'كل الفروع'),
    'position_code', c.position_code,
    'title', c.title,
    'description', c.description,
    'expected_result', c.expected_result,
    'priority', c.priority,
    'task_instructions', c.task_instructions,
    'report_required', c.report_required,
    'report_flow', c.report_flow,
    'report_snapshots', c.report_snapshots,
    'active', c.active,
    'approved_at', c.approved_at,
    'next_issue_date', c.next_issue_date,
    'last_issued_date', c.last_issued_date,
    'issued_count', (SELECT count(*) FROM public.approved_task_cycle_issues i WHERE i.cycle_id = c.id),
    'next_issue_overrides', c.next_issue_overrides,
    'next_issue_title', coalesce(nullif(c.next_issue_overrides->>'title', ''), c.title),
    'next_issue_description', coalesce(nullif(c.next_issue_overrides->>'description', ''), c.description),
    'next_issue_expected_result', coalesce(nullif(c.next_issue_overrides->>'expected_result', ''), c.expected_result),
    'next_issue_priority', coalesce(nullif(c.next_issue_overrides->>'priority', ''), c.priority::text),
    'next_issue_instructions', coalesce(nullif(c.next_issue_overrides->>'task_instructions', ''), c.task_instructions),
    'has_next_issue_override', c.next_issue_overrides <> '{}'::jsonb
  )
  FROM public.approved_task_cycles c
  LEFT JOIN public.organization_memberships m
    ON m.organization_id = c.organization_id AND m.user_id = c.employee_user_id
  LEFT JOIN public.branches b ON b.id = c.branch_id
  WHERE public.has_org_permission(c.organization_id, 'tasks.review', NULL::uuid)
  ORDER BY c.active DESC, c.next_issue_date, c.approved_at DESC;
END;
$$;

REVOKE ALL ON FUNCTION public.customize_approved_task_cycle_next_issue(uuid, text, text, text, text, text, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customize_approved_task_cycle_next_issue(uuid, text, text, text, text, text, uuid, uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.list_approved_task_cycles() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_approved_task_cycles() TO authenticated;

COMMIT;
