-- =====================================================================
-- CIM CRM — 0011: staff replies from the Inbox into the site chat window + CIM Online's new languages
--   * crm.staff_reply(conversation, text): any staff member replies; the message goes to the platform in the next sync reply
--     ("replies"); the platform shows it in the chat window and reports back ("replies_done") → delivered
--   * crm.lang gains hi, id, zh, ja (CIM Online now has 11 languages); their e-mail templates come in 0012
--   (run 0012 separately, after this one: a new enum value can only be used once this script is committed)
-- =====================================================================

alter type crm.lang add value if not exists 'hi';
alter type crm.lang add value if not exists 'id';
alter type crm.lang add value if not exists 'zh';
alter type crm.lang add value if not exists 'ja';

create or replace function crm.to_lang(l text) returns crm.lang
language sql immutable as $$
  select case when lower(left(coalesce(l, ''), 2)) in ('en','ar','he','es','de','fr','pt','ru','hi','id','zh','ja')
              then lower(left(l, 2))::crm.lang end
$$;

alter table crm.messages add column if not exists delivered_at timestamptz;

create or replace function crm.staff_reply(cid uuid, body text)
returns crm.messages language plpgsql security definer set search_path = crm, public as $$
declare c crm.conversations; m crm.messages; who text;
begin
  if not coalesce(crm.is_staff(), false) then raise exception 'Only staff can reply'; end if;
  if coalesce(trim(body), '') = '' then raise exception 'Empty reply'; end if;
  select * into c from crm.conversations where id = cid;
  if c.id is null or c.source_ref is null or c.channel <> 'web_chat' then raise exception 'This conversation cannot receive replies from here'; end if;
  select full_name into who from crm.staff where user_id = auth.uid();
  insert into crm.messages (conversation_id, direction, sender_type, agent, body)
  values (c.id, 'out', 'staff', coalesce(who, 'staff'), left(trim(body), 4000)) returning * into m;
  update crm.conversations set status = case when status = 'resolved' then 'open' else status end, resolved_by_ai = false where id = c.id;
  insert into crm.audit_log (actor_type, actor, action, target, details)
  values ('staff', coalesce(who, auth.uid()::text), 'staff_reply', 'conversations:' || c.id, jsonb_build_object('message', m.id));
  return m;
end $$;
revoke all on function crm.staff_reply(uuid, text) from public, anon;
grant execute on function crm.staff_reply(uuid, text) to authenticated;

-- ---------- ingest: delivery reports first (so the platform's copy of the message is recognised), then staff replies out ----------
alter function crm.ingest(jsonb) rename to ingest_v9;
revoke all on function crm.ingest_v9(jsonb) from public, authenticated, anon;

create or replace function crm.ingest(p jsonb) returns jsonb
language plpgsql security definer set search_path = crm, public as $$
declare res jsonb; pfx text; plat crm.platform; r jsonb; out jsonb;
begin
  if jsonb_typeof(p) = 'string' then p := (p #>> '{}')::jsonb; end if;
  pfx := p->>'platform'; plat := pfx::crm.platform;
  for r in select * from jsonb_array_elements(coalesce(p->'replies_done', '[]')) loop
    update crm.messages set delivered_at = coalesce(delivered_at, now()), source_ref = coalesce(source_ref, pfx || ':msg:' || (r->>'msg'))
     where id = (r->>'id')::bigint and sender_type = 'staff';
  end loop;
  res := crm.ingest_v9(p);
  select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'conv', split_part(c.source_ref, ':', 3), 'body', m.body, 'by', m.agent) order by m.id), '[]') into out
  from crm.messages m join crm.conversations c on c.id = m.conversation_id
  where c.platform = plat and c.source_ref like pfx || ':conv:%' and m.sender_type = 'staff' and m.delivered_at is null;
  return res || jsonb_build_object('replies', out);
end $$;
revoke all on function crm.ingest(jsonb) from public, authenticated, anon;
grant execute on function crm.ingest(jsonb) to service_role;
