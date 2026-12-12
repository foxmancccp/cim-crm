-- =====================================================================
-- CIM CRM — 0007: AI agents (phase 2), starting with the CIM Online support agent
--   * conversations + messages from the platforms → AI inbox (escalated ones also open a ticket)
--   * actions the agent proposes (refund, access, exam, account…) → FOX approvals
--   * the owner's decision goes back to the platform in the sync reply; the platform reports what it did
--   Agents still act on nothing without the owner's approval (agent_policy).
-- =====================================================================

alter table crm.conversations add column if not exists source_ref text unique;
alter table crm.conversations add column if not exists topic text;
alter table crm.messages      add column if not exists source_ref text unique;
alter table crm.tickets       add column if not exists source_ref text unique;

alter table crm.approvals add column if not exists platform           crm.platform;
alter table crm.approvals add column if not exists person_id          uuid references crm.people(id) on delete set null;
alter table crm.approvals add column if not exists source_ref         text unique;
alter table crm.approvals add column if not exists action             jsonb;
alter table crm.approvals add column if not exists platform_status    text;
alter table crm.approvals add column if not exists platform_result    text;
alter table crm.approvals add column if not exists platform_synced_at timestamptz;

alter table crm.approvals drop constraint if exists approvals_kind_check;
alter table crm.approvals add constraint approvals_kind_check
  check (kind in ('partner', 'course', 'refund', 'quote', 'discount', 'bulk_send', 'access', 'exam', 'account', 'other'));

-- ---------- ingest: conversations and agent actions ----------------------
alter function crm.ingest(jsonb) rename to ingest_v6;
revoke all on function crm.ingest_v6(jsonb) from public, authenticated, anon;

create or replace function crm.ingest(p jsonb) returns jsonb
language plpgsql security definer set search_path = crm, public as $$
declare res jsonb; pfx text; plat crm.platform; r jsonb; m jsonb; pid uuid; cid uuid; eid uuid; aid uuid;
        nconv int := 0; nact int := 0; adec jsonb; agent_name text; ap crm.approvals;
