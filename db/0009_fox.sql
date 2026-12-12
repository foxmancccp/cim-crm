-- =====================================================================
-- CIM CRM — 0009: FOX link (informational control + approvals by voice)
--   * FOX (Cloudflare Worker) calls one RPC, public.crm_fox(token, cmd, args), with the public key + a secret FOX token
--   * the owner creates the token once in CIM CRM (Team → FOX link) and pastes it into FOX as CRM_FOX_TOKEN
--   * only a hash of the token is stored; a new token replaces the old one
--   * commands: brief, approvals, decide (approve / reject an approval; the spoken command is the owner's decision)
--   * FOX cannot switch journeys, edit people or see payment card data
-- =====================================================================

create table if not exists crm.fox_keys (
  id         int primary key default 1 check (id = 1),
  hash       text not null,
  created_at timestamptz not null default now(),
  last_used  timestamptz
);
alter table crm.fox_keys enable row level security;   -- no policies: never readable through the API
revoke all on crm.fox_keys from authenticated, anon;

-- the decision itself, shared by the CRM button and FOX
create or replace function crm.decide_core(aid uuid, approve boolean, note text, actor_type text, actor text)
returns crm.approvals language plpgsql security definer set search_path = crm, public as $$
declare a crm.approvals;
begin
  update crm.approvals set
    status = (case when approve then 'approved' else 'rejected' end)::crm.approval_status,
    decided_at = now(), decision_note = nullif(trim(note), '')
  where id = aid and status = 'pending'
  returning * into a;
  if a.id is null then raise exception 'This approval was not found or is already decided'; end if;
  if a.ref_table = 'partner_applications' then
    update crm.partner_applications set status = case when approve then 'approved' else 'rejected' end,
      decided_at = now(), decision_note = a.decision_note, platform_synced_at = null
    where id = a.ref_id::uuid;
  end if;
  insert into crm.audit_log (actor_type, actor, action, target, details)
  values (actor_type, actor, case when approve then 'approval_approved' else 'approval_rejected' end,
          'approvals:' || a.id, jsonb_build_object('kind', a.kind, 'summary', a.summary, 'note', a.decision_note));
  return a;
end $$;
revoke all on function crm.decide_core(uuid, boolean, text, text, text) from public, anon, authenticated;

create or replace function crm.decide_approval(aid uuid, approve boolean, note text default null)
returns crm.approvals language plpgsql security definer set search_path = crm, public as $$
declare who text;
begin
  if not coalesce(crm.is_owner(), false) then raise exception 'Only the owner can decide approvals'; end if;
  select full_name into who from crm.staff where user_id = auth.uid();
  return crm.decide_core(aid, approve, note, 'staff', coalesce(who, auth.uid()::text));
end $$;
revoke all on function crm.decide_approval(uuid, boolean, text) from public, anon;
grant execute on function crm.decide_approval(uuid, boolean, text) to authenticated;

-- owner creates (or replaces) the FOX token; it is shown once
create or replace function crm.fox_token_new() returns text
language plpgsql security definer set search_path = crm, public as $$
declare t text;
begin
  if not coalesce(crm.is_owner(), false) then raise exception 'Only the owner can create the FOX link'; end if;
  t := 'fox_' || replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  insert into crm.fox_keys (id, hash) values (1, encode(sha256(convert_to(t, 'UTF8')), 'hex'))
  on conflict (id) do update set hash = excluded.hash, created_at = now(), last_used = null;
  insert into crm.audit_log (actor_type, actor, action, target) values ('staff', coalesce((select full_name from crm.staff where user_id = auth.uid()), 'owner'), 'fox_token_created', 'fox_keys');
  return t;
end $$;
revoke all on function crm.fox_token_new() from public, anon;
grant execute on function crm.fox_token_new() to authenticated;

create or replace function crm.fox_status() returns jsonb
language sql stable security definer set search_path = crm, public as $$
  select case when coalesce(crm.is_owner(), false)
    then coalesce((select jsonb_build_object('linked', true, 'created_at', created_at, 'last_used', last_used) from crm.fox_keys), '{"linked": false}')
    else null end
$$;
revoke all on function crm.fox_status() from public, anon;
grant execute on function crm.fox_status() to authenticated;

-- the one entry point FOX uses
create or replace function crm.fox(token text, cmd text, args jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = crm, public as $$
declare k crm.fox_keys; a crm.approvals; out jsonb;
begin
  select * into k from crm.fox_keys where id = 1;
  if k.hash is null or token is null or k.hash <> encode(sha256(convert_to(token, 'UTF8')), 'hex') then
    raise exception 'FOX link not authorized';
  end if;
  update crm.fox_keys set last_used = now() where id = 1;

  if cmd = 'brief' then
    select jsonb_build_object(
      'at', now(),
      'approvals', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'kind', kind, 'platform', platform, 'summary', summary, 'created_at', created_at) order by created_at), '[]')
                    from crm.approvals where status = 'pending'),
      'people', (select count(*) from crm.people where deleted_at is null),
      'signups_24h', (select count(*) from crm.events where type = 'signup' and occurred_at > now() - interval '24 hours'),
      'paid_24h', (select count(*) from crm.events where type = 'order_paid' and occurred_at > now() - interval '24 hours'),
      'revenue_7d_usd', (select round(coalesce(sum(case when kind = 'refund' then -amount_cents else amount_cents end), 0) / 100.0, 2) from crm.payments where status = 'succeeded' and created_at > now() - interval '7 days'),
      'failed_payments_7d', (select count(*) from crm.events where type = 'payment_failed' and occurred_at > now() - interval '7 days'),
      'inactive_students_7d', (select count(*) from crm.enrollments where status = 'active' and coalesce(last_activity_at, started_at) < now() - interval '7 days'),
      'access_ending_30d', (select count(*) from crm.enrollments where status = 'active' and expires_at between now() and now() + interval '30 days'),
      'open_tickets', (select count(*) from crm.tickets where status <> 'resolved'),
      'escalated_conversations', (select count(*) from crm.conversations where status = 'escalated'),
      'conversations_24h', (select count(*) from crm.conversations where started_at > now() - interval '24 hours'),
      'exam_reviews_pending', (select count(*) from crm.exam_results where review_status = 'pending'),
      'journeys_on', (select coalesce(jsonb_agg(name), '[]') from crm.journeys where active),
      'emails_sent_24h', (select count(*) from crm.outbox where status = 'sent' and sent_at > now() - interval '24 hours'),
      'emails_failed_24h', (select count(*) from crm.outbox where status = 'failed' and created_at > now() - interval '24 hours'),
      'last_sync', (select jsonb_object_agg(actor, at) from (select actor, max(at) at from crm.audit_log where action = 'ingest' group by actor) x),
      'note', 'Counts only; names of people are not included. Amounts in USD.'
    ) into out;
    return out;
  elsif cmd = 'approvals' then
    return (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'kind', kind, 'platform', platform, 'summary', summary, 'created_at', created_at,
              'refund_check', case when kind = 'refund' and ref_table = 'enrollments' then crm.refund_check_core(ref_id::uuid) end) order by created_at), '[]')
            from crm.approvals where status = 'pending');
  elsif cmd = 'decide' then
    if (args->>'id') is null or (args->>'approve') is null then raise exception 'decide needs id and approve'; end if;
    a := crm.decide_core((args->>'id')::uuid, (args->>'approve')::boolean, args->>'note', 'fox', 'FOX (owner by voice)');
    return jsonb_build_object('ok', true, 'id', a.id, 'status', a.status, 'kind', a.kind, 'summary', a.summary);
  else
    raise exception 'unknown FOX command %', cmd;
  end if;
