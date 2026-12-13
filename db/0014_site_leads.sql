-- =====================================================================
-- CIM CRM — 0014: leads from the college website cim.ac (run after 0013, in its own Run)
--   * crm.site_leads: one row per lead (site form, site chat, Facebook lead ad, consultation booking),
--     its current status as the office set it on cim.ac, and the details that matter for the call.
--   * the person is found by e-mail, else by phone (Israeli 05X / +972 / international, digits compared),
--     so the same human is not created twice; role "visitor", stage "visitor" on platform cim_site.
--   * one "site_lead" / "consult_booked" event per lead on the person's timeline (first time only).
--   * nothing here starts a journey or an e-mail: these people gave a phone number to be called,
--     not consent to marketing (marketing_consent stays false).
--   * crm.ingest: platform "cim_site" is handled here; CIM Online and Novara go through the existing chain unchanged.
-- =====================================================================

create table if not exists crm.site_leads (
  id          uuid primary key default gen_random_uuid(),
  source_ref  text not null unique,                  -- cim_site:form:12 / cim_site:chat:5 / cim_site:fb:<leadgen id> / cim_site:book:3
  kind        text not null check (kind in ('form', 'chat', 'facebook', 'booking')),
  person_id   uuid references crm.people(id) on delete set null,
  full_name   text,
  phone       text,
  email       text,
  program     text,
  campus      text,
  lang        text,
  page        text,
  status      text,                                  -- as on cim.ac: new / contacted / registered / lost (bookings: pending / confirmed / …)
  details     jsonb not null default '{}',           -- chat summary, interest, form name, ad, booking date …
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists site_leads_created on crm.site_leads (created_at desc);
create index if not exists site_leads_person on crm.site_leads (person_id);
alter table crm.site_leads enable row level security;
drop policy if exists staff_read on crm.site_leads;
drop policy if exists owner_write on crm.site_leads;
create policy staff_read on crm.site_leads for select using (crm.is_staff());
create policy owner_write on crm.site_leads for all using (crm.is_owner()) with check (crm.is_owner());
grant select, insert, update, delete on crm.site_leads to authenticated;
grant all on crm.site_leads to service_role;

-- phone → digits with the country code (05X… → 9725X…, +972/00972 → 972…); '' when too short to be a phone
create or replace function crm.norm_phone(ph text) returns text
language sql immutable as $$
  select case when length(d) < 9 then '' when d like '00%' then substr(d, 3) when d like '0%' then '972' || substr(d, 2) else d end
  from (select regexp_replace(coalesce(ph, ''), '\D', '', 'g') d) x
$$;

-- a date from a platform that cannot be read must not stop the whole batch
create or replace function crm.try_ts(v text) returns timestamptz
language plpgsql immutable as $$
begin return nullif(trim(coalesce(v, '')), '')::timestamptz; exception when others then return null; end $$;

-- the person for a lead: by e-mail first, then by phone; created when new
create or replace function crm.site_person(e text, n text, ph text, l text, src text) returns uuid
language plpgsql security definer set search_path = crm, public as $$
declare pid uuid; np text := crm.norm_phone(ph); em text := nullif(lower(trim(coalesce(e, ''))), '');
begin
  if em is not null then select id into pid from crm.people where email = em; end if;
  if pid is null and np <> '' then
    select id into pid from crm.people where deleted_at is null and crm.norm_phone(phone) = np order by created_at limit 1;
  end if;
  if pid is null then
    if em is null and np = '' then return null; end if;
    insert into crm.people (email, full_name, phone, preferred_lang, first_source)
    values (em, nullif(trim(n), ''), nullif(trim(ph), ''), coalesce(crm.to_lang(l), 'en'), src)
    returning id into pid;
  else
    update crm.people set full_name = coalesce(full_name, nullif(trim(n), '')), phone = coalesce(phone, nullif(trim(ph), '')),
                          email = coalesce(email, case when em is not null and not exists (select 1 from crm.people x where x.email = em) then em end)
    where id = pid;
  end if;
  insert into crm.person_roles (person_id, platform, role) values (pid, 'cim_site', 'visitor') on conflict do nothing;
  insert into crm.lifecycle_state (person_id, platform, stage) values (pid, 'cim_site', 'visitor') on conflict do nothing;
  return pid;
end $$;

create or replace function crm.ingest_site(p jsonb) returns jsonb
language plpgsql security definer set search_path = crm, public as $$
declare r jsonb; pid uuid; k text; ref text; n int := 0; fresh int := 0; at timestamptz; existed boolean;
begin
  for r in select * from jsonb_array_elements(coalesce(p->'leads', '[]')) loop
    k := r->>'kind';
    continue when k not in ('form', 'chat', 'facebook', 'booking') or coalesce(r->>'id', '') = '';
    ref := 'cim_site:' || case k when 'form' then 'form' when 'chat' then 'chat' when 'facebook' then 'fb' else 'book' end || ':' || (r->>'id');
    at := coalesce(crm.try_ts(r->>'created_at'), now());
    pid := crm.site_person(r->>'email', r->>'name', r->>'phone', r->>'lang', 'cim_site_' || k);
    existed := exists (select 1 from crm.site_leads where source_ref = ref);
    insert into crm.site_leads (source_ref, kind, person_id, full_name, phone, email, program, campus, lang, page, status, details, created_at, updated_at)
    values (ref, k, pid, nullif(trim(r->>'name'), ''), nullif(trim(r->>'phone'), ''), nullif(lower(trim(r->>'email')), ''),
            nullif(r->>'program', ''), nullif(r->>'campus', ''), nullif(r->>'lang', ''), nullif(r->>'page', ''), nullif(r->>'status', ''),
            coalesce(r->'details', '{}'), at, now())
    on conflict (source_ref) do update set
      person_id = coalesce(excluded.person_id, crm.site_leads.person_id), full_name = coalesce(excluded.full_name, crm.site_leads.full_name),
      phone = coalesce(excluded.phone, crm.site_leads.phone), email = coalesce(excluded.email, crm.site_leads.email),
      program = coalesce(excluded.program, crm.site_leads.program), campus = coalesce(excluded.campus, crm.site_leads.campus),
      status = coalesce(excluded.status, crm.site_leads.status), details = crm.site_leads.details || excluded.details,
      updated_at = case when crm.site_leads.status is distinct from excluded.status or crm.site_leads.details <> crm.site_leads.details || excluded.details
                        then now() else crm.site_leads.updated_at end;
    if not existed then
      fresh := fresh + 1;
      perform crm.log_event_once(pid, 'cim_site', case when k = 'booking' then 'consult_booked' else 'site_lead' end, ref,
        jsonb_build_object('kind', k, 'program', r->>'program', 'campus', r->>'campus', 'page', r->>'page'), at);
    end if;
    n := n + 1;
  end loop;
  insert into crm.audit_log (actor_type, actor, action, details)
  values ('system', 'cim_site-sync', 'ingest', jsonb_build_object('leads', n, 'new', fresh));
  return jsonb_build_object('leads', n, 'new', fresh);
end $$;

-- the entry point: cim.ac here, everything else through the existing chain (unchanged)
alter function crm.ingest(jsonb) rename to ingest_v10;
revoke all on function crm.ingest_v10(jsonb) from public, authenticated, anon;
create or replace function crm.ingest(p jsonb) returns jsonb
language plpgsql security definer set search_path = crm, public as $$
begin
  if jsonb_typeof(p) = 'string' then p := (p #>> '{}')::jsonb; end if;
  if p->>'platform' = 'cim_site' then return crm.ingest_site(p); end if;
  return crm.ingest_v10(p);
end $$;
revoke all on function crm.ingest(jsonb), crm.ingest_site(jsonb), crm.site_person(text, text, text, text, text) from public, authenticated, anon;
grant execute on function crm.ingest(jsonb) to service_role;
