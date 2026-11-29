BEGIN;

-- The 8-argument overload conflicts with the current 9-argument function
-- because the newer function has defaults. Keep the priority-aware function;
-- it remains compatible with callers that omit optional arguments.
DROP FUNCTION IF EXISTS public.admin_update_unified_task(
  uuid, uuid, text, text, timestamptz, uuid, uuid, text
);

COMMIT;
