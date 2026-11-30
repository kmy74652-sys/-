-- The Flutter report editor exposes a percentage field, while the report
-- submission validator accepts the equivalent numeric type. Keep the visible
-- label and values unchanged, but store this alias as number in snapshots.
create or replace function public.normalize_task_report_snapshot_schema()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_field jsonb;
  v_schema jsonb := '[]'::jsonb;
begin
  if new.schema is null or jsonb_typeof(new.schema) <> 'array' then
    return new;
  end if;

  for v_field in select value from jsonb_array_elements(new.schema) loop
    if jsonb_typeof(v_field) = 'object'
       and v_field->>'type' = 'percentage' then
      v_field := jsonb_set(v_field, '{type}', '"number"'::jsonb, true);
    end if;
    v_schema := v_schema || jsonb_build_array(v_field);
  end loop;
  new.schema := v_schema;
  return new;
end;
$$;

drop trigger if exists trg_normalize_task_report_snapshot_schema
  on public.task_report_form_snapshots;
create trigger trg_normalize_task_report_snapshot_schema
before insert or update of schema on public.task_report_form_snapshots
for each row execute function public.normalize_task_report_snapshot_schema();

-- Repair existing snapshots without touching answers, labels, or history.
update public.task_report_form_snapshots s
set schema = normalized.schema
from (
  select s2.id,
         coalesce(jsonb_agg(
           case
             when jsonb_typeof(x.value) = 'object'
              and x.value->>'type' = 'percentage'
             then jsonb_set(x.value, '{type}', '"number"'::jsonb, true)
             else x.value
           end order by x.ordinality
         ), '[]'::jsonb) as schema
  from public.task_report_form_snapshots s2
  left join lateral jsonb_array_elements(s2.schema) with ordinality x(value, ordinality) on true
  group by s2.id
) normalized
where s.id = normalized.id
  and s.schema @> '[{"type":"percentage"}]'::jsonb;

grant execute on function public.normalize_task_report_snapshot_schema() to authenticated;