end $$;
revoke all on function crm.fox(text, text, jsonb) from public, anon, authenticated;

-- the crm schema stays closed to the public key; FOX reaches only this one function in the public schema
create or replace function public.crm_fox(token text, cmd text, args jsonb default '{}')
returns jsonb language sql security definer set search_path = crm, public as $$ select crm.fox(token, cmd, args) $$;
revoke all on function public.crm_fox(text, text, jsonb) from public;
grant execute on function public.crm_fox(text, text, jsonb) to anon, authenticated;

-- refund_check without RLS for FOX (same rules as crm.refund_check)
create or replace function crm.refund_check_core(eid uuid) returns jsonb
language plpgsql stable security definer set search_path = crm, public as $$
declare e crm.enrollments; paid timestamptz; pct numeric; exam boolean; days numeric; ok boolean;
begin
  select * into e from crm.enrollments where id = eid;
  if e.id is null then return null; end if;
  select min(created_at) into paid from crm.payments
   where person_id = e.person_id and platform = e.platform and course_ref = e.course_ref and kind <> 'refund' and status in ('succeeded', 'refunded');
  pct  := case when coalesce(e.lessons_total, 0) > 0 then round(100.0 * coalesce(e.lessons_done, 0) / e.lessons_total, 1) else e.progress_pct end;
  exam := exists (select 1 from crm.exam_results where enrollment_id = e.id);
  days := case when paid is null then null else round(extract(epoch from now() - paid) / 86400.0, 1) end;
  ok := case when e.platform = 'cim_online' then paid is not null and days <= 14 and pct <= 10 and not exam else paid is not null and days <= 14 end;
  return jsonb_build_object('eligible', coalesce(ok, false), 'days', days, 'pct', pct, 'exam', exam);
end $$;
revoke all on function crm.refund_check_core(uuid) from public, anon, authenticated;
