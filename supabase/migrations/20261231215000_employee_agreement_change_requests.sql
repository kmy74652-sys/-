-- Employee-approved change requests for accepted work agreements.
-- Accepted agreements are never physically deleted; deletion is a reversible/audited revocation.

create table if not exists public.employee_agreement_change_requests (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  agreement_id uuid not null references public.employee_agreements(id) on delete cascade,
  base_version_id uuid not null references public.employee_agreement_versions(id) on delete restrict,
  proposed_version_id uuid references public.employee_agreement_versions(id) on delete restrict,
  request_type text not null check (request_type in ('amendment','revocation','deletion')),
  status text not null default 'pending_employee' check (status in ('pending_employee','approved','rejected','cancelled')),
  requested_by uuid not null references auth.users(id),
  request_note text,
  employee_note text,
  proposed_effective_from date,
  proposed_effective_to date,
  responded_by uuid references auth.users(id),
  requested_at timestamptz not null default now(),
  responded_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (request_note is null or length(request_note) <= 2000),
  check (employee_note is null or length(employee_note) <= 2000),
  check (proposed_effective_to is null or proposed_effective_from is null or proposed_effective_to >= proposed_effective_from),
  check ((request_type = 'amendment' and proposed_version_id is not null and proposed_effective_from is not null)
      or (request_type <> 'amendment' and proposed_version_id is null))
);

create index if not exists employee_agreement_change_requests_agreement_idx
  on public.employee_agreement_change_requests (agreement_id, requested_at desc);
create index if not exists employee_agreement_change_requests_member_idx
  on public.employee_agreement_change_requests (organization_id, status, requested_at desc);
create unique index if not exists employee_agreement_one_pending_change_idx
  on public.employee_agreement_change_requests (agreement_id)
  where status = 'pending_employee';

alter table public.employee_agreement_change_requests enable row level security;
revoke all on public.employee_agreement_change_requests from public, anon;
grant select on public.employee_agreement_change_requests to authenticated;
revoke insert, update, delete on public.employee_agreement_change_requests from authenticated;

-- Membership is resolved through the parent agreement; it is not duplicated here.
create policy employee_agreement_change_requests_read on public.employee_agreement_change_requests
for select to authenticated using (
  public.employee_agreement_can(organization_id, 'employee_agreements.read_all', null::uuid)
  or public.employee_agreement_can(organization_id, 'employee_agreements.manage', null::uuid)
  or exists (
    select 1 from public.employee_agreements a
    join public.organization_memberships m on m.id = a.membership_id
    where a.id = employee_agreement_change_requests.agreement_id
      and m.organization_id = employee_agreement_change_requests.organization_id
      and m.user_id = auth.uid()
      and m.is_active
  )
);

-- Managers who can manage agreements must also be able to load their records and approvals.
drop policy if exists employee_agreements_select_scoped on public.employee_agreements;
create policy employee_agreements_select_scoped on public.employee_agreements for select to authenticated using (
  public.employee_agreement_can(organization_id, 'employee_agreements.read_all', null::uuid)
  or public.employee_agreement_can(organization_id, 'employee_agreements.manage', null::uuid)
  or (exists (
        select 1 from public.organization_memberships m
        where m.id = membership_id and m.organization_id = employee_agreements.organization_id
          and m.user_id = auth.uid() and m.is_active
      ) and status not in ('draft','pending_approval'))
);

drop policy if exists employee_agreement_versions_select_scoped on public.employee_agreement_versions;
create policy employee_agreement_versions_select_scoped on public.employee_agreement_versions for select to authenticated using (
  exists (
    select 1 from public.employee_agreements a
    where a.id = agreement_id and (
      public.employee_agreement_can(a.organization_id, 'employee_agreements.read_all', null::uuid)
      or public.employee_agreement_can(a.organization_id, 'employee_agreements.manage', null::uuid)
      or (exists (
            select 1 from public.organization_memberships m
            where m.id = a.membership_id and m.organization_id = a.organization_id
              and m.user_id = auth.uid() and m.is_active
          ) and (
            employee_agreement_versions.status = 'published'
            or exists (
              select 1 from public.employee_agreement_change_requests r
              where r.proposed_version_id = employee_agreement_versions.id
                and r.agreement_id = a.id and r.status = 'pending_employee'
            )
          ))
    )
  )
);

