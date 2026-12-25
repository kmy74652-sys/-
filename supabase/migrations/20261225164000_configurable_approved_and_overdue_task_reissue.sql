BEGIN;

-- Keep the organization's selected daily issue time in the existing settings
-- JSON. The default remains 02:00 in the organization's timezone.
CREATE OR REPLACE FUNCTION public.save_automatic_task_reissue_time(
  p_organization_id uuid,
  p_time text
) RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, alshaari_private
AS $$
DECLARE
  v_time text := trim(coalesce(p_time, ''));
  v_settings jsonb;
BEGIN
  IF auth.uid() IS NULL
     OR NOT alshaari_private.has_permission(
       p_organization_id,
       'organizations.update',
       NULL::uuid
     ) THEN
    RAISE EXCEPTION USING
      errcode = '42501',
      message = 'automatic_task_reissue_time_permission_denied';
  END IF;

  IF v_time !~ '^([01][0-9]|2[0-3]):([0-5][0-9])$' THEN
    RAISE EXCEPTION USING
      errcode = '22023',
      message = 'automatic_task_reissue_time_invalid';
  END IF;

  SELECT coalesce(settings, '{}'::jsonb)
  INTO v_settings
  FROM public.organizations
  WHERE id = p_organization_id AND is_active
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION USING
      errcode = 'P0002',
      message = 'organization_not_found';
  END IF;

  UPDATE public.organizations
  SET settings = jsonb_set(
    v_settings,
    '{automatic_task_reissue_time}',
    to_jsonb(v_time),
    true
  )
  WHERE id = p_organization_id;

  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.save_automatic_task_reissue_time(uuid, text)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_automatic_task_reissue_time(uuid, text)
  TO authenticated;

-- Preserve the existing overdue-task reissue behavior, scoped to one
-- organization so each organization can use its own configured time.
CREATE OR REPLACE FUNCTION public.reissue_rolled_unified_tasks_for_organization(
  p_organization_id uuid
) RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_task public.tasks%ROWTYPE;
  v_count integer := 0;
BEGIN
  IF p_organization_id IS NULL THEN
    RETURN 0;
  END IF;

  FOR v_task IN
    SELECT t.*
    FROM public.tasks t
    WHERE t.organization_id = p_organization_id
      AND t.deleted_at IS NULL
      AND t.idempotency_key LIKE 'unified:%'
      AND t.rollover_count > 0
      AND t.status::text = 'late'
    ORDER BY t.assigned_to, t.due_at, t.id
    FOR UPDATE OF t SKIP LOCKED
  LOOP
    PERFORM set_config('alshaari.approved_cycle_rollover', 'on', true);
    UPDATE public.tasks
    SET due_at = v_task.due_at,
        status = 'new'::public.task_status,
        updated_at = now()
    WHERE id = v_task.id
      AND organization_id = p_organization_id;
    PERFORM set_config('alshaari.approved_cycle_rollover', 'off', true);

    INSERT INTO public.task_activity_log (task_id, actor_id, action, details)
    VALUES (
      v_task.id,
      NULL,
      'unified_task_auto_reissued',
      jsonb_build_object(
        'previous_due_at', v_task.due_at,
        'new_due_at', v_task.due_at,
        'previous_status', v_task.status::text,
        'new_status', 'new',
        'rollover_count', v_task.rollover_count,
        'task_id_preserved', true,
        'issuance_record_created', false,
        'reason', 'configured_daily_auto_reissue'
      )
    );

    v_count := v_count + 1;
  END LOOP;

  PERFORM set_config('alshaari.approved_cycle_rollover', 'off', true);
  RETURN v_count;
END;
$$;

REVOKE ALL ON FUNCTION public.reissue_rolled_unified_tasks_for_organization(uuid)
  FROM PUBLIC, anon, authenticated;

-- The minute-level cron checks each organization's local clock. A date
-- watermark guarantees both approved-cycle issuance and overdue-task reissue
-- run no more than once per organization per local day.
CREATE OR REPLACE FUNCTION public.issue_approved_cycles_and_reissue_late_tasks_at_configured_time()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_org record;
  v_timezone text;
  v_today date;
  v_cycle_id uuid;
  v_count integer := 0;
