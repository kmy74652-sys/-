BEGIN;

-- Creating a task with an approved report template is already authorized by
-- tasks.manage in create_task_with_report_form. Do not require the separate
-- report designer permission when the same transaction publishes the immutable
-- snapshot for that newly-created task.
CREATE OR REPLACE FUNCTION public.publish_task_report_form(
  p_task_id uuid,
  p_template_id uuid,
  p_version_id uuid,
  p_report_required boolean
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_task public.tasks%rowtype;
  v_template public.report_form_templates%rowtype;
  v_version public.report_form_versions%rowtype;
  v_snapshot uuid;
  v_schema jsonb;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION USING errcode='28000', message='not_authenticated';
  END IF;

  SELECT * INTO v_task
  FROM public.tasks
  WHERE id=p_task_id AND deleted_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING errcode='P0002', message='task_not_found';
  END IF;

  IF NOT public.has_org_permission(v_task.organization_id, 'tasks.manage', NULL::uuid)
     AND NOT public.report_designer_allowed_for_org(v_task.organization_id) THEN
    RAISE EXCEPTION USING errcode='42501', message='permission_denied';
  END IF;

  IF v_task.report_form_snapshot_id IS NOT NULL
     OR EXISTS (
       SELECT 1 FROM public.task_report_form_snapshots s
       WHERE s.task_id=v_task.id
     ) THEN
    RAISE EXCEPTION USING errcode='22023', message='report_form_snapshot_immutable';
  END IF;

  SELECT * INTO v_template
  FROM public.report_form_templates
  WHERE id=p_template_id
    AND organization_id=v_task.organization_id
    AND is_active;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING errcode='P0002', message='report_form_template_not_found';
  END IF;

  SELECT * INTO v_version
  FROM public.report_form_versions
  WHERE id=p_version_id AND template_id=p_template_id
  FOR SHARE;
  IF NOT FOUND
     OR v_version.status <> 'published'
     OR v_version.approved_by IS NULL
     OR v_version.approved_at IS NULL THEN
    RAISE EXCEPTION USING errcode='22023', message='report_form_version_requires_approval';
  END IF;

  IF v_task.position_code IS NULL THEN
    RAISE EXCEPTION USING errcode='22023', message='task_role_missing';
  END IF;
  IF v_task.position_code <> v_template.role_code THEN
    RAISE EXCEPTION USING errcode='22023', message='report_template_role_mismatch';
  END IF;

  SELECT coalesce(
    jsonb_agg(
      jsonb_build_object(
        'key',f.field_key,
        'label',f.label,
        'description',f.description,
        'type',f.field_type,
        'required',f.is_required,
        'repeatable',f.repeatable,
        'options',f.options,
        'validation',f.validation,
        'config',f.config
      ) ORDER BY f.sort_order
    ),
    '[]'::jsonb
  ) INTO v_schema
  FROM public.report_form_version_fields f
  WHERE f.version_id=p_version_id;
  IF jsonb_array_length(v_schema)=0 THEN
    RAISE EXCEPTION USING errcode='22023', message='report_form_fields_required';
  END IF;

  INSERT INTO public.task_report_form_snapshots(
    task_id,template_id,version_id,report_required,schema,published_by
  ) VALUES (
    v_task.id,v_template.id,v_version.id,
    coalesce(p_report_required,v_version.report_required),v_schema,v_user
  ) RETURNING id INTO v_snapshot;

  UPDATE public.tasks
  SET report_required=coalesce(p_report_required,v_version.report_required),
      report_form_snapshot_id=v_snapshot,
      updated_at=now()
  WHERE id=v_task.id;

  INSERT INTO public.task_activity_log(task_id,actor_id,action,details)
  VALUES (
    v_task.id,v_user,'report_form_published',
    jsonb_build_object('snapshot_id',v_snapshot,'version_id',v_version.id)
  );
  RETURN v_snapshot;
END;
$$;

COMMIT;