drop policy if exists employee_agreement_responses_select_scoped on public.employee_agreement_responses;
create policy employee_agreement_responses_select_scoped on public.employee_agreement_responses for select to authenticated using (
  public.employee_agreement_can(organization_id, 'employee_agreements.read_all', null::uuid)
  or public.employee_agreement_can(organization_id, 'employee_agreements.manage', null::uuid)
  or membership_id in (
    select m.id from public.organization_memberships m
    where m.organization_id = employee_agreement_responses.organization_id
      and m.user_id = auth.uid() and m.is_active
  )
);

drop policy if exists employee_agreement_approvals_read on public.employee_agreement_approvals;
create policy employee_agreement_approvals_read on public.employee_agreement_approvals for select to authenticated using (
  public.employee_agreement_can(organization_id, 'employee_agreements.read_all', null::uuid)
  or public.employee_agreement_can(organization_id, 'employee_agreements.manage', null::uuid)
  or exists (
    select 1 from public.organization_memberships m
    where m.id = membership_id and m.organization_id = employee_agreement_approvals.organization_id
      and m.user_id = auth.uid() and m.is_active
  )
);

alter table public.employee_agreement_audit_log
  drop constraint if exists employee_agreement_audit_log_action_check;
alter table public.employee_agreement_audit_log
  add constraint employee_agreement_audit_log_action_check
  check (action in (
    'created','updated','submitted_for_approval','published','accepted','rejected',
    'superseded','revoked','manager_approved','employee_approved',
    'approval_cancelled','change_requested','change_approved','change_rejected','change_cancelled'
  ));

create or replace function public.update_employee_agreement_draft(
  p_agreement_id uuid,
  p_title text,
  p_terms jsonb,
  p_effective_from date,
  p_effective_to date default null
) returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare
  v_user uuid := auth.uid();
  v_a public.employee_agreements%rowtype;
  v_v public.employee_agreement_versions%rowtype;
  v_hash text;
begin
  select * into v_a from public.employee_agreements where id=p_agreement_id for update;
  if not found or v_user is null or not public.employee_agreement_can(v_a.organization_id,'employee_agreements.manage',null::uuid) then
    raise exception using errcode='42501', message='agreement_manage_denied';
  end if;
  if v_a.status <> 'draft' then raise exception using errcode='22023', message='agreement_must_be_draft'; end if;
  if p_terms is null or jsonb_typeof(p_terms) <> 'object' then raise exception using errcode='22023', message='agreement_terms_must_be_object'; end if;
  if length(trim(coalesce(p_title,''))) not between 2 and 180 or p_effective_from is null or (p_effective_to is not null and p_effective_to < p_effective_from) then
    raise exception using errcode='22023', message='invalid_agreement_draft';
  end if;
  select * into v_v from public.employee_agreement_versions where id=v_a.current_version_id and agreement_id=v_a.id for update;
  if not found or v_v.status <> 'draft' then raise exception using errcode='22023', message='agreement_draft_version_missing'; end if;
  v_hash := md5(trim(p_title) || '|' || p_terms::text || '|' || p_effective_from::text || '|' || coalesce(p_effective_to::text,''));
  update public.employee_agreement_versions
  set title=trim(p_title),terms=p_terms,
      responsibilities=case when jsonb_typeof(p_terms->'responsibilities')='array' then p_terms->'responsibilities' else '[]'::jsonb end,
      content_hash=v_hash
  where id=v_v.id;
  update public.employee_agreements set title=trim(p_title),effective_from=p_effective_from,effective_to=p_effective_to,updated_by=v_user,updated_at=now() where id=v_a.id;
  insert into public.employee_agreement_audit_log(organization_id,agreement_id,version_id,membership_id,actor_user_id,action,from_status,to_status,content_hash,metadata)
  values(v_a.organization_id,v_a.id,v_v.id,v_a.membership_id,v_user,'updated','draft','draft',v_hash,jsonb_build_object('draft_version',v_v.version_no));
  return jsonb_build_object('agreement_id',v_a.id,'version_id',v_v.id,'status','draft');
end; $$;

