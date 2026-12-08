begin;

-- Some staging snapshots predate organization branding persistence. Add the
-- nullable-data JSON settings container without replacing existing values.
alter table public.organizations
  add column if not exists settings jsonb not null default '{}'::jsonb;

-- Keep a short-lived work queue for Storage API cleanup. Storage objects must
-- never be deleted by writing directly to storage.objects.
create table if not exists public.permanent_deletion_runs (
  id uuid primary key default gen_random_uuid(),
  requested_by uuid,
  entity_type text not null,
  entity_id uuid not null,
  task_ids uuid[] not null default '{}'::uuid[],
  affected_task_ids uuid[] not null default '{}'::uuid[],
  created_at timestamptz not null default now()
);

create table if not exists public.storage_cleanup_jobs (
  id uuid primary key default gen_random_uuid(),
  run_id uuid references public.permanent_deletion_runs(id) on delete cascade,
  requested_by uuid,
  bucket_id text not null,
  object_path text not null,
  attempt_count integer not null default 0,
  last_error text,
  next_attempt_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  constraint storage_cleanup_jobs_run_bucket_path_key unique (run_id, bucket_id, object_path)
);

-- A path is tombstoned only after the final reference check succeeds. Keeping
-- this row prevents a later write from reusing an object already being removed.
create table if not exists public.permanent_storage_path_tombstones (
  bucket_id text not null,
  object_path text not null,
  run_id uuid references public.permanent_deletion_runs(id) on delete set null,
  tombstoned_at timestamptz not null default now(),
  primary key (bucket_id, object_path)
);

alter table public.storage_cleanup_jobs
  drop constraint if exists storage_cleanup_jobs_bucket_id_object_path_key;
do $$ begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.storage_cleanup_jobs'::regclass
      and conname = 'storage_cleanup_jobs_run_bucket_path_key'
  ) then
    alter table public.storage_cleanup_jobs
      add constraint storage_cleanup_jobs_run_bucket_path_key unique (run_id, bucket_id, object_path);
  end if;
end $$;

alter table public.permanent_deletion_runs enable row level security;
alter table public.storage_cleanup_jobs enable row level security;
alter table public.permanent_storage_path_tombstones enable row level security;
revoke all on public.permanent_deletion_runs, public.storage_cleanup_jobs,
  public.permanent_storage_path_tombstones from public, anon, authenticated;
grant select, insert, update, delete on public.permanent_deletion_runs,
  public.storage_cleanup_jobs, public.permanent_storage_path_tombstones to service_role;

-- Coordinate writes that contain a Storage path with the deletion outbox.
-- The same advisory lock is taken by the enqueue and cleanup-claim RPCs.
create or replace function public.guard_permanent_storage_path_write()
returns trigger
language plpgsql
security definer
set search_path = public, pg_catalog
as $$
declare
  v_new jsonb := to_jsonb(new);
  v_old jsonb;
  v_field text;
  v_payload text;
  v_match text[];
  v_bucket text;
  v_path text;
  v_ref record;
begin
  v_field := case tg_table_name
    when 'task_attachments' then 'storage_path'
    when 'employee_contracts' then 'document_path'
    when 'task_reports' then 'values'
    when 'task_report_drafts' then 'values'
    when 'employee_dynamic_reports' then 'values'
    when 'employee_role_reports' then 'values'
    when 'report_submissions' then 'answers'
    when 'organizations' then 'settings'
    else null
  end;
  if v_field is null then return new; end if;
  if tg_op = 'UPDATE' then
    v_old := to_jsonb(old);
    if v_new -> v_field is not distinct from v_old -> v_field then
      return new;
    end if;
  end if;
  v_payload := coalesce(v_new -> v_field, 'null'::jsonb)::text;

  if tg_table_name = 'task_attachments' then
    v_bucket := 'task-attachments';
    v_path := nullif(btrim(v_new ->> 'storage_path'), '');
    if v_path is not null then
      perform pg_advisory_xact_lock(hashtextextended(v_bucket || ':' || v_path, 0));
      if exists (select 1 from public.storage_cleanup_jobs j where j.bucket_id = v_bucket and j.object_path = v_path)
         or exists (select 1 from public.permanent_storage_path_tombstones t where t.bucket_id = v_bucket and t.object_path = v_path) then
        raise exception using errcode = '23514', message = 'storage_path_is_being_permanently_deleted';
      end if;
    end if;
  else
    -- Report values often store the raw task-attachment path without its
    -- bucket name. Lock every existing path embedded in the changed payload.
    for v_ref in
      select 'task-attachments'::text as bucket_id, a.storage_path as object_path
      from public.task_attachments a
      where a.storage_path is not null and position(a.storage_path in v_payload) > 0
      union
      select j.bucket_id, j.object_path from public.storage_cleanup_jobs j
      where position(j.object_path in v_payload) > 0
      union
      select t.bucket_id, t.object_path from public.permanent_storage_path_tombstones t
      where position(t.object_path in v_payload) > 0
    loop
      perform pg_advisory_xact_lock(hashtextextended(v_ref.bucket_id || ':' || v_ref.object_path, 0));
      if exists (select 1 from public.storage_cleanup_jobs j where j.bucket_id = v_ref.bucket_id and j.object_path = v_ref.object_path)
         or exists (select 1 from public.permanent_storage_path_tombstones t where t.bucket_id = v_ref.bucket_id and t.object_path = v_ref.object_path) then
        raise exception using errcode = '23514', message = 'storage_path_is_being_permanently_deleted';
      end if;
    end loop;
  end if;

  for v_match in
    select regexp_matches(v_payload,
      '/storage/v1/object/(public|sign|authenticated)/(task-attachments|organization-branding)/([^"?#[:space:]]+)', 'g')
  loop
    v_bucket := v_match[2];
    v_path := v_match[3];
    perform pg_advisory_xact_lock(hashtextextended(v_bucket || ':' || v_path, 0));
    if exists (select 1 from public.storage_cleanup_jobs j where j.bucket_id = v_bucket and j.object_path = v_path)
       or exists (select 1 from public.permanent_storage_path_tombstones t where t.bucket_id = v_bucket and t.object_path = v_path) then
      raise exception using errcode = '23514', message = 'storage_path_is_being_permanently_deleted';
    end if;
  end loop;

  for v_match in
    select regexp_matches(v_payload,
      '(task-attachments|organization-branding)/([^"?#[:space:]]+)', 'g')
  loop
    v_bucket := v_match[1];
    v_path := v_match[2];
    perform pg_advisory_xact_lock(hashtextextended(v_bucket || ':' || v_path, 0));
    if exists (select 1 from public.storage_cleanup_jobs j where j.bucket_id = v_bucket and j.object_path = v_path)
       or exists (select 1 from public.permanent_storage_path_tombstones t where t.bucket_id = v_bucket and t.object_path = v_path) then
      raise exception using errcode = '23514', message = 'storage_path_is_being_permanently_deleted';
    end if;
  end loop;
  return new;