begin
  if jsonb_typeof(p) = 'string' then p := (p #>> '{}')::jsonb; end if;
  res := crm.ingest_v6(p);
  pfx := p->>'platform'; plat := pfx::crm.platform;
  agent_name := pfx || '_agent';

  -- conversations (with all their messages; idempotent by source_ref)
  for r in select * from jsonb_array_elements(coalesce(p->'conversations', '[]')) loop
    pid := case when coalesce(r->>'email', '') <> '' then crm.upsert_person(r->>'email', r->>'name', r->>'lang', null, pfx || '_chat') end;
    insert into crm.conversations (person_id, platform, channel, lang, agent, status, resolved_by_ai, source_ref, topic, started_at)
    values (pid, plat, 'web_chat', crm.to_lang(r->>'lang'), case when pid is null then 'admissions' else agent_name end,
            case when (r->>'escalated')::boolean then 'escalated' when r->>'status' = 'resolved' then 'resolved' else 'open' end,
            not coalesce((r->>'escalated')::boolean, false), pfx || ':conv:' || (r->>'id'), r->>'topic',
            coalesce((r->>'started')::timestamptz, now()))
    on conflict (source_ref) do update set
      person_id = coalesce(crm.conversations.person_id, excluded.person_id),
      lang = coalesce(excluded.lang, crm.conversations.lang), topic = coalesce(excluded.topic, crm.conversations.topic),
      -- a status set by staff in the CRM (resolved / escalated) is kept
      status = case when crm.conversations.status in ('resolved', 'waiting') then crm.conversations.status
                    when excluded.status = 'escalated' then 'escalated' else crm.conversations.status end,
      resolved_by_ai = crm.conversations.resolved_by_ai and excluded.resolved_by_ai
    returning id into cid;

    for m in select * from jsonb_array_elements(coalesce(r->'messages', '[]')) loop
      insert into crm.messages (conversation_id, direction, sender_type, agent, body, ai_model, source_ref, created_at)
      values (cid, case when m->>'role' = 'user' then 'in' else 'out' end,
              case m->>'role' when 'user' then 'person' when 'agent' then 'ai_agent' when 'staff' then 'staff' else 'system' end,
              case when m->>'role' = 'agent' then agent_name end, coalesce(m->>'body', ''), m->>'model',
              pfx || ':msg:' || (m->>'id'), coalesce((m->>'at')::timestamptz, now()))
      on conflict (source_ref) do nothing;
    end loop;

    if coalesce((r->>'escalated')::boolean, false) then
      insert into crm.tickets (person_id, conversation_id, platform, category, priority, status, summary, source_ref)
      values (pid, cid, plat,
              case r->>'topic' when 'technical' then 'technical' when 'billing' then 'billing' when 'exam' then 'exam'
                               when 'account' then 'account' when 'study' then 'content' else 'other' end,
              'high', 'open',
              coalesce(left((select x->>'body' from jsonb_array_elements(r->'messages') x where x->>'role' = 'user'
                              order by (x->>'id')::bigint desc limit 1), 500), 'Escalated conversation'),
              pfx || ':ticket:' || (r->>'id'))
      on conflict (source_ref) do nothing;
    end if;
    nconv := nconv + 1;
  end loop;

  -- actions proposed by the agent → approvals; the platform's report closes the loop
  for r in select * from jsonb_array_elements(coalesce(p->'actions', '[]')) loop
    select * into ap from crm.approvals where source_ref = pfx || ':act:' || (r->>'id');
    if ap.id is null then
      continue when r->>'status' <> 'pending';
      pid := crm.upsert_person(r->>'email', null, null, null, pfx || '_chat');
      eid := null;
      if coalesce(r->'params'->>'program_id', '') <> '' then
        select e.id into eid from crm.enrollments e
         where e.person_id = pid and e.platform = plat and e.course_ref = pfx || ':' || (r->'params'->>'program_id');
      end if;
      insert into crm.approvals (kind, ref_table, ref_id, summary, requested_by, platform, person_id, source_ref, action, platform_status, created_at)
      values (case r->>'kind' when 'refund' then 'refund' when 'stop_installments' then 'access' when 'extend_access' then 'access'
                              when 'exam_retake' then 'exam' when 'change_email' then 'account' else 'other' end,
              case when eid is not null then 'enrollments' end, eid::text,
              coalesce(nullif(r->>'summary', ''), r->>'kind'), agent_name, plat, pid, pfx || ':act:' || (r->>'id'),
              jsonb_build_object('kind', r->>'kind', 'params', r->'params', 'email', r->>'email', 'conv', r->>'conv_id'),
              'pending', coalesce((r->>'at')::timestamptz, now()))
      returning id into aid;
      insert into crm.audit_log (actor_type, actor, action, target, details)
      values ('ai_agent', agent_name, 'approval_requested', 'approvals:' || aid, jsonb_build_object('kind', r->>'kind', 'email', r->>'email'));
      nact := nact + 1;
    elsif r->>'status' <> 'pending' and ap.platform_synced_at is null and ap.status <> 'pending' then
      update crm.approvals set platform_status = r->>'status', platform_result = r->>'result', platform_synced_at = now() where id = ap.id;
      insert into crm.audit_log (actor_type, actor, action, target, details)
      values ('system', pfx || '-sync', 'action_' || (r->>'status'), 'approvals:' || ap.id, jsonb_build_object('kind', r->>'kind', 'result', r->>'result'));
    end if;
  end loop;

  select coalesce(jsonb_agg(jsonb_build_object('type', 'action', 'id', split_part(a.source_ref, ':', 3),
           'decision', case when a.status = 'approved' then 'approve' else 'reject' end, 'note', a.decision_note)), '[]')
    into adec
  from crm.approvals a
  where a.source_ref like pfx || ':act:%' and a.status in ('approved', 'rejected') and a.platform_synced_at is null;

  return res || jsonb_build_object('conversations', nconv, 'actions', nact,
                                   'decisions', coalesce(res->'decisions', '[]') || adec);
end $$;
revoke all on function crm.ingest(jsonb) from public, authenticated, anon;
grant execute on function crm.ingest(jsonb) to service_role;

insert into crm.settings (k, v) values
  ('agents', '{"cim_online": {"live": true, "models": "Gemini (free) for conversation, Claude for proposed actions", "actions": ["refund", "stop_installments", "extend_access", "exam_retake", "change_email", "other"]}, "note": "Phase 2 (2026-12-12). Every action waits for the owner in FOX approvals."}')
on conflict (k) do update set v = excluded.v, updated_at = now();
