begin;

-- Keep runtime report validation aligned with report field types accepted by
-- the designer and rendered by the employee task screen.
do $migration$
declare
  v_original text;
  v_updated text;
begin
  select pg_get_functiondef(
    'public.report_validate_field(jsonb,jsonb,jsonb,uuid)'::regprocedure
  )
  into v_original;
  v_updated := v_original;

  if position($$elsif v_type = 'system_reference' then$$ in v_updated) = 0 then
    v_updated := replace(
      v_updated,
      $$elsif v_type in ('datetime','date') then$$,
      $$elsif v_type = 'system_reference' then
    perform public.report_validate_scalar('short_text',p_value,v_rules,v_label);
  elsif v_type in ('datetime','date') then$$
    );
    if v_updated = v_original then
      raise exception 'Could not add system_reference validation to report_validate_field';
    end if;
  end if;

  if position($$elsif v_type in ('image','file','attachment','multi_image') then$$ in v_updated) = 0 then
    v_original := v_updated;
    v_updated := replace(
      v_updated,
      $$elsif v_type in ('image','file','attachment') then$$,
      $$elsif v_type in ('image','file','attachment','multi_image') then$$
    );
    if v_updated = v_original then
      raise exception 'Could not add multi_image validation to report_validate_field';
    end if;
  end if;

  if v_updated <> pg_get_functiondef(
    'public.report_validate_field(jsonb,jsonb,jsonb,uuid)'::regprocedure
  ) then
    execute v_updated;
  end if;
end;
$migration$;

commit;
