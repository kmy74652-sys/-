BEGIN;

-- Exclude consolidated report task records from operational task lists only.
-- Keep their rows, report payloads, and task_report_collections links untouched;
-- source_task_id rows intentionally remain visible as ordinary tasks.
CREATE OR REPLACE FUNCTION public.list_visible_tasks(
  p_organization_id uuid DEFAULT NULL,
  p_status text DEFAULT NULL,
  p_assigned_to uuid DEFAULT NULL,
  p_limit integer DEFAULT 500,
  p_offset integer DEFAULT 0
)
RETURNS TABLE (
  id uuid,
  organization_id uuid,
  title text,
  description text,
  branch_id uuid,
  due_at timestamptz,
  first_missed_due_at timestamptz,
  rollover_count integer,
  last_rollover_at timestamptz,
  priority text,
  status text,
  report_required boolean,
  report_form_snapshot_id uuid,
  assigned_to uuid,
  assigned_at timestamptz,
  received_at timestamptz,
  opened_at timestamptz,
  created_at timestamptz,
  updated_at timestamptz,
  report_id uuid,
  report_status text,
  report_submitted_at timestamptz,
  report_reviewed_at timestamptz,
  report_review_note text
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_limit integer := least(greatest(coalesce(p_limit, 500), 1), 500);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION USING errcode = '28000', message = 'not_authenticated';
  END IF;

  RETURN QUERY
  SELECT t.id, t.organization_id, t.title, t.description, t.branch_id,
    t.due_at, t.first_missed_due_at, t.rollover_count, t.last_rollover_at,
    t.priority::text, t.status::text, t.report_required,
    t.report_form_snapshot_id, t.assigned_to, t.assigned_at, t.received_at,
    t.opened_at, t.created_at, t.updated_at, latest_report.id,
    latest_report.status::text, latest_report.submitted_at,
    latest_report.reviewed_at, latest_report.review_note
  FROM public.tasks t
  LEFT JOIN LATERAL (
    SELECT r.id, r.status, r.submitted_at, r.reviewed_at, r.review_note
    FROM public.task_reports r
    WHERE r.task_id = t.id
    ORDER BY r.submitted_at DESC NULLS LAST, r.created_at DESC, r.id DESC
    LIMIT 1
  ) latest_report ON true
  WHERE t.deleted_at IS NULL
    AND NOT EXISTS (
      SELECT 1
      FROM public.task_report_collections c
      WHERE c.report_task_id = t.id
    )
    AND coalesce(t.title, '') NOT LIKE 'التقرير الموحد لمهام%'
    AND coalesce(t.description, '') NOT LIKE '%تقرير واحد موحد يغطي جميع مهام الجدول للموظف.%'
    AND (p_organization_id IS NULL OR t.organization_id = p_organization_id)
    AND (p_assigned_to IS NULL OR t.assigned_to = p_assigned_to)
    AND (
      p_status IS NULL OR p_status = '' OR t.status::text = p_status
      OR (p_status = 'pending' AND t.status::text IN ('new', 'received'))
      OR (p_status = 'in_progress' AND t.status::text = 'on_hold')
      OR (p_status = 'submitted' AND t.status::text = 'report_submitted')
      OR (p_status = 'approved' AND t.status::text IN ('completed', 'completed_approved'))
      OR (p_status = 'rejected' AND t.status::text IN ('needs_revision', 'returned'))
      OR (p_status = 'late' AND t.rollover_count > 0
          AND t.status::text NOT IN ('completed_approved', 'report_submitted', 'needs_revision'))
    )
    AND (
      t.assigned_to = v_user OR t.created_by = v_user
      OR public.has_org_permission(t.organization_id, 'tasks.read_all', NULL::uuid)
      OR public.has_org_permission(t.organization_id, 'tasks.read', NULL::uuid)
      OR public.has_org_permission(t.organization_id, 'tasks.review', NULL::uuid)
      OR public.has_org_permission(t.organization_id, 'tasks.manage', NULL::uuid)
    )
  ORDER BY t.due_at NULLS LAST, t.updated_at DESC, t.id DESC
  LIMIT v_limit OFFSET v_offset;
END;
$$;

-- CREATE OR REPLACE preserves existing grants; assert the intended access policy.
REVOKE ALL ON FUNCTION public.list_visible_tasks(uuid, text, uuid, integer, integer)
  FROM public, anon;
GRANT EXECUTE ON FUNCTION public.list_visible_tasks(uuid, text, uuid, integer, integer)
  TO authenticated;

COMMIT;
