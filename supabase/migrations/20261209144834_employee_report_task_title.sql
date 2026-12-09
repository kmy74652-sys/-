begin;

create or replace function public.get_visible_approved_employee_report_fields(
  p_task_ids uuid[]
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_user uuid := auth.uid();
  v_task_id uuid;
  v_details jsonb;
  v_task jsonb;
  v_report jsonb;
  v_snapshot jsonb;
  v_result jsonb := '[]'::jsonb;
begin
  if v_user is null then
    raise exception using errcode = '28000', message = 'not_authenticated';
  end if;

  if cardinality(coalesce(p_task_ids, array[]::uuid[])) > 50 then
    raise exception using errcode = '22023', message = 'too_many_task_ids';
  end if;

  for v_task_id in
    select requested.task_id
    from unnest(coalesce(p_task_ids, array[]::uuid[]))
      with ordinality as requested(task_id, ord)
    where requested.task_id is not null
    group by requested.task_id
    order by min(requested.ord)
  loop
    -- Reuse the existing authorization check for every task ID. The report
    -- history returns only the associated task title and report fields.
    v_details := public.get_visible_task_details(v_task_id);
    v_task := v_details -> 'task';

    if coalesce(v_task ->> 'report_flow', '') <> 'multi_form'
       or coalesce(v_task ->> 'status', '') not in (
         'completed_approved', 'completed', 'approved'
       ) then
      continue;
    end if;

    -- A unified report task is not an independent employee report.
    if exists (
      select 1
      from public.task_report_collections c
      where c.report_task_id = v_task_id
    ) then
      continue;
    end if;

    for v_report in
      select report_row.value
      from jsonb_array_elements(
        coalesce(v_details -> 'reports', '[]'::jsonb)
      ) as report_row(value)
      where report_row.value ->> 'status' = 'approved'
      order by report_row.value ->> 'submitted_at' desc nulls last
    loop
      select snapshot_row.value
      into v_snapshot
      from jsonb_array_elements(
        coalesce(v_details -> 'snapshots', '[]'::jsonb)
      ) as snapshot_row(value)
      where snapshot_row.value ->> 'id' =
        v_report ->> 'report_form_snapshot_id'
      limit 1;

      if v_snapshot is null then
        continue;
      end if;

      v_result := v_result || jsonb_build_array(jsonb_build_object(
        'title', coalesce(v_snapshot ->> 'title', ''),
        'task_title', coalesce(v_task ->> 'title', ''),
        'schema', case
          when jsonb_typeof(v_snapshot -> 'schema') = 'array'
            then v_snapshot -> 'schema'
          else '[]'::jsonb
        end,
        'values', coalesce(v_report -> 'values', '{}'::jsonb),
        'status', 'approved',
        'submitted_at', v_report -> 'submitted_at'
      ));
    end loop;
  end loop;

  return v_result;
end;
$$;

revoke all on function public.get_visible_approved_employee_report_fields(uuid[]) from public, anon;
grant execute on function public.get_visible_approved_employee_report_fields(uuid[]) to authenticated;
comment on function public.get_visible_approved_employee_report_fields(uuid[]) is
  'Returns only approved independent report fields plus the associated task title, after per-task authorization; omits all other task details and unified-report tasks.';

commit;
