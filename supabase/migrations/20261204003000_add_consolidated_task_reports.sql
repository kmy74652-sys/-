BEGIN;

CREATE TABLE IF NOT EXISTS public.task_report_collections (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  report_task_id uuid NOT NULL REFERENCES public.tasks(id) ON DELETE CASCADE,
  source_task_id uuid NOT NULL REFERENCES public.tasks(id) ON DELETE CASCADE,
  created_by uuid NOT NULL REFERENCES auth.users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (report_task_id, source_task_id)
);

CREATE INDEX IF NOT EXISTS task_report_collections_source_idx
  ON public.task_report_collections(source_task_id);
CREATE INDEX IF NOT EXISTS task_report_collections_report_task_idx
  ON public.task_report_collections(report_task_id);

ALTER TABLE public.task_report_collections ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS task_report_collections_read ON public.task_report_collections;
CREATE POLICY task_report_collections_read
  ON public.task_report_collections FOR SELECT TO authenticated
  USING (
    public.has_org_permission(organization_id, 'tasks.manage', NULL::uuid)
    OR EXISTS (
      SELECT 1 FROM public.tasks t
      WHERE t.id = report_task_id AND t.assigned_to = auth.uid()
    )
  );

REVOKE ALL ON public.task_report_collections FROM public, anon, authenticated;
GRANT SELECT ON public.task_report_collections TO authenticated;

CREATE OR REPLACE FUNCTION public.create_consolidated_task_report(
  p_organization_id uuid,
  p_title text,
  p_description text,
  p_due_at timestamptz,
  p_priority text,
  p_branch_id uuid,
  p_role_code text,
  p_assigned_to uuid,
  p_report_template_id uuid,
  p_report_version_id uuid,
  p_source_task_ids uuid[]
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_report_task_id uuid;
  v_source_count integer;
  v_distinct_count integer;
BEGIN
  IF v_user IS NULL OR NOT public.has_org_permission(p_organization_id, 'tasks.manage', NULL::uuid) THEN
    RAISE EXCEPTION USING errcode='42501', message='permission_denied';
  END IF;
  IF p_source_task_ids IS NULL OR cardinality(p_source_task_ids) = 0 THEN
    RAISE EXCEPTION USING errcode='22023', message='consolidated_report_tasks_required';
  END IF;
  SELECT count(*), count(DISTINCT task_id)
    INTO v_source_count, v_distinct_count
  FROM unnest(p_source_task_ids) AS task_id;
  IF v_source_count <> v_distinct_count THEN
    RAISE EXCEPTION USING errcode='22023', message='consolidated_report_duplicate_tasks';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.organization_memberships m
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
  IF EXISTS (
    SELECT 1
    FROM public.task_report_collections c
    JOIN unnest(p_source_task_ids) AS ids(task_id) ON ids.task_id=c.source_task_id
    WHERE c.organization_id=p_organization_id
  ) THEN
    RAISE EXCEPTION USING errcode='22023', message='consolidated_report_task_already_grouped';
  END IF;
  IF EXISTS (
    SELECT 1
    FROM public.task_reports r
    JOIN unnest(p_source_task_ids) AS ids(task_id) ON ids.task_id=r.task_id
  ) THEN
    RAISE EXCEPTION USING errcode='22023', message='consolidated_report_task_has_report';
  END IF;

  SELECT public.create_task_with_report_form(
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
  )->>'id' INTO v_report_task_id;
  v_report_task_id := v_report_task_id::uuid;

  INSERT INTO public.task_report_collections(
    organization_id, report_task_id, source_task_id, created_by
  )
  SELECT p_organization_id, v_report_task_id, ids.task_id, v_user
  FROM unnest(p_source_task_ids) AS ids(task_id);

  -- The source tasks keep their history and immutable snapshots, but the
  -- employee must complete only the new consolidated report.
  UPDATE public.tasks
  SET report_required=false,
      report_flow='legacy',
      updated_at=now()
  WHERE id = ANY(p_source_task_ids)
    AND organization_id=p_organization_id;

  RETURN v_report_task_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_consolidated_task_report(uuid,text,text,timestamptz,text,uuid,text,uuid,uuid,uuid,uuid[]) FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_consolidated_task_report(uuid,text,text,timestamptz,text,uuid,text,uuid,uuid,uuid,uuid[]) TO authenticated;

COMMIT;