create or replace function public.archive_unaccepted_employee_agreement(p_agreement_id uuid, p_note text default null)
returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=auth.uid(); v_a public.employee_agreements%rowtype;
begin
  select * into v_a from public.employee_agreements where id=p_agreement_id for update;
  if not found or v_user is null or not public.employee_agreement_can(v_a.organization_id,'employee_agreements.manage',null::uuid) then
    raise exception using errcode='42501', message='agreement_manage_denied';
  end if;
  if v_a.status not in ('draft','pending_approval','published','rejected') then
    raise exception using errcode='22023', message='accepted_agreement_requires_employee_request';
  end if;
  update public.employee_agreements set status='revoked',updated_by=v_user,updated_at=now() where id=v_a.id;
  insert into public.employee_agreement_audit_log(organization_id,agreement_id,version_id,membership_id,actor_user_id,action,from_status,to_status,metadata)
  values(v_a.organization_id,v_a.id,v_a.current_version_id,v_a.membership_id,v_user,'revoked',v_a.status,'revoked',jsonb_build_object('soft_archive',true,'note',left(coalesce(p_note,''),2000)));
  return jsonb_build_object('agreement_id',v_a.id,'status','revoked','archived',true);
end; $$;

create or replace function public.cancel_employee_agreement_approval(p_agreement_id uuid, p_note text default null)
returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=auth.uid(); v_a public.employee_agreements%rowtype;
begin
  select * into v_a from public.employee_agreements where id=p_agreement_id for update;
  if not found or v_user is null or not public.employee_agreement_can(v_a.organization_id,'employee_agreements.manage',null::uuid) then
    raise exception using errcode='42501', message='agreement_manage_denied';
  end if;
  if v_a.status <> 'pending_approval' then raise exception using errcode='22023', message='agreement_not_pending_approval'; end if;
  update public.employee_agreements set status='draft',updated_by=v_user,updated_at=now() where id=v_a.id;
  insert into public.employee_agreement_audit_log(organization_id,agreement_id,version_id,membership_id,actor_user_id,action,from_status,to_status,metadata)
  values(v_a.organization_id,v_a.id,v_a.current_version_id,v_a.membership_id,v_user,'approval_cancelled',v_a.status,'draft',jsonb_build_object('note',left(coalesce(p_note,''),2000)));
  return jsonb_build_object('agreement_id',v_a.id,'status','draft');
end; $$;

create or replace function public.request_employee_agreement_change(
  p_agreement_id uuid,
  p_request_type text,
  p_title text default null,
  p_terms jsonb default null,
  p_effective_from date default null,
  p_effective_to date default null,
  p_note text default null
) returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare
  v_user uuid:=auth.uid();
  v_a public.employee_agreements%rowtype;
  v_v public.employee_agreement_versions%rowtype;
  v_new_version uuid;
  v_next_no integer;
  v_hash text;
  v_request uuid;
begin
  select * into v_a from public.employee_agreements where id=p_agreement_id for update;
  if not found or v_user is null or not public.employee_agreement_can(v_a.organization_id,'employee_agreements.manage',null::uuid) then
    raise exception using errcode='42501', message='agreement_manage_denied';
  end if;
  if v_a.status <> 'accepted' then raise exception using errcode='22023', message='employee_accepted_agreement_required'; end if;
  if p_request_type not in ('amendment','revocation','deletion') then raise exception using errcode='22023', message='invalid_agreement_change_type'; end if;
  if exists(select 1 from public.employee_agreement_change_requests r where r.agreement_id=v_a.id and r.status='pending_employee') then
    raise exception using errcode='23505', message='agreement_change_already_pending';
  end if;
  if p_request_type='amendment' then
    if p_terms is null or jsonb_typeof(p_terms) <> 'object' or length(trim(coalesce(p_title,''))) not between 2 and 180 or p_effective_from is null or (p_effective_to is not null and p_effective_to < p_effective_from) then
      raise exception using errcode='22023', message='invalid_agreement_amendment';
    end if;
    select * into v_v from public.employee_agreement_versions where id=v_a.current_version_id and agreement_id=v_a.id for update;
    if not found then raise exception using errcode='22023', message='agreement_version_missing'; end if;
    v_next_no := greatest(v_a.current_version_no, v_v.version_no) + 1;
    v_hash := md5(trim(p_title) || '|' || p_terms::text || '|' || p_effective_from::text || '|' || coalesce(p_effective_to::text,''));
    insert into public.employee_agreement_versions(agreement_id,organization_id,version_no,title,terms,content_hash,created_by,responsibilities)
    values(v_a.id,v_a.organization_id,v_next_no,trim(p_title),p_terms,v_hash,v_user,
      case when jsonb_typeof(p_terms->'responsibilities')='array' then p_terms->'responsibilities' else '[]'::jsonb end)
    returning id into v_new_version;
  elsif p_title is not null or p_terms is not null or p_effective_from is not null or p_effective_to is not null then
    raise exception using errcode='22023', message='unexpected_amendment_payload';
  end if;
  insert into public.employee_agreement_change_requests(organization_id,agreement_id,base_version_id,proposed_version_id,request_type,requested_by,request_note,proposed_effective_from,proposed_effective_to)
  values(v_a.organization_id,v_a.id,v_a.current_version_id,v_new_version,p_request_type,v_user,nullif(trim(p_note),''),p_effective_from,p_effective_to)
  returning id into v_request;
  insert into public.employee_agreement_audit_log(organization_id,agreement_id,version_id,membership_id,actor_user_id,action,from_status,to_status,content_hash,metadata)
  values(v_a.organization_id,v_a.id,coalesce(v_new_version,v_a.current_version_id),v_a.membership_id,v_user,'change_requested','accepted','accepted',v_hash,
    jsonb_build_object('request_id',v_request,'request_type',p_request_type,'note',left(coalesce(p_note,''),2000)));
  return jsonb_build_object('agreement_id',v_a.id,'request_id',v_request,'proposed_version_id',v_new_version,'status','pending_employee');