BEGIN
  FOR v_org IN
    SELECT o.id, o.timezone
    FROM public.organizations o
    WHERE o.is_active
      AND (now() AT TIME ZONE coalesce(nullif(o.timezone, ''), 'Asia/Aden'))::time >=
        CASE
          WHEN (o.settings ->> 'automatic_task_reissue_time') ~ '^([01][0-9]|2[0-3]):([0-5][0-9])$'
          THEN (o.settings ->> 'automatic_task_reissue_time')::time
          ELSE TIME '02:00'
        END
      AND coalesce(o.settings ->> 'automatic_task_reissue_last_date', '') <>
        ((now() AT TIME ZONE coalesce(nullif(o.timezone, ''), 'Asia/Aden'))::date)::text
    FOR UPDATE OF o SKIP LOCKED
  LOOP
    v_timezone := coalesce(nullif(v_org.timezone, ''), 'Asia/Aden');
    v_today := (now() AT TIME ZONE v_timezone)::date;

    UPDATE public.organizations
    SET settings = jsonb_set(
      coalesce(settings, '{}'::jsonb),
      '{automatic_task_reissue_last_date}',
      to_jsonb(v_today::text),
      true
    )
    WHERE id = v_org.id;

    FOR v_cycle_id IN
      SELECT c.id
      FROM public.approved_task_cycles c
      WHERE c.organization_id = v_org.id
        AND c.active
        AND c.deleted_at IS NULL
        AND c.next_issue_date <= v_today
        AND NOT EXISTS (
          SELECT 1
          FROM public.approved_task_cycle_issues i
          WHERE i.cycle_id = c.id
            AND i.issue_date = v_today
        )
      ORDER BY c.next_issue_date, c.id
      FOR UPDATE OF c SKIP LOCKED
    LOOP
      IF public.issue_approved_task_cycle(v_cycle_id, v_today) IS NOT NULL THEN
        v_count := v_count + 1;
      END IF;
    END LOOP;

    v_count := v_count +
      public.reissue_rolled_unified_tasks_for_organization(v_org.id);
  END LOOP;

  RETURN v_count;
END;
$$;

REVOKE ALL ON FUNCTION public.issue_approved_cycles_and_reissue_late_tasks_at_configured_time()
  FROM PUBLIC, anon, authenticated;

-- Avoid a second run on the migration day when the existing 02:00 job has
-- already run. If the old job has not yet reached 02:00, the new scheduler
-- will run at the usual default time later that day.
DO $seed_last_run$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL
     AND EXISTS (
       SELECT 1 FROM cron.job
       WHERE jobname = 'alshaeri-approved-task-daily-reissue'
     ) THEN
    UPDATE public.organizations o
    SET settings = jsonb_set(
      coalesce(o.settings, '{}'::jsonb),
      '{automatic_task_reissue_last_date}',
      to_jsonb(
        ((now() AT TIME ZONE coalesce(nullif(o.timezone, ''), 'Asia/Aden'))::date)::text
      ),
      true
    )
    WHERE o.is_active
      AND NOT (coalesce(o.settings, '{}'::jsonb) ? 'automatic_task_reissue_last_date')
      AND (now() AT TIME ZONE coalesce(nullif(o.timezone, ''), 'Asia/Aden'))::time >=
        CASE
          WHEN (o.settings ->> 'automatic_task_reissue_time') ~ '^([01][0-9]|2[0-3]):([0-5][0-9])$'
          THEN (o.settings ->> 'automatic_task_reissue_time')::time
          ELSE TIME '02:00'
        END
      AND EXISTS (
        SELECT 1
        FROM cron.job j
        JOIN cron.job_run_details d ON d.jobid = j.jobid
        WHERE j.jobname = 'alshaeri-approved-task-daily-reissue'
          AND d.status = 'succeeded'
          AND (d.start_time AT TIME ZONE coalesce(nullif(o.timezone, ''), 'Asia/Aden'))::date =
            (now() AT TIME ZONE coalesce(nullif(o.timezone, ''), 'Asia/Aden'))::date
          AND (d.start_time AT TIME ZONE coalesce(nullif(o.timezone, ''), 'Asia/Aden'))::time >=
            CASE
              WHEN (o.settings ->> 'automatic_task_reissue_time') ~ '^([01][0-9]|2[0-3]):([0-5][0-9])$'
              THEN (o.settings ->> 'automatic_task_reissue_time')::time
              ELSE TIME '02:00'
            END
      );
  END IF;
END;
$seed_last_run$;

DO $scheduler$
BEGIN
  IF to_regnamespace('cron') IS NULL THEN
    RAISE EXCEPTION 'pg_cron is required for automatic task reissue scheduling';
  END IF;

  PERFORM cron.unschedule(jobid)
  FROM cron.job
  WHERE jobname IN (
    'alshaeri-approved-task-daily-reissue',
    'alshaeri-approved-task-configurable-reissue'
  );

  PERFORM cron.schedule(
    'alshaeri-approved-task-configurable-reissue',
    '* * * * *',
    $job$SELECT public.issue_approved_cycles_and_reissue_late_tasks_at_configured_time();$job$
  );
END;
$scheduler$;

COMMIT;
