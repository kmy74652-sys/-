BEGIN;

-- Expose only the group/report identifiers for tasks the caller can already
-- read. This lets the mobile ledger group recurring instances and consolidated
-- reports without granting direct access to the management-only cycle tables.
CREATE OR REPLACE FUNCTION public.list_visible_task_ledger_groups(
  p_task_ids uuid[]
)
RETURNS TABLE (
  task_id uuid,
  cycle_id uuid,
  original_task_id uuid,
  consolidated_report_task_id uuid
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, auth
AS $$
  WITH requested AS (
    SELECT DISTINCT ids.task_id
    FROM unnest(coalesce(p_task_ids, ARRAY[]::uuid[])) AS ids(task_id)
    WHERE ids.task_id IS NOT NULL
  ), visible AS (
    SELECT t.id
    FROM public.tasks t
    JOIN requested r ON r.task_id = t.id
    WHERE t.deleted_at IS NULL
      AND auth.uid() IS NOT NULL
      AND (
        t.assigned_to = auth.uid()
        OR t.created_by = auth.uid()
        OR public.has_org_permission(t.organization_id, 'tasks.read_all', NULL::uuid)
        OR public.has_org_permission(t.organization_id, 'tasks.read', NULL::uuid)
        OR public.has_org_permission(t.organization_id, 'tasks.review', NULL::uuid)
        OR public.has_org_permission(t.organization_id, 'tasks.manage', NULL::uuid)
      )
  ), cycle_links AS (
    SELECT v.id AS task_id, c.id AS cycle_id, c.source_task_id AS original_task_id
    FROM visible v
    JOIN public.approved_task_cycles c ON c.source_task_id = v.id AND c.active
    UNION
    SELECT v.id AS task_id, c.id AS cycle_id, c.source_task_id AS original_task_id
    FROM visible v
    JOIN public.approved_task_cycle_issues i ON i.issued_task_id = v.id
    JOIN public.approved_task_cycles c ON c.id = i.cycle_id
  ), report_links AS (
    SELECT DISTINCT ON (v.id) v.id AS task_id, c.report_task_id
    FROM visible v
    LEFT JOIN public.task_report_collections c ON c.source_task_id = v.id
    ORDER BY v.id, c.created_at DESC NULLS LAST, c.report_task_id
  )
  SELECT v.id, cl.cycle_id, cl.original_task_id, rl.report_task_id
  FROM visible v
  LEFT JOIN cycle_links cl ON cl.task_id = v.id
  LEFT JOIN report_links rl ON rl.task_id = v.id;
$$;

REVOKE ALL ON FUNCTION public.list_visible_task_ledger_groups(uuid[]) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.list_visible_task_ledger_groups(uuid[]) TO authenticated;

COMMENT ON FUNCTION public.list_visible_task_ledger_groups(uuid[])
IS 'Returns task-cycle and consolidated-report identifiers only for tasks visible to the authenticated caller.';

COMMIT;