end; $$;

create or replace function public.respond_employee_agreement_change_request(
  p_request_id uuid,
  p_decision text,
  p_note text default null
) returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare
  v_user uuid:=auth.uid();
  v_r public.employee_agreement_change_requests%rowtype;
  v_a public.employee_agreements%rowtype;
  v_new public.employee_agreement_versions%rowtype;
  v_old public.employee_agreement_versions%rowtype;
  v_member_id uuid;
begin
  if v_user is null or p_decision not in ('approved','rejected') then raise exception using errcode='22023', message='invalid_agreement_change_decision'; end if;
  select * into v_r from public.employee_agreement_change_requests where id=p_request_id for update;
  if not found or v_r.status <> 'pending_employee' then raise exception using errcode='22023', message='agreement_change_not_pending'; end if;
  select * into v_a from public.employee_agreements where id=v_r.agreement_id for update;
  select m.id into v_member_id from public.organization_memberships m where m.id=v_a.membership_id and m.organization_id=v_a.organization_id and m.user_id=v_user and m.is_active;
  if v_member_id is null then raise exception using errcode='42501', message='agreement_change_response_denied'; end if;
  if v_a.status <> 'accepted' or v_a.current_version_id <> v_r.base_version_id then raise exception using errcode='22023', message='agreement_changed_since_request'; end if;
  update public.employee_agreement_change_requests set status=p_decision,employee_note=nullif(trim(p_note),''),responded_by=v_user,responded_at=now(),updated_at=now() where id=v_r.id;
  if p_decision='approved' and v_r.request_type='amendment' then
    select * into v_new from public.employee_agreement_versions where id=v_r.proposed_version_id and agreement_id=v_a.id and status='draft' for update;
    select * into v_old from public.employee_agreement_versions where id=v_a.current_version_id and agreement_id=v_a.id for update;
    if not found or v_new.id is null then raise exception using errcode='22023', message='agreement_amendment_version_missing'; end if;
    update public.employee_agreement_versions set status='superseded' where id=v_old.id and status='published';
    update public.employee_agreement_versions set status='published',published_by=v_r.requested_by,published_at=now() where id=v_new.id;
    update public.employee_agreements set current_version_id=v_new.id,current_version_no=v_new.version_no,title=v_new.title,effective_from=v_r.proposed_effective_from,effective_to=v_r.proposed_effective_to,status='accepted',updated_by=v_user,updated_at=now() where id=v_a.id;
    insert into public.employee_agreement_responses(agreement_id,version_id,organization_id,membership_id,response,note,responded_by)
    values(v_a.id,v_new.id,v_a.organization_id,v_a.membership_id,'accepted',nullif(trim(p_note),''),v_user)
    on conflict(version_id,membership_id) do update set response='accepted',note=excluded.note,responded_by=excluded.responded_by,responded_at=now();
    insert into public.employee_agreement_approvals(organization_id,agreement_id,version_id,membership_id,employee_status,manager_status,employee_note,manager_note,employee_approved_by,manager_approved_by,employee_approved_at,manager_approved_at)
    values(v_a.organization_id,v_a.id,v_new.id,v_a.membership_id,'approved','approved',nullif(trim(p_note),''),v_r.request_note,v_user,v_r.requested_by,now(),v_r.requested_at)
    on conflict(version_id,membership_id) do update set employee_status='approved',manager_status='approved',employee_note=excluded.employee_note,manager_note=excluded.manager_note,employee_approved_by=v_user,manager_approved_by=v_r.requested_by,employee_approved_at=now(),manager_approved_at=v_r.requested_at,updated_at=now();
  elsif p_decision='approved' and v_r.request_type in ('revocation','deletion') then
    update public.employee_agreements set status='revoked',updated_by=v_user,updated_at=now() where id=v_a.id;
  elsif p_decision='rejected' and v_r.proposed_version_id is not null then
    update public.employee_agreement_versions set status='superseded' where id=v_r.proposed_version_id and status='draft';
  end if;
  insert into public.employee_agreement_audit_log(organization_id,agreement_id,version_id,membership_id,actor_user_id,action,from_status,to_status,content_hash,metadata)
  values(v_a.organization_id,v_a.id,coalesce(v_r.proposed_version_id,v_r.base_version_id),v_a.membership_id,v_user,
    case when p_decision='approved' and v_r.request_type in ('revocation','deletion') then 'revoked' when p_decision='approved' then 'change_approved' else 'change_rejected' end,
    'accepted',case when p_decision='approved' and v_r.request_type in ('revocation','deletion') then 'revoked' else 'accepted' end,
    (select content_hash from public.employee_agreement_versions where id=coalesce(v_r.proposed_version_id,v_r.base_version_id)),
    jsonb_build_object('request_id',v_r.id,'request_type',v_r.request_type,'decision',p_decision,'note',left(coalesce(p_note,''),2000)));
  return jsonb_build_object('agreement_id',v_a.id,'request_id',v_r.id,'request_status',p_decision,
    'agreement_status',(select status from public.employee_agreements where id=v_a.id));
