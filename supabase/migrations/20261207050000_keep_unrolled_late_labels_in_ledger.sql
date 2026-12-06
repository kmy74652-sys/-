begin;

-- The generic task RPC serves both current tasks and the ledger. Keep its late
-- predicate unchanged; ledger-specific due-date labeling is handled in Flutter.
do $$
declare
  v_definition text;
begin
  v_definition := pg_get_functiondef(
    'public.list_visible_tasks(uuid,text,uuid,integer,integer)'::regprocedure
  );
  v_definition := regexp_replace(
    v_definition,
    $pattern$p_status = 'late' and \(t\.rollover_count > 0 or t\.status::text = 'late' or \(t\.due_at is not null and t\.due_at <= now\(\)\)\)[[:space:]]+and t\.status::text not in \('completed_approved', 'report_submitted', 'needs_revision'\)$pattern$,
    $replacement$p_status = 'late' and t.rollover_count > 0
          and t.status::text not in ('completed_approved', 'report_submitted', 'needs_revision')$replacement$,
    'g'
  );
  if position('t.due_at is not null and t.due_at <= now()' in v_definition) > 0 then
    raise exception 'The generic RPC still contains the ledger-only due-date predicate';
  end if;
  if position('p_status = ''late'' and t.rollover_count > 0' in v_definition) = 0 then
    raise exception 'The generic late-filter predicate was not restored';
  end if;
  execute v_definition;
end;
$$;

commit;