end;
$$;

drop trigger if exists guard_task_attachment_storage_path on public.task_attachments;
create trigger guard_task_attachment_storage_path before insert or update on public.task_attachments
for each row execute function public.guard_permanent_storage_path_write();
drop trigger if exists guard_employee_contract_storage_path on public.employee_contracts;
create trigger guard_employee_contract_storage_path before insert or update on public.employee_contracts
for each row execute function public.guard_permanent_storage_path_write();
drop trigger if exists guard_task_report_storage_paths on public.task_reports;
create trigger guard_task_report_storage_paths before insert or update on public.task_reports
for each row execute function public.guard_permanent_storage_path_write();
drop trigger if exists guard_task_report_draft_storage_paths on public.task_report_drafts;
create trigger guard_task_report_draft_storage_paths before insert or update on public.task_report_drafts
for each row execute function public.guard_permanent_storage_path_write();
drop trigger if exists guard_employee_dynamic_report_storage_paths on public.employee_dynamic_reports;
create trigger guard_employee_dynamic_report_storage_paths before insert or update on public.employee_dynamic_reports
for each row execute function public.guard_permanent_storage_path_write();
drop trigger if exists guard_employee_role_report_storage_paths on public.employee_role_reports;
create trigger guard_employee_role_report_storage_paths before insert or update on public.employee_role_reports
for each row execute function public.guard_permanent_storage_path_write();
drop trigger if exists guard_report_submission_storage_paths on public.report_submissions;
create trigger guard_report_submission_storage_paths before insert or update on public.report_submissions
for each row execute function public.guard_permanent_storage_path_write();
drop trigger if exists guard_organization_logo_storage_paths on public.organizations;
create trigger guard_organization_logo_storage_paths before insert or update on public.organizations
for each row execute function public.guard_permanent_storage_path_write();

create or replace function public.enqueue_permanent_storage_cleanup(
  p_bucket_id text,
  p_object_path text,
  p_fallback_entity_type text,
  p_fallback_entity_id uuid
) returns void
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_run_id uuid;
  v_requested_by uuid := auth.uid();
  v_entity_type text := coalesce(nullif(current_setting('app.permanent_delete_entity_type', true), ''), p_fallback_entity_type);
  v_entity_id uuid;
begin
  if p_bucket_id not in ('task-attachments', 'organization-branding')
     or p_object_path is null
     or btrim(p_object_path) = ''
     or p_object_path like '/%'
     or p_object_path ~ '(^|/)\.\.(/|$)' then
    return;
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_bucket_id || ':' || p_object_path, 0));
  if exists (
    select 1 from public.permanent_storage_path_tombstones t
    where t.bucket_id = p_bucket_id and t.object_path = p_object_path
  ) then
    return;
  end if;

  v_run_id := nullif(current_setting('app.permanent_delete_run_id', true), '')::uuid;
  v_entity_id := coalesce(
    nullif(current_setting('app.permanent_delete_entity_id', true), '')::uuid,
    p_fallback_entity_id
  );
  if v_run_id is null and v_requested_by is not null and v_entity_id is not null then
    insert into public.permanent_deletion_runs(requested_by, entity_type, entity_id)
    values (v_requested_by, v_entity_type, v_entity_id)
    returning id into v_run_id;
  end if;

  if v_run_id is null then
    return;
  end if;

  insert into public.storage_cleanup_jobs(run_id, requested_by, bucket_id, object_path)
  values (v_run_id, v_requested_by, p_bucket_id, p_object_path)
  on conflict (run_id, bucket_id, object_path) do nothing;
end;
$$;

create or replace function public.queue_task_attachment_storage_cleanup()
returns trigger
language plpgsql
security definer
set search_path = public, auth
as $$
begin
  if old.storage_path is not null
     and not exists (
       select 1 from public.task_attachments other
       where other.id <> old.id and other.storage_path = old.storage_path
     ) then
    perform public.enqueue_permanent_storage_cleanup(
      'task-attachments', old.storage_path, 'task_attachment', old.task_id
    );
  end if;
  return old;
end;
$$;

drop trigger if exists task_attachment_storage_cleanup_before_delete on public.task_attachments;
create trigger task_attachment_storage_cleanup_before_delete
before delete on public.task_attachments
for each row execute function public.queue_task_attachment_storage_cleanup();

create or replace function public.queue_employee_contract_storage_cleanup()
returns trigger
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_value text := btrim(coalesce(old.document_path, ''));
  v_parts text[];
  v_bucket text;
  v_path text;
begin
  if v_value = '' then return old; end if;
  v_parts := regexp_match(v_value, '/storage/v1/object/(public|sign|authenticated)/([^/]+)/([^?#]+)');
  if v_parts is not null then
    v_bucket := v_parts[2];
    v_path := v_parts[3];
  elsif v_value like 'task-attachments/%' then
    v_bucket := 'task-attachments';
    v_path := substr(v_value, length('task-attachments/') + 1);
  elsif v_value like 'organization-branding/%' then
    v_bucket := 'organization-branding';
    v_path := substr(v_value, length('organization-branding/') + 1);
  else
    return old;
  end if;
  perform public.enqueue_permanent_storage_cleanup(
    v_bucket, v_path, 'employee_contract', old.membership_id
  );
  return old;
end;
$$;

drop trigger if exists employee_contract_storage_cleanup_before_delete on public.employee_contracts;
create trigger employee_contract_storage_cleanup_before_delete
before delete on public.employee_contracts
for each row execute function public.queue_employee_contract_storage_cleanup();

create or replace function public.queue_organization_logo_storage_cleanup()
returns trigger
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_old_logo text;
  v_new_logo text;
  v_parts text[];
  v_path text;
begin
  v_old_logo := old.settings #>> '{branding,logo_url}';
  v_new_logo := new.settings #>> '{branding,logo_url}';
  if v_old_logo is null or v_old_logo is not distinct from v_new_logo then
    return new;
  end if;

  v_parts := regexp_match(v_old_logo, '/storage/v1/object/(public|sign|authenticated)/organization-branding/([^?#]+)');
  if v_parts is null then return new; end if;
  v_path := v_parts[2];
  if exists (
    select 1 from public.organizations other
    where other.id <> old.id
      and other.settings #>> '{branding,logo_url}' like '%' || v_path || '%'
  ) then
    return new;
  end if;
  perform public.enqueue_permanent_storage_cleanup(
    'organization-branding', v_path, 'organization_branding', old.id
  );
  return new;
end;
$$;

drop trigger if exists organization_logo_storage_cleanup_after_update on public.organizations;
create trigger organization_logo_storage_cleanup_after_update
after update of settings on public.organizations
for each row execute function public.queue_organization_logo_storage_cleanup();

