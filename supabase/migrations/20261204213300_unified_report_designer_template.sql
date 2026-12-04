BEGIN;

CREATE OR REPLACE FUNCTION public.create_unified_table_group_report(
  p_idempotency_key text,
  p_organization_id uuid,
  p_title text,
  p_description text,
  p_due_at timestamptz,
  p_priority text,
  p_branch_id uuid,
  p_role_code text,
  p_assigned_to uuid,
  p_source_task_ids uuid[],
  p_report_template_id uuid,
  p_report_version_id uuid,
  p_report_schema jsonb
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_result jsonb;
  v_report_task_id uuid;
  v_source_count integer;
  v_distinct_count integer;
  v_existing_group_count integer;
  v_existing_report_ids integer;
  v_existing_report_task_id uuid;
BEGIN
  IF v_user IS NULL
     OR NOT public.has_org_permission(p_organization_id, 'tasks.manage', NULL::uuid) THEN
    RAISE EXCEPTION USING errcode='42501', message='permission_denied';
  END IF;
  IF p_idempotency_key IS NULL
     OR length(trim(p_idempotency_key)) = 0
     OR length(trim(p_idempotency_key)) > 200 THEN
    RAISE EXCEPTION USING errcode='22023', message='invalid_task_idempotency_key';
  END IF;
  PERFORM pg_advisory_xact_lock(
    hashtextextended(p_organization_id::text || ':' || trim(p_idempotency_key), 0)
  );
  IF p_source_task_ids IS NULL OR cardinality(p_source_task_ids) = 0 THEN
    RAISE EXCEPTION USING errcode='22023', message='consolidated_report_tasks_required';
  END IF;
  SELECT count(*), count(DISTINCT ids.task_id)
    INTO v_source_count, v_distinct_count
  FROM unnest(p_source_task_ids) AS ids(task_id);
  IF v_source_count <> v_distinct_count THEN
    RAISE EXCEPTION USING errcode='22023', message='consolidated_report_duplicate_tasks';
  END IF;
  IF NOT EXISTS (
    SELECT 1
    FROM public.organization_memberships m
    JOIN public.role_assignments ra
      ON ra.organization_id=m.organization_id AND ra.membership_id=m.id
    WHERE m.organization_id=p_organization_id
      AND m.user_id=p_assigned_to
      AND m.is_active
      AND ra.role_code=p_role_code
      AND (p_branch_id IS NULL OR ra.branch_id=p_branch_id)
  ) THEN
    RAISE EXCEPTION USING errcode='22023', message='no_employee_for_role';
  END IF;
  IF EXISTS (
    SELECT 1
    FROM unnest(p_source_task_ids) AS ids(task_id)
    LEFT JOIN public.tasks t
      ON t.id=ids.task_id
     AND t.organization_id=p_organization_id
     AND t.deleted_at IS NULL
     AND t.assigned_to=p_assigned_to
    WHERE t.id IS NULL
  ) THEN
    RAISE EXCEPTION USING errcode='22023', message='consolidated_report_task_invalid';
  END IF;

  SELECT count(*), count(DISTINCT c.report_task_id),
         min(c.report_task_id::text)::uuid
    INTO v_existing_group_count, v_existing_report_ids, v_existing_report_task_id
  FROM public.task_report_collections c
  WHERE c.organization_id=p_organization_id
    AND c.source_task_id=ANY(p_source_task_ids);
  IF v_existing_group_count = cardinality(p_source_task_ids)
     AND v_existing_report_ids = 1 THEN
    RETURN v_existing_report_task_id;
  ELSIF v_existing_group_count > 0 THEN
    RAISE EXCEPTION USING errcode='22023', message='consolidated_report_partial_group_exists';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.task_reports r
    JOIN unnest(p_source_task_ids) AS ids(task_id) ON ids.task_id=r.task_id
  ) THEN
    RAISE EXCEPTION USING errcode='22023', message='consolidated_report_task_has_report';
  END IF;

  IF p_report_template_id IS NOT NULL THEN
    IF p_report_version_id IS NULL THEN
      RAISE EXCEPTION USING errcode='22023', message='report_form_version_required';
    END IF;
    v_result := public.create_task_with_report_form(
      p_organization_id,
      trim(coalesce(p_title, 'التقرير الموحد للمهام')),
      p_description,
      p_due_at,
      p_priority,
      p_branch_id,
      p_role_code,
      NULL::uuid,
      p_assigned_to,
      p_report_template_id,
      p_report_version_id,
      true
    );
  ELSE
    v_result := public.create_task_with_report_form(
      p_organization_id,
      trim(coalesce(p_title, 'التقرير الموحد للمهام')),
      p_description,
      p_due_at,
      p_priority,
      p_branch_id,
      p_role_code,
      NULL::uuid,
      p_assigned_to,
      NULL::uuid,
      NULL::uuid,
      true,
      trim(p_idempotency_key),
      p_report_schema
    );
  END IF;
  v_report_task_id := nullif(v_result->>'id', '')::uuid;
  IF v_report_task_id IS NULL THEN
    RAISE EXCEPTION USING errcode='22023', message='task_creation_missing_id';
  END IF;

  UPDATE public.tasks
  SET report_required=true,
      report_flow='multi_form',
      updated_at=now()
  WHERE id=v_report_task_id
    AND organization_id=p_organization_id;

  INSERT INTO public.task_report_collections(
    organization_id, report_task_id, source_task_id, created_by
  )
  SELECT p_organization_id, v_report_task_id, ids.task_id, v_user
  FROM unnest(p_source_task_ids) AS ids(task_id);

  UPDATE public.tasks
  SET report_required=false,
      report_flow='legacy',
      report_form_snapshot_id=NULL,
      updated_at=now()
  WHERE id=ANY(p_source_task_ids)
    AND organization_id=p_organization_id;

  RETURN v_report_task_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_unified_table_group_report(
  text,uuid,text,text,timestamptz,text,uuid,text,uuid,uuid[],uuid,uuid,jsonb
) FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_unified_table_group_report(
  text,uuid,text,text,timestamptz,text,uuid,text,uuid,uuid[],uuid,uuid,jsonb
) TO authenticated;

COMMIT;