end; $$;

create or replace function public.cancel_employee_agreement_change_request(p_request_id uuid, p_note text default null)
returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare v_user uuid:=auth.uid(); v_r public.employee_agreement_change_requests%rowtype; v_a public.employee_agreements%rowtype;
begin
  select * into v_r from public.employee_agreement_change_requests where id=p_request_id for update;
  if not found or v_r.status <> 'pending_employee' then raise exception using errcode='22023', message='agreement_change_not_pending'; end if;
  select * into v_a from public.employee_agreements where id=v_r.agreement_id for update;
  if v_user is null or not public.employee_agreement_can(v_a.organization_id,'employee_agreements.manage',null::uuid) or v_r.requested_by <> v_user then
    raise exception using errcode='42501', message='agreement_change_cancel_denied';
  end if;
  update public.employee_agreement_change_requests set status='cancelled',employee_note=nullif(trim(p_note),''),responded_by=v_user,responded_at=now(),updated_at=now() where id=v_r.id;
  if v_r.proposed_version_id is not null then update public.employee_agreement_versions set status='superseded' where id=v_r.proposed_version_id and status='draft'; end if;
  insert into public.employee_agreement_audit_log(organization_id,agreement_id,version_id,membership_id,actor_user_id,action,from_status,to_status,metadata)
  values(v_a.organization_id,v_a.id,coalesce(v_r.proposed_version_id,v_r.base_version_id),v_a.membership_id,v_user,'change_cancelled','accepted','accepted',jsonb_build_object('request_id',v_r.id,'note',left(coalesce(p_note,''),2000)));
  return jsonb_build_object('request_id',v_r.id,'status','cancelled');
end; $$;

revoke all on function public.update_employee_agreement_draft(uuid,text,jsonb,date,date) from public,anon,authenticated;
revoke all on function public.archive_unaccepted_employee_agreement(uuid,text) from public,anon,authenticated;
revoke all on function public.cancel_employee_agreement_approval(uuid,text) from public,anon,authenticated;
revoke all on function public.request_employee_agreement_change(uuid,text,text,jsonb,date,date,text) from public,anon,authenticated;
revoke all on function public.respond_employee_agreement_change_request(uuid,text,text) from public,anon,authenticated;
revoke all on function public.cancel_employee_agreement_change_request(uuid,text) from public,anon,authenticated;
grant execute on function public.update_employee_agreement_draft(uuid,text,jsonb,date,date) to authenticated;
grant execute on function public.archive_unaccepted_employee_agreement(uuid,text) to authenticated;
grant execute on function public.cancel_employee_agreement_approval(uuid,text) to authenticated;
grant execute on function public.request_employee_agreement_change(uuid,text,text,jsonb,date,date,text) to authenticated;
grant execute on function public.respond_employee_agreement_change_request(uuid,text,text) to authenticated;
grant execute on function public.cancel_employee_agreement_change_request(uuid,text) to authenticated;