-- Dynamically check every remaining public FK to auth.users before deleting an
-- Auth identity. If any other record still refers to it, preserve the identity
-- rather than cascading into unrelated organization data.
create or replace function public.auth_user_has_public_references(p_user_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public, auth, pg_catalog
as $$
declare
  v_fk record;
  v_exists boolean;
begin
  for v_fk in
    select child_ns.nspname as schema_name,
           child.relname as table_name,
           child_col.attname as column_name
    from pg_constraint fk
    join pg_class child on child.oid = fk.conrelid
    join pg_namespace child_ns on child_ns.oid = child.relnamespace
    join pg_attribute child_col on child_col.attrelid = child.oid and child_col.attnum = fk.conkey[1]
    where fk.contype = 'f'
      and fk.confrelid = 'auth.users'::regclass
      and child_ns.nspname = 'public'
      and cardinality(fk.conkey) = 1
  loop
    execute format(
      'select exists(select 1 from %I.%I where %I = $1)',
      v_fk.schema_name, v_fk.table_name, v_fk.column_name
    ) into v_exists using p_user_id;
    if v_exists then return true; end if;
  end loop;
  return false;
end;
$$;

-- Agreement history remains append-only except for the target employee's
-- records during the authorized, organization-scoped deletion transaction.
create or replace function public.employee_agreement_audit_guard()
returns trigger
language plpgsql
set search_path = pg_catalog, public, auth
as $$
begin
  if tg_op = 'DELETE' and current_setting('app.allow_employee_delete', true) = 'on' then
    return old;
  end if;
  raise exception using errcode = '42501', message = 'employee_agreement_audit_append_only';
end;
$$;

create or replace function public.admin_delete_task(
  p_organization_id uuid,
  p_task_id uuid
) returns uuid
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_run_id uuid;
begin
  if not public.management_role_allowed(p_organization_id) then
    raise exception using errcode = '42501', message = 'management_role_required';
  end if;
  if not exists (
    select 1 from public.tasks
    where id = p_task_id and organization_id = p_organization_id
  ) then
    raise exception using errcode = 'P0002', message = 'task_not_found';
  end if;
  if exists (
    select 1 from public.task_reports r
    where r.task_id = p_task_id and r.organization_id <> p_organization_id
    union all
    select 1 from public.task_report_form_snapshots s
    where s.task_id = p_task_id and s.organization_id is not null
      and s.organization_id <> p_organization_id
    union all
    select 1 from public.task_report_collections c
    join public.tasks report_task on report_task.id = c.report_task_id
    join public.tasks source_task on source_task.id = c.source_task_id
    where (c.report_task_id = p_task_id or c.source_task_id = p_task_id)
      and (c.organization_id <> p_organization_id
        or report_task.organization_id <> p_organization_id
        or source_task.organization_id <> p_organization_id)
    union all
    select 1 from public.task_costs c
    where c.task_id = p_task_id and c.organization_id <> p_organization_id
    union all
    select 1 from public.notifications n
    where n.task_id = p_task_id and n.organization_id <> p_organization_id
    union all
    select 1 from public.approved_task_cycles c
      where c.source_task_id = p_task_id and c.organization_id <> p_organization_id
    union all
    select 1 from public.approved_task_cycles c
    join public.task_reports r on r.id = c.source_report_id
    where r.task_id = p_task_id and c.organization_id <> p_organization_id
    union all
    select 1 from public.approved_task_cycle_issues i
    join public.approved_task_cycles c on c.id = i.cycle_id
    where i.issued_task_id = p_task_id and c.organization_id <> p_organization_id
  ) then
    raise exception using errcode = '23514', message = 'task_has_cross_organization_dependents';
  end if;

  insert into public.permanent_deletion_runs(requested_by, entity_type, entity_id, task_ids)
  values (auth.uid(), 'task', p_task_id, array[p_task_id])
  returning id into v_run_id;
  perform set_config('app.permanent_delete_run_id', v_run_id::text, true);
  perform set_config('app.permanent_delete_entity_type', 'task', true);
  perform set_config('app.permanent_delete_entity_id', p_task_id::text, true);
  perform set_config('app.allow_task_delete', 'on', true);
  perform set_config('app.allow_employee_delete', 'on', true);

  delete from public.approved_task_cycles
  where organization_id = p_organization_id and source_task_id = p_task_id;
  delete from public.task_report_signature_attachments
  where task_id = p_task_id;
  delete from public.tasks
  where id = p_task_id and organization_id = p_organization_id;

  return p_task_id;
end;
$$;

create or replace function public.admin_delete_report(
  p_organization_id uuid,
  p_report_id uuid
) returns uuid
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_task uuid;
  v_run_id uuid;
begin
  if not public.management_role_allowed(p_organization_id) then
    raise exception using errcode = '42501', message = 'management_role_required';
  end if;
  select task_id into v_task from public.task_reports
  where id = p_report_id and organization_id = p_organization_id;
  if not found then raise exception using errcode = 'P0002', message = 'report_not_found'; end if;
  if not exists (
    select 1 from public.tasks t
    where t.id = v_task and t.organization_id = p_organization_id
  ) then
    raise exception using errcode = '23514', message = 'report_task_organization_mismatch';
  end if;
  if exists (
    select 1 from public.approved_task_cycles c
    where c.source_report_id = p_report_id
      and c.organization_id <> p_organization_id
    union all
    select 1 from public.task_attachments a
    join public.tasks t on t.id = a.task_id
    where a.report_id = p_report_id and t.organization_id <> p_organization_id
    union all
    select 1 from public.task_report_signature_attachments a
    join public.tasks t on t.id = a.task_id
    where a.report_id = p_report_id and t.organization_id <> p_organization_id
    union all
    select 1 from public.pending_report_review_reminders r
    join public.notifications n on n.id = r.notification_id
    where r.report_id = p_report_id and n.organization_id <> p_organization_id
  ) then
    raise exception using errcode = '23514', message = 'report_has_cross_organization_dependents';
  end if;

  insert into public.permanent_deletion_runs(requested_by, entity_type, entity_id, affected_task_ids)
  values (auth.uid(), 'report', p_report_id, array[v_task])
  returning id into v_run_id;
  perform set_config('app.permanent_delete_run_id', v_run_id::text, true);
  perform set_config('app.permanent_delete_entity_type', 'report', true);
  perform set_config('app.permanent_delete_entity_id', p_report_id::text, true);

  perform set_config('app.allow_employee_delete', 'on', true);
  delete from public.notifications n
  where n.organization_id = p_organization_id
    and n.id in (
      select r.notification_id from public.pending_report_review_reminders r
      where r.report_id = p_report_id and r.notification_id is not null
    );
  delete from public.pending_report_review_reminders
  where report_id = p_report_id;
  delete from public.task_report_signature_attachments
  where report_id = p_report_id;
  delete from public.task_reports
  where id = p_report_id and organization_id = p_organization_id;
  update public.tasks
  set status = case when status::text in ('report_submitted','completed_approved')
                    then 'in_progress'::public.task_status else status end,
      report_submitted_at = null,
      approved_at = null,
      updated_at = now()
  where id = v_task and organization_id = p_organization_id
    and not exists (select 1 from public.task_reports remaining where remaining.task_id = v_task);
  return p_report_id;
end;
$$;

create or replace function public.admin_delete_branch(
  p_organization_id uuid,
  p_branch_id uuid
) returns uuid
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_branch_ids uuid[];
  v_task_ids uuid[];
  v_run_id uuid;
begin
  if not public.management_role_allowed(p_organization_id) then
    raise exception using errcode = '42501', message = 'management_role_required';
  end if;
  if not exists (
    select 1 from public.branches
    where id = p_branch_id and organization_id = p_organization_id
  ) then
    raise exception using errcode = 'P0002', message = 'branch_not_found';
  end if;

  with recursive branch_tree(id) as (
    select id from public.branches where id = p_branch_id and organization_id = p_organization_id
    union
    select b.id from public.branches b join branch_tree parent on b.parent_branch_id = parent.id
    where b.organization_id = p_organization_id
  )
  select coalesce(array_agg(distinct id), '{}'::uuid[]) into v_branch_ids from branch_tree;
  if exists (
    select 1 from public.branches
    where parent_branch_id = any(v_branch_ids)
      and organization_id <> p_organization_id
    union all
    select 1 from public.tasks
    where branch_id = any(v_branch_ids) and organization_id <> p_organization_id
    union all
    select 1 from public.approved_task_cycles
    where branch_id = any(v_branch_ids) and organization_id <> p_organization_id
    union all
    select 1 from public.employee_dynamic_reports
    where branch_id = any(v_branch_ids) and organization_id <> p_organization_id
    union all
    select 1 from public.employee_role_reports
    where branch_id = any(v_branch_ids) and organization_id <> p_organization_id
    union all
    select 1 from public.report_submissions
    where branch_id = any(v_branch_ids) and organization_id <> p_organization_id
  ) then
    raise exception using errcode = '23514', message = 'branch_has_cross_organization_references';
  end if;
  select coalesce(array_agg(id), '{}'::uuid[]) into v_task_ids
  from public.tasks where organization_id = p_organization_id and branch_id = any(v_branch_ids);

  if exists (
    select 1 from public.task_reports r
    where r.task_id = any(v_task_ids) and r.organization_id <> p_organization_id
    union all
    select 1 from public.task_report_form_snapshots s
    where s.task_id = any(v_task_ids) and s.organization_id is not null
      and s.organization_id <> p_organization_id
    union all
    select 1 from public.task_report_collections c
    join public.tasks report_task on report_task.id = c.report_task_id
    join public.tasks source_task on source_task.id = c.source_task_id
    where (c.report_task_id = any(v_task_ids) or c.source_task_id = any(v_task_ids))
      and (c.organization_id <> p_organization_id
        or report_task.organization_id <> p_organization_id
        or source_task.organization_id <> p_organization_id)
    union all
    select 1 from public.task_costs c
    where c.task_id = any(v_task_ids) and c.organization_id <> p_organization_id
    union all
    select 1 from public.notifications n
    where n.task_id = any(v_task_ids) and n.organization_id <> p_organization_id
    union all
    select 1 from public.approved_task_cycles c
    where c.source_task_id = any(v_task_ids) and c.organization_id <> p_organization_id
    union all
    select 1 from public.approved_task_cycles c
    join public.task_reports r on r.id = c.source_report_id
    where r.task_id = any(v_task_ids) and c.organization_id <> p_organization_id
    union all
    select 1 from public.approved_task_cycle_issues i
    join public.approved_task_cycles c on c.id = i.cycle_id
    where i.issued_task_id = any(v_task_ids) and c.organization_id <> p_organization_id
  ) then
    raise exception using errcode = '23514', message = 'branch_tasks_have_cross_organization_dependents';
  end if;

  insert into public.permanent_deletion_runs(requested_by, entity_type, entity_id, task_ids)
  values (auth.uid(), 'branch', p_branch_id, v_task_ids)
  returning id into v_run_id;
  perform set_config('app.permanent_delete_run_id', v_run_id::text, true);
  perform set_config('app.permanent_delete_entity_type', 'branch', true);
  perform set_config('app.permanent_delete_entity_id', p_branch_id::text, true);
  perform set_config('app.allow_task_delete', 'on', true);
  perform set_config('app.allow_employee_delete', 'on', true);

  delete from public.task_report_signature_attachments where task_id = any(v_task_ids);
  delete from public.approved_task_cycles
  where organization_id = p_organization_id
    and (branch_id = any(v_branch_ids) or source_task_id = any(v_task_ids));
  delete from public.tasks where id = any(v_task_ids) and organization_id = p_organization_id;
  delete from public.report_submissions
  where organization_id = p_organization_id and branch_id = any(v_branch_ids);
  delete from public.employee_dynamic_reports
  where organization_id = p_organization_id and branch_id = any(v_branch_ids);
  delete from public.employee_role_reports
  where organization_id = p_organization_id and branch_id = any(v_branch_ids);
  delete from public.role_assignments
  where organization_id = p_organization_id and branch_id = any(v_branch_ids);
  update public.branches set parent_branch_id = null
  where organization_id = p_organization_id and id = any(v_branch_ids);
  delete from public.branches where organization_id = p_organization_id and id = any(v_branch_ids);
  return p_branch_id;
end;
$$;

create or replace function public.admin_delete_employee_record(
  p_organization_id uuid,
  p_membership_id uuid
) returns uuid
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_user uuid;
  v_task_ids uuid[];
  v_org_report_ids uuid[];
  v_report_task_ids uuid[];
  v_run_id uuid;
begin
  if not public.management_role_allowed(p_organization_id) then
    raise exception using errcode = '42501', message = 'management_role_required';
  end if;
  select user_id into v_user from public.organization_memberships
  where id = p_membership_id and organization_id = p_organization_id;
  if not found then raise exception using errcode = 'P0002', message = 'employee_not_found'; end if;
  if exists (
    select 1 from public.role_assignments
    where organization_id = p_organization_id and membership_id = p_membership_id and role_code = 'owner'
  ) then
    raise exception using errcode = '42501', message = 'owner_account_protected';
  end if;
  if exists (
    select 1 from public.employee_access_audit_log
    where (membership_id = p_membership_id or actor_membership_id = p_membership_id)
      and organization_id <> p_organization_id
    union all
    select 1 from public.employee_agreement_audit_log
    where membership_id = p_membership_id and organization_id <> p_organization_id
    union all
    select 1 from public.employee_agreement_approvals
    where membership_id = p_membership_id and organization_id <> p_organization_id
    union all
    select 1 from public.employee_agreement_responses
    where membership_id = p_membership_id and organization_id <> p_organization_id
    union all
    select 1 from public.employee_agreements
    where membership_id = p_membership_id and organization_id <> p_organization_id
    union all
    select 1 from public.employee_attendance_records
    where membership_id = p_membership_id and organization_id <> p_organization_id
    union all
    select 1 from public.employee_contracts
    where membership_id = p_membership_id and organization_id <> p_organization_id
    union all
    select 1 from public.employee_payroll_entries
    where membership_id = p_membership_id and organization_id <> p_organization_id
    union all
    select 1 from public.employee_work_schedules
    where membership_id = p_membership_id and organization_id <> p_organization_id
    union all
    select 1 from public.organization_memberships
    where access_code_updated_by = p_membership_id and organization_id <> p_organization_id
  ) then
    raise exception using errcode = '23514', message = 'employee_has_cross_organization_references';
  end if;

  select coalesce(array_agg(id), '{}'::uuid[]) into v_task_ids
  from public.tasks
  where organization_id = p_organization_id and (assigned_to = v_user or created_by = v_user);
  if exists (
    select 1 from public.task_reports r
    where r.task_id = any(v_task_ids) and r.organization_id <> p_organization_id
    union all
    select 1 from public.task_report_form_snapshots s
    where s.task_id = any(v_task_ids) and s.organization_id is not null
      and s.organization_id <> p_organization_id
    union all
    select 1 from public.task_report_collections c
    join public.tasks report_task on report_task.id = c.report_task_id
    join public.tasks source_task on source_task.id = c.source_task_id
    where (c.report_task_id = any(v_task_ids) or c.source_task_id = any(v_task_ids))
      and (c.organization_id <> p_organization_id
        or report_task.organization_id <> p_organization_id
        or source_task.organization_id <> p_organization_id)
    union all
    select 1 from public.task_costs c
    where c.task_id = any(v_task_ids) and c.organization_id <> p_organization_id
    union all
    select 1 from public.notifications n
    where n.task_id = any(v_task_ids) and n.organization_id <> p_organization_id
    union all
    select 1 from public.approved_task_cycles c
    where c.source_task_id = any(v_task_ids) and c.organization_id <> p_organization_id
    union all
    select 1 from public.approved_task_cycles c
    join public.task_reports r on r.id = c.source_report_id
    where r.task_id = any(v_task_ids) and c.organization_id <> p_organization_id
    union all
    select 1 from public.approved_task_cycle_issues i
    join public.approved_task_cycles c on c.id = i.cycle_id
    where i.issued_task_id = any(v_task_ids) and c.organization_id <> p_organization_id
  ) then
    raise exception using errcode = '23514', message = 'employee_tasks_have_cross_organization_dependents';
  end if;
  insert into public.permanent_deletion_runs(requested_by, entity_type, entity_id, task_ids)
  values (auth.uid(), 'employee', p_membership_id, v_task_ids)
  returning id into v_run_id;
  perform set_config('app.permanent_delete_run_id', v_run_id::text, true);
  perform set_config('app.permanent_delete_entity_type', 'employee', true);
  perform set_config('app.permanent_delete_entity_id', p_membership_id::text, true);
  perform set_config('app.allow_employee_delete', 'on', true);
  perform set_config('app.allow_task_delete', 'on', true);

  select coalesce(array_agg(id), '{}'::uuid[]) into v_org_report_ids
  from public.task_reports
  where organization_id = p_organization_id
    and (submitted_by = v_user or task_id = any(v_task_ids));
  if exists (
    select 1 from public.task_reports r
    join public.tasks t on t.id = r.task_id
    where r.id = any(v_org_report_ids)
      and (r.organization_id <> p_organization_id or t.organization_id <> p_organization_id)
  ) then
    raise exception using errcode = '23514', message = 'employee_reports_have_cross_organization_dependents';
  end if;
  if exists (
    select 1 from public.approved_task_cycles c
    where c.source_report_id = any(v_org_report_ids)
      and c.organization_id <> p_organization_id
  ) then
    raise exception using errcode = '23514', message = 'employee_reports_have_cross_organization_cycles';
  end if;
  select coalesce(array_agg(distinct task_id), '{}'::uuid[]) into v_report_task_ids
  from public.task_reports
  where id = any(v_org_report_ids) and organization_id = p_organization_id;
  update public.permanent_deletion_runs
  set affected_task_ids = coalesce(v_task_ids, '{}'::uuid[]) || coalesce(v_report_task_ids, '{}'::uuid[])
  where id = v_run_id;
  delete from public.notifications n
  where n.organization_id = p_organization_id
    and n.id in (
      select r.notification_id from public.pending_report_review_reminders r
      where r.report_id = any(v_org_report_ids) and r.notification_id is not null
    );
  delete from public.pending_report_review_reminders
  where report_id = any(v_org_report_ids);
  delete from public.task_report_signature_attachments
  where task_id = any(v_task_ids)
     or signed_by = v_user and task_id in (
       select id from public.tasks where organization_id = p_organization_id
     )
     or report_id = any(v_org_report_ids);
  delete from public.task_activity_log
  where actor_id = v_user and task_id in (
    select id from public.tasks where organization_id = p_organization_id
  );
  update public.task_execution_steps
  set completed_by = null
  where completed_by = v_user and task_id in (
    select id from public.tasks where organization_id = p_organization_id
  );
  delete from public.task_report_drafts
  where employee_id = v_user and task_id in (
    select t.id from public.tasks t where t.organization_id = p_organization_id
  );
  update public.tasks
  set status = case when status::text in ('report_submitted','completed_approved')
                    then 'in_progress'::public.task_status else status end,
      report_submitted_at = null,
      approved_at = null,
      updated_at = now()
  where organization_id = p_organization_id
    and id in (select task_id from public.task_reports where id = any(v_org_report_ids))
    and not exists (
      select 1 from public.task_reports remaining
      where remaining.task_id = tasks.id and remaining.id <> all(v_org_report_ids)
    );
  delete from public.task_reports where id = any(v_org_report_ids);
  delete from public.task_attachments
  where uploaded_by = v_user and task_id in (
    select id from public.tasks where organization_id = p_organization_id
  );
  delete from public.approved_task_cycles
  where organization_id = p_organization_id
    and (employee_user_id = v_user or source_task_id = any(v_task_ids));
  delete from public.tasks
  where organization_id = p_organization_id and (assigned_to = v_user or created_by = v_user);

  delete from public.employee_agreement_approvals
  where organization_id = p_organization_id and membership_id = p_membership_id;
  delete from public.employee_agreement_responses
  where organization_id = p_organization_id and membership_id = p_membership_id;
  delete from public.employee_agreement_audit_log
  where organization_id = p_organization_id
    and (membership_id = p_membership_id or actor_user_id = v_user);
  update public.employee_agreements set current_version_id = null
  where organization_id = p_organization_id and membership_id = p_membership_id;
  delete from public.employee_agreements
  where organization_id = p_organization_id and membership_id = p_membership_id;
  delete from public.employee_payroll_entries
  where organization_id = p_organization_id and membership_id = p_membership_id;
  delete from public.employee_attendance_records
  where organization_id = p_organization_id and membership_id = p_membership_id;
  delete from public.employee_work_schedules
  where organization_id = p_organization_id and membership_id = p_membership_id;
  delete from public.employee_contracts
  where organization_id = p_organization_id and membership_id = p_membership_id;
  delete from public.employee_access_credentials where membership_id = p_membership_id;
  delete from public.employee_access_audit_log
  where organization_id = p_organization_id
    and (membership_id = p_membership_id or actor_membership_id = p_membership_id);
  delete from public.employee_dynamic_reports
  where organization_id = p_organization_id and employee_user_id = v_user;
  delete from public.employee_role_reports
  where organization_id = p_organization_id and employee_user_id = v_user;
  delete from public.report_submissions
  where organization_id = p_organization_id and employee_id = v_user;
  delete from public.notifications
  where organization_id = p_organization_id and recipient_user_id = v_user;
  delete from public.notification_devices
  where organization_id = p_organization_id and user_id = v_user;
  delete from public.role_assignments
  where organization_id = p_organization_id and membership_id = p_membership_id;
  delete from public.organization_memberships
  where id = p_membership_id and organization_id = p_organization_id;

  if not public.auth_user_has_public_references(v_user) then
    delete from auth.users where id = v_user;
  end if;
  return v_user;
end;
$$;

create or replace function public.admin_delete_report_template(
  p_organization_id uuid,
  p_template_id uuid
) returns uuid
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_snapshot_ids uuid[];
  v_snapshot_task_ids uuid[];
  v_report_ids uuid[];
  v_report_task_ids uuid[];
  v_run_id uuid;
begin
  if not public.management_role_allowed(p_organization_id) then
    raise exception using errcode = '42501', message = 'management_role_required';
  end if;
  if not exists (
    select 1 from public.report_form_templates
    where id = p_template_id and organization_id = p_organization_id
  ) then
    raise exception using errcode = 'P0002', message = 'report_template_not_found';
  end if;

  select coalesce(array_agg(s.id), '{}'::uuid[]) into v_snapshot_ids
  from public.task_report_form_snapshots s
  left join public.report_form_versions v on v.id = s.version_id
  join public.tasks t on t.id = s.task_id
  where (s.template_id = p_template_id or v.template_id = p_template_id)
    and (s.organization_id = p_organization_id or s.organization_id is null)
    and t.organization_id = p_organization_id;
  select coalesce(array_agg(distinct task_id), '{}'::uuid[]) into v_snapshot_task_ids
  from public.task_report_form_snapshots
  where organization_id = p_organization_id and id = any(v_snapshot_ids);
  select coalesce(array_agg(id), '{}'::uuid[]) into v_report_ids
  from public.task_reports
  where organization_id = p_organization_id and report_form_snapshot_id = any(v_snapshot_ids);
  select coalesce(array_agg(distinct task_id), '{}'::uuid[]) into v_report_task_ids
  from public.task_reports
  where id = any(v_report_ids) and organization_id = p_organization_id;

  if exists (
    select 1 from public.task_report_form_snapshots s
    join public.tasks t on t.id = s.task_id
    left join public.report_form_versions v on v.id = s.version_id
    where (s.template_id = p_template_id or v.template_id = p_template_id)
      and ((s.organization_id is not null and s.organization_id <> p_organization_id)
        or t.organization_id <> p_organization_id)
    union all
    select 1 from public.task_reports r
    join public.tasks t on t.id = r.task_id
    where r.report_form_snapshot_id = any(v_snapshot_ids)
      and (r.organization_id <> p_organization_id or t.organization_id <> p_organization_id)
    union all
    select 1 from public.task_report_drafts d
    join public.tasks t on t.id = d.task_id
    where d.snapshot_id = any(v_snapshot_ids) and t.organization_id <> p_organization_id
    union all
    select 1 from public.task_report_fields f
    join public.tasks t on t.id = f.task_id
    where f.source_snapshot_id = any(v_snapshot_ids) and t.organization_id <> p_organization_id
    union all
    select 1 from public.task_report_signature_attachments a
    join public.tasks t on t.id = a.task_id
    where (a.report_form_snapshot_id = any(v_snapshot_ids) or a.report_id = any(v_report_ids))
      and t.organization_id <> p_organization_id
    union all
    select 1 from public.tasks t
    where t.report_form_snapshot_id = any(v_snapshot_ids)
      and t.organization_id <> p_organization_id
    union all
    select 1 from public.employee_dynamic_reports
    where template_id = p_template_id and organization_id <> p_organization_id
    union all
    select 1 from public.report_submissions
    where form_id = p_template_id and organization_id <> p_organization_id
  ) then
    raise exception using errcode = '23514', message = 'report_template_has_cross_organization_dependents';
  end if;

  insert into public.permanent_deletion_runs(requested_by, entity_type, entity_id, affected_task_ids)
  values (
    auth.uid(), 'report_template', p_template_id,
    coalesce(v_snapshot_task_ids, '{}'::uuid[]) || coalesce(v_report_task_ids, '{}'::uuid[])
  )
  returning id into v_run_id;
  perform set_config('app.permanent_delete_run_id', v_run_id::text, true);
  perform set_config('app.permanent_delete_entity_type', 'report_template', true);
  perform set_config('app.permanent_delete_entity_id', p_template_id::text, true);
  perform set_config('app.allow_employee_delete', 'on', true);

  delete from public.notifications n
  where n.organization_id = p_organization_id
    and n.id in (
      select r.notification_id from public.pending_report_review_reminders r
      where r.report_id = any(v_report_ids) and r.notification_id is not null
    );
  delete from public.pending_report_review_reminders
  where report_id = any(v_report_ids);
  delete from public.task_report_signature_attachments
  where report_form_snapshot_id = any(v_snapshot_ids) or report_id = any(v_report_ids);
  delete from public.task_reports
  where id = any(v_report_ids) and organization_id = p_organization_id;
  update public.tasks t
  set status = case when t.status::text in ('report_submitted','completed_approved')
                    then 'in_progress'::public.task_status else t.status end,
      report_submitted_at = null,
      approved_at = null,
      updated_at = now()
  where t.id = any(v_report_task_ids) and t.organization_id = p_organization_id
    and not exists (select 1 from public.task_reports remaining where remaining.task_id = t.id);
  delete from public.report_submissions
  where organization_id = p_organization_id and form_id = p_template_id;
  delete from public.employee_dynamic_reports
  where organization_id = p_organization_id and template_id = p_template_id;
  delete from public.task_report_fields
  where source_snapshot_id = any(v_snapshot_ids);
  update public.tasks set report_form_snapshot_id = null
  where organization_id = p_organization_id and report_form_snapshot_id = any(v_snapshot_ids);
  update public.tasks t
  set report_required = false
  where t.organization_id = p_organization_id
    and t.id = any(v_snapshot_task_ids)
    and not exists (
      select 1 from public.task_report_form_snapshots remaining
      where remaining.task_id = t.id and remaining.id <> all(v_snapshot_ids)
    )
    and not exists (select 1 from public.task_report_fields f where f.task_id = t.id);
  delete from public.task_report_form_snapshots
  where id = any(v_snapshot_ids)
    and (organization_id = p_organization_id or organization_id is null)
    and exists (
      select 1 from public.tasks t
      where t.id = task_report_form_snapshots.task_id
        and t.organization_id = p_organization_id
    );

  if to_regclass('public.task_template_report_forms') is not null then
    execute 'delete from public.task_template_report_forms where version_id in (select id from public.report_form_versions where template_id = $1)'
      using p_template_id;
  end if;
  delete from public.report_form_versions
  where template_id = p_template_id;
  delete from public.report_form_templates
  where id = p_template_id and organization_id = p_organization_id;
  return p_template_id;
end;
$$;

create or replace function public.delete_notification(p_notification_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  deleted_count integer;
  v_run_id uuid;
begin
  if not exists (
    select 1 from public.notifications
    where id = p_notification_id and recipient_user_id = auth.uid()
  ) then
    return false;
  end if;
  insert into public.permanent_deletion_runs(requested_by, entity_type, entity_id)
  values (auth.uid(), 'notification', p_notification_id)
  returning id into v_run_id;
  perform set_config('app.permanent_delete_run_id', v_run_id::text, true);
  perform set_config('app.permanent_delete_entity_type', 'notification', true);
  perform set_config('app.permanent_delete_entity_id', p_notification_id::text, true);
  delete from public.pending_report_review_reminders
  where notification_id = p_notification_id
    and recipient_user_id = auth.uid();
  delete from public.notifications
  where id = p_notification_id and recipient_user_id = auth.uid();
  get diagnostics deleted_count = row_count;
  return deleted_count = 1;
end;
$$;

create or replace function public.delete_task_report_draft_attachment(
  p_task_id uuid,
  p_snapshot_id uuid,
  p_field_key text,
  p_attachment_id uuid
) returns uuid
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_org uuid;
  v_assignee uuid;
  v_draft_owner uuid;
  v_uploaded_by uuid;
  v_storage_path text;
  v_run_id uuid;
  v_in_selected_draft boolean;
  v_referenced_elsewhere boolean;
begin
  if auth.uid() is null then
    raise exception using errcode = '42501', message = 'not_authenticated';
  end if;
  select organization_id, assigned_to into v_org, v_assignee
  from public.tasks where id = p_task_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'task_not_found';
  end if;
  if v_assignee is distinct from auth.uid()
     and not public.management_role_allowed(v_org) then
    raise exception using errcode = '42501', message = 'task_report_attachment_forbidden';
  end if;
  if exists (
    select 1 from public.task_reports
    where task_id = p_task_id and report_form_snapshot_id = p_snapshot_id
      and status in ('submitted', 'approved')
  ) then
    raise exception using errcode = '42501', message = 'report_draft_locked_after_submission';
  end if;
  if not exists (
    select 1 from public.task_report_form_snapshots s
    cross join lateral jsonb_array_elements(s.schema) field(value)
    where s.id = p_snapshot_id and s.task_id = p_task_id
      and (s.organization_id = v_org or s.organization_id is null)
      and field.value->>'key' = p_field_key
      and field.value->>'type' in ('attachment', 'file', 'image', 'multi_image')
  ) then
    raise exception using errcode = '22023', message = 'report_attachment_field_invalid';
  end if;
  select storage_path, uploaded_by into v_storage_path, v_uploaded_by
  from public.task_attachments
  where id = p_attachment_id and task_id = p_task_id
    and report_id is null and execution_step_id is null;
  if not found then
    raise exception using errcode = 'P0002', message = 'report_attachment_not_found';
  end if;

  v_draft_owner := coalesce(v_assignee, auth.uid());
  select exists (
    select 1 from public.task_report_drafts d
    cross join lateral jsonb_array_elements(
      case when jsonb_typeof(d.values->p_field_key) = 'array'
        then d.values->p_field_key else '[]'::jsonb end
    ) item(value)
    where d.task_id = p_task_id and d.snapshot_id = p_snapshot_id
      and d.employee_id = v_draft_owner
      and item.value->>'id' = p_attachment_id::text
  ) into v_in_selected_draft;
  select exists (
    select 1 from public.task_report_drafts d
    cross join lateral jsonb_each(coalesce(d.values, '{}'::jsonb)) field(key, value)
    cross join lateral jsonb_array_elements(
      case when jsonb_typeof(field.value) = 'array'
        then field.value else '[]'::jsonb end
    ) item(value)
    where d.task_id = p_task_id
      and item.value->>'id' = p_attachment_id::text
      and (d.snapshot_id <> p_snapshot_id
        or d.employee_id <> v_draft_owner
        or field.key <> p_field_key)
  ) or exists (
    select 1 from public.task_reports r
    where r.task_id = p_task_id
      and r.values::text like '%' || p_attachment_id::text || '%'
  ) into v_referenced_elsewhere;
  if v_referenced_elsewhere or
     (not v_in_selected_draft and v_uploaded_by is distinct from auth.uid()) then
    raise exception using errcode = '23514', message = 'report_attachment_not_in_selected_draft';
  end if;

  update public.task_report_drafts d
  set values = jsonb_set(
    d.values,
    array[p_field_key],
    coalesce((
      select jsonb_agg(item.value order by item.ordinality)
      from jsonb_array_elements(d.values->p_field_key) with ordinality item(value, ordinality)
      where item.value->>'id' is distinct from p_attachment_id::text
    ), '[]'::jsonb),
    true
  ), updated_at = now()
  where d.task_id = p_task_id and d.snapshot_id = p_snapshot_id
    and d.employee_id = v_draft_owner
    and jsonb_typeof(d.values->p_field_key) = 'array'
    and exists (
      select 1 from jsonb_array_elements(d.values->p_field_key) item(value)
      where item.value->>'id' = p_attachment_id::text
    );

  insert into public.permanent_deletion_runs(
    requested_by, entity_type, entity_id, affected_task_ids
  ) values (auth.uid(), 'task_attachment', p_attachment_id, array[p_task_id])
  returning id into v_run_id;
  perform set_config('app.permanent_delete_run_id', v_run_id::text, true);
  perform set_config('app.permanent_delete_entity_type', 'task_attachment', true);
  perform set_config('app.permanent_delete_entity_id', p_attachment_id::text, true);
  delete from public.task_attachments
  where id = p_attachment_id and task_id = p_task_id
    and report_id is null and execution_step_id is null;
  return p_attachment_id;
end;
$$;

-- A Storage path may also be present in JSON report values or a contract field.
-- This check is invoked only for paths already queued by a current deletion run.
create or replace function public.permanent_storage_path_is_referenced(
  p_bucket_id text,
  p_object_path text
) returns boolean
language sql
stable
security definer
set search_path = public, pg_catalog
as $$
  select case
    when p_bucket_id = 'task-attachments' then
      exists (select 1 from public.task_attachments where storage_path = p_object_path)
      or exists (select 1 from public.employee_contracts
        where document_path ilike '%/storage/v1/object/%/task-attachments/' || p_object_path || '%'
           or document_path like 'task-attachments/' || p_object_path || '%')
      or exists (select 1 from public.task_reports where values::text like '%' || p_object_path || '%')
      or exists (select 1 from public.task_report_drafts where values::text like '%' || p_object_path || '%')
      or exists (select 1 from public.employee_dynamic_reports where values::text like '%' || p_object_path || '%')
      or exists (select 1 from public.employee_role_reports where values::text like '%' || p_object_path || '%')
      or exists (select 1 from public.report_submissions where answers::text like '%' || p_object_path || '%')
    when p_bucket_id = 'organization-branding' then
      exists (select 1 from public.organizations
        where settings #>> '{branding,logo_url}' ilike '%/organization-branding/' || p_object_path || '%')
      or exists (select 1 from public.employee_contracts
        where document_path ilike '%/storage/v1/object/%/organization-branding/' || p_object_path || '%'
           or document_path like 'organization-branding/' || p_object_path || '%')
    else true
end;
$$;

-- Atomically verify the final reference set and tombstone the path while
-- holding the same advisory lock used by writes and deletion enqueueing.
create or replace function public.claim_permanent_storage_cleanup(
  p_run_id uuid,
  p_bucket_id text,
  p_object_path text
) returns boolean
language plpgsql
security definer
set search_path = public, pg_catalog
as $$
begin
  if p_bucket_id not in ('task-attachments', 'organization-branding')
     or p_object_path is null or btrim(p_object_path) = '' then
    return false;
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_bucket_id || ':' || p_object_path, 0));
  if not exists (
    select 1 from public.storage_cleanup_jobs j
    where j.run_id = p_run_id and j.bucket_id = p_bucket_id and j.object_path = p_object_path
  ) then
    return false;
  end if;
  if public.permanent_storage_path_is_referenced(p_bucket_id, p_object_path) then
    return false;
  end if;
  insert into public.permanent_storage_path_tombstones(bucket_id, object_path, run_id)
  values (p_bucket_id, p_object_path, p_run_id)
  on conflict (bucket_id, object_path) do nothing;
  return true;
end;
$$;

create or replace function public.list_pending_permanent_deletion_runs()
returns table(
  run_id uuid,
  entity_type text,
  entity_id uuid,
  task_ids uuid[],
  affected_task_ids uuid[]
)
language sql
security definer
set search_path = public, auth
as $$
  select r.id, r.entity_type, r.entity_id, r.task_ids, r.affected_task_ids
  from public.permanent_deletion_runs r
  where auth.uid() is not null and r.requested_by = auth.uid()
  order by r.created_at asc
  limit 100;
$$;

-- Storage uploads and upserts write storage.objects outside the application's
-- reference tables. Serialize them with the cleanup claim so a path cannot be
-- recreated after its final reference check and before the Storage API remove.
create or replace function public.guard_permanent_storage_object_write()
returns trigger
language plpgsql
security definer
set search_path = public, pg_catalog
as $$
begin
  if new.bucket_id in ('task-attachments', 'organization-branding') then
    perform pg_advisory_xact_lock(
      hashtextextended(new.bucket_id || ':' || new.name, 0)
    );
    if exists (
      select 1 from public.storage_cleanup_jobs j
      where j.bucket_id = new.bucket_id and j.object_path = new.name
    ) or exists (
      select 1 from public.permanent_storage_path_tombstones t
      where t.bucket_id = new.bucket_id and t.object_path = new.name
    ) then
      raise exception using errcode = '23514',
        message = 'storage_path_is_being_permanently_deleted';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists guard_permanent_storage_object_write on storage.objects;
create trigger guard_permanent_storage_object_write
before insert or update on storage.objects
for each row execute function public.guard_permanent_storage_object_write();

revoke all on function public.enqueue_permanent_storage_cleanup(text,text,text,uuid) from public, anon, authenticated;
revoke all on function public.queue_task_attachment_storage_cleanup() from public, anon, authenticated;
revoke all on function public.queue_employee_contract_storage_cleanup() from public, anon, authenticated;
revoke all on function public.queue_organization_logo_storage_cleanup() from public, anon, authenticated;
revoke all on function public.auth_user_has_public_references(uuid) from public, anon, authenticated;
revoke all on function public.admin_delete_task(uuid,uuid) from public, anon;
revoke all on function public.admin_delete_report(uuid,uuid) from public, anon;
revoke all on function public.admin_delete_branch(uuid,uuid) from public, anon;
revoke all on function public.admin_delete_employee_record(uuid,uuid) from public, anon;
revoke all on function public.admin_delete_report_template(uuid,uuid) from public, anon;
revoke all on function public.delete_notification(uuid) from public, anon;
revoke all on function public.delete_task_report_draft_attachment(uuid,uuid,text,uuid) from public, anon;
revoke all on function public.permanent_storage_path_is_referenced(text,text) from public, anon, authenticated;
revoke all on function public.claim_permanent_storage_cleanup(uuid,text,text) from public, anon, authenticated;
revoke all on function public.guard_permanent_storage_object_write() from public, anon, authenticated;
revoke all on function public.list_pending_permanent_deletion_runs() from public, anon;
grant execute on function public.admin_delete_task(uuid,uuid) to authenticated;
grant execute on function public.admin_delete_report(uuid,uuid) to authenticated;
grant execute on function public.admin_delete_branch(uuid,uuid) to authenticated;
grant execute on function public.admin_delete_employee_record(uuid,uuid) to authenticated;
grant execute on function public.admin_delete_report_template(uuid,uuid) to authenticated;
grant execute on function public.delete_notification(uuid) to authenticated;
grant execute on function public.delete_task_report_draft_attachment(uuid,uuid,text,uuid) to authenticated;
grant execute on function public.permanent_storage_path_is_referenced(text,text) to service_role;
grant execute on function public.claim_permanent_storage_cleanup(uuid,text,text) to service_role;
grant execute on function public.list_pending_permanent_deletion_runs() to authenticated;

commit;
