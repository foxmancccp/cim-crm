-- =====================================================================
-- CIM CRM — 0008: automatic journeys (phase 3)
--   * crm.journeys_tick(): starts people on ACTIVE journeys and advances due steps (runs on every platform sync)
--   * email steps go to crm.outbox; the platform that owns the person sends them with its own mail (Resend)
--     on its next sync and reports back (sent / failed); unsubscribes come back as opt-outs
--   * every journey stays OFF until the owner switches it on (crm.journey_set, owner only, audited)
--   * daily cap per platform protects the free mail quota
-- =====================================================================

alter table crm.journeys add column if not exists activated_at timestamptz;
alter table crm.journeys add column if not exists kind text not null default 'marketing' check (kind in ('marketing', 'service'));
alter table crm.journeys add column if not exists supported boolean not null default true;
alter table crm.journeys add column if not exists note text;

alter table crm.journey_runs add column if not exists ref text;
alter table crm.journey_runs add column if not exists platform crm.platform;
alter table crm.journey_runs add column if not exists vars jsonb not null default '{}';
alter table crm.journey_runs add column if not exists stop_reason text;
create unique index if not exists journey_runs_once on crm.journey_runs (journey_key, person_id, ref);

alter table crm.people add column if not exists email_opt_out boolean not null default false;

create table if not exists crm.email_templates (
  key      text not null,
  lang     crm.lang not null,
  subject  text not null,
  body     text not null,          -- paragraphs separated by a blank line; {name} {course} {brand} {days}
  cta      text,                   -- button label
  primary key (key, lang)
);
create table if not exists crm.outbox (
  id          bigint generated always as identity primary key,
  run_id      uuid references crm.journey_runs(id) on delete set null,
  person_id   uuid references crm.people(id) on delete cascade,
  platform    crm.platform not null,
  journey_key text,
  template    text not null,
  lang        crm.lang not null,
  email       text not null,
  subject     text not null,
  body        text not null,
  cta         text,
  link        text,
  status      text not null default 'queued' check (status in ('queued', 'handed', 'sent', 'failed', 'skipped')),
  error       text,
  created_at  timestamptz not null default now(),
  handed_at   timestamptz,
  sent_at     timestamptz
);
create index if not exists outbox_queue on crm.outbox (platform, status, created_at);

alter table crm.email_templates enable row level security;
alter table crm.outbox enable row level security;
drop policy if exists staff_read on crm.email_templates; drop policy if exists owner_write on crm.email_templates;
drop policy if exists staff_read on crm.outbox;          drop policy if exists owner_write on crm.outbox;
create policy staff_read  on crm.email_templates for select using (crm.is_staff());
create policy owner_write on crm.email_templates for all using (crm.is_owner()) with check (crm.is_owner());
create policy staff_read  on crm.outbox for select using (crm.is_staff());
create policy owner_write on crm.outbox for all using (crm.is_owner()) with check (crm.is_owner());
grant select, insert, update, delete on crm.email_templates, crm.outbox to authenticated;
grant all on crm.email_templates, crm.outbox to service_role;
grant usage, select on all sequences in schema crm to authenticated, service_role;

-- ---------- the journeys (all OFF; the owner switches each one on) --------
update crm.journeys set active = false where activated_at is null;
update crm.journeys set kind = 'service', note = 'Already sent by both sites at registration; keep off unless the sites stop sending it.' where key = 'welcome';
update crm.journeys set trigger_type = 'trial_started', kind = 'marketing', note = 'Tried the free lecture but has not paid. Stops as soon as the person pays.',
  steps = '[{"wait":"1d","action":"send_email","template":"trial_recap"},{"wait":"3d","action":"send_email","template":"what_next"},{"wait":"7d","action":"send_email","template":"offer"}]' where key = 'trial_to_paid';
update crm.journeys set kind = 'service', note = 'Active student with no learning for 7 days. Stops when the student is back.',
  steps = '[{"wait":"0m","action":"send_email","template":"we_miss_you"}]' where key = 'rescue';
update crm.journeys set kind = 'service', note = 'All lessons done, no exam yet.' where key = 'exam_prep';
update crm.journeys set kind = 'service', note = 'Congratulations, then a review request two days later.',
  steps = '[{"wait":"0m","action":"send_email","template":"congrats"},{"wait":"2d","action":"send_email","template":"review_request"}]' where key = 'certificate';
update crm.journeys set kind = 'service', note = '30 days before program access ends.' where key = 'expiry';
update crm.journeys set platform = null, trigger_type = 'payment_failed', kind = 'service', note = 'Card payment failed. Stripe retries by itself and access pauses by itself; these emails only tell the person what to do. Stops when a payment succeeds.',
  steps = '[{"wait":"0m","action":"send_email","template":"card_failed"},{"wait":"3d","action":"send_email","template":"card_failed_2"}]' where key = 'payment_failed';
update crm.journeys set supported = false, note = 'The sites do not report checkout starts yet.' where key = 'abandoned_checkout';
update crm.journeys set supported = false, note = 'Handled by FOX approvals (each application already asks for your decision).' where key in ('partner_onboarding', 'b2b_deal');

insert into crm.settings (k, v) values
  ('mail_caps', '{"per_platform_per_day": 60, "per_sync": 25, "note": "Resend free plan: 100 e-mails a day shared by both sites and CRM sign-in."}')
on conflict (k) do nothing;

-- ---------- owner switches a journey on / off ----------------------------
create or replace function crm.journey_set(jkey text, on_off boolean)
returns crm.journeys language plpgsql security definer set search_path = crm, public as $$
declare j crm.journeys; who text;
begin
  if not coalesce(crm.is_owner(), false) then raise exception 'Only the owner can switch journeys'; end if;
  select full_name into who from crm.staff where user_id = auth.uid();
  update crm.journeys set active = on_off and supported,
         activated_at = case when on_off and not active then now() else activated_at end, updated_at = now()
   where key = jkey returning * into j;
  if j.key is null then raise exception 'Journey not found'; end if;
  if on_off and not j.supported then raise exception 'This journey cannot run yet: %', j.note; end if;
  if not on_off then update crm.journey_runs set status = 'stopped', stop_reason = 'journey switched off' where journey_key = jkey and status = 'running'; end if;
  insert into crm.audit_log (actor_type, actor, action, target, details)
  values ('staff', coalesce(who, auth.uid()::text), case when on_off then 'journey_on' else 'journey_off' end, 'journeys:' || jkey, jsonb_build_object('name', j.name));
  return j;
end $$;
revoke all on function crm.journey_set(text, boolean) from public, anon;
grant execute on function crm.journey_set(text, boolean) to authenticated;

-- ---------- the runner ----------------------------------------------------
create or replace function crm.journeys_tick() returns jsonb
language plpgsql security definer set search_path = crm, public as $$
declare j crm.journeys; r crm.journey_runs; st jsonb; p crm.people; tpl crm.email_templates; l crm.lang;
        k int; started int := 0; queued int := 0; stopped int := 0; stop text; nm text; brand text; link text; body text; subj text;
begin
  -- 1) start people on active journeys (event journeys: only events after the journey was switched on)
  for j in select * from crm.journeys where active and supported loop
    insert into crm.journey_runs (journey_key, person_id, platform, ref, vars, next_run_at, step_index, status)
    select j.key, c.person_id, c.platform, c.ref, c.vars,
           now() + coalesce((j.steps->0->>'wait')::interval, interval '0'), 0, 'running'
    from (
      select e.person_id, e.platform, 'ev:' || e.id ref, jsonb_build_object('course', e.payload->>'course') vars
        from crm.events e
       where j.trigger_type in ('signup', 'certificate_issued', 'payment_failed')
         and e.type = any (case j.trigger_type when 'payment_failed' then array['payment_failed', 'subscription_past_due'] else array[j.trigger_type] end)
         and e.occurred_at >= j.activated_at and (j.platform is null or e.platform = j.platform)
      union all
      select en.person_id, en.platform, 'enr:' || en.id, jsonb_build_object('course', en.course_title)
        from crm.enrollments en
       where j.trigger_type = 'trial_started' and en.status = 'trial' and en.started_at > now() - interval '14 days'
         and (j.platform is null or en.platform = j.platform)
      union all
      select en.person_id, en.platform, 'enr:' || en.id || ':' || to_char(coalesce(en.last_activity_at, en.started_at), 'YYYYMMDD'), jsonb_build_object('course', en.course_title)
        from crm.enrollments en
       where j.trigger_type = 'inactive_7d' and en.status = 'active'
         and coalesce(en.last_activity_at, en.started_at) < now() - interval '7 days'
         and coalesce(en.last_activity_at, en.started_at) > now() - interval '60 days'
         and (j.platform is null or en.platform = j.platform)
      union all
      select en.person_id, en.platform, 'enr:' || en.id || ':exp', jsonb_build_object('course', en.course_title,
             'days', greatest(1, ceil(extract(epoch from en.expires_at - now()) / 86400))::int)
        from crm.enrollments en
       where j.trigger_type = 'access_expires_30d' and en.status = 'active' and en.expires_at between now() and now() + interval '30 days'
         and (j.platform is null or en.platform = j.platform)
      union all
      select en.person_id, en.platform, 'enr:' || en.id || ':exam', jsonb_build_object('course', en.course_title)
        from crm.enrollments en
       where j.trigger_type = 'course_lessons_completed' and en.status = 'active'
         and (en.progress_pct >= 100 or (coalesce(en.lessons_total, 0) > 0 and en.lessons_done >= en.lessons_total))
         and not exists (select 1 from crm.exam_results x where x.enrollment_id = en.id)
         and (j.platform is null or en.platform = j.platform)
    ) c
    join crm.people pp on pp.id = c.person_id and pp.deleted_at is null and pp.email is not null
    on conflict (journey_key, person_id, ref) do nothing;
    get diagnostics k = row_count; started := started + k;
  end loop;

  -- 2) advance due runs
  for r in select * from crm.journey_runs where status = 'running' and next_run_at <= now() order by next_run_at limit 200 for update skip locked loop
    select * into j from crm.journeys where key = r.journey_key;
    select * into p from crm.people where id = r.person_id;
    stop := case
      when j.key is null or not j.active then 'journey off'
      when p.id is null or p.deleted_at is not null or p.email is null then 'person gone'
      when p.email_opt_out and j.kind = 'marketing' then 'unsubscribed'
      when j.trigger_type = 'trial_started' and exists (select 1 from crm.enrollments e where 'enr:' || e.id = r.ref and e.status <> 'trial') then 'paid'
      when j.trigger_type = 'inactive_7d' and exists (select 1 from crm.enrollments e where r.ref like 'enr:' || e.id || ':%'
           and (e.status <> 'active' or coalesce(e.last_activity_at, e.started_at) > r.started_at - interval '1 day')) then 'back to learning'
      when j.trigger_type = 'payment_failed' and exists (select 1 from crm.payments x where x.person_id = r.person_id and x.status = 'succeeded' and x.created_at > r.started_at) then 'paid'
      when j.trigger_type = 'access_expires_30d' and exists (select 1 from crm.enrollments e where r.ref = 'enr:' || e.id || ':exp' and (e.status <> 'active' or e.expires_at > now() + interval '35 days')) then 'renewed'
      when j.trigger_type = 'course_lessons_completed' and exists (select 1 from crm.exam_results x join crm.enrollments e on e.id = x.enrollment_id where r.ref = 'enr:' || e.id || ':exam') then 'exam taken'
    end;
    if stop is not null then
      update crm.journey_runs set status = 'stopped', stop_reason = stop where id = r.id; stopped := stopped + 1; continue;
    end if;
    st := j.steps -> r.step_index;
    if st is null then update crm.journey_runs set status = 'done' where id = r.id; continue; end if;
    if st->>'action' in ('send_email', 'request_review') then
      l := coalesce(p.preferred_lang, 'en');
      select * into tpl from crm.email_templates where key = coalesce(st->>'template', 'review_request') and lang = l;
      if tpl.key is null then select * into tpl from crm.email_templates where key = coalesce(st->>'template', 'review_request') and lang = 'en'; end if;
      if tpl.key is not null and not (p.email_opt_out and j.kind = 'marketing') then
        nm := coalesce(nullif(split_part(trim(coalesce(p.full_name, '')), ' ', 1), ''), case tpl.lang when 'ar' then 'صديقنا' when 'he' then 'שלום' else 'there' end);
        brand := case r.platform when 'novara' then 'Novara' else 'CIM Online' end;
        link := case r.platform when 'novara' then 'https://novara.ac/account/' else 'https://www.cim.ac/online/account/' end;
        subj := replace(replace(replace(replace(tpl.subject, '{name}', nm), '{course}', coalesce(r.vars->>'course', brand)), '{brand}', brand), '{days}', coalesce(r.vars->>'days', '30'));
        body := replace(replace(replace(replace(tpl.body, '{name}', nm), '{course}', coalesce(r.vars->>'course', brand)), '{brand}', brand), '{days}', coalesce(r.vars->>'days', '30'));
        insert into crm.outbox (run_id, person_id, platform, journey_key, template, lang, email, subject, body, cta, link)
        values (r.id, p.id, coalesce(r.platform, 'cim_online'), j.key, tpl.key, tpl.lang, p.email, subj, body, tpl.cta, link);
        queued := queued + 1;
      end if;
    end if;
    update crm.journey_runs set step_index = r.step_index + 1,
           next_run_at = now() + coalesce((j.steps -> (r.step_index + 1) ->> 'wait')::interval, interval '0'),
           status = case when j.steps -> (r.step_index + 1) is null then 'done' else 'running' end
     where id = r.id;
  end loop;
  return jsonb_build_object('started', started, 'queued', queued, 'stopped', stopped);
end $$;
revoke all on function crm.journeys_tick() from public, anon, authenticated;
grant execute on function crm.journeys_tick() to service_role;

-- ---------- ingest: runs the journeys, hands e-mails to the platform, takes reports back ----------
alter function crm.ingest(jsonb) rename to ingest_v7;
revoke all on function crm.ingest_v7(jsonb) from public, authenticated, anon;

create or replace function crm.ingest(p jsonb) returns jsonb
language plpgsql security definer set search_path = crm, public as $$
declare res jsonb; pfx text; plat crm.platform; r jsonb; jt jsonb; mails jsonb; caps jsonb; today int; n int;
begin
  if jsonb_typeof(p) = 'string' then p := (p #>> '{}')::jsonb; end if;
  res := crm.ingest_v7(p);
  pfx := p->>'platform'; plat := pfx::crm.platform;

  -- what the platform did with the e-mails it was given
  for r in select * from jsonb_array_elements(coalesce(p->'emails_done', '[]')) loop
    update crm.outbox set status = case when (r->>'ok')::boolean then 'sent' else 'failed' end,
           sent_at = case when (r->>'ok')::boolean then now() end, error = left(r->>'error', 300)
     where id = (r->>'id')::bigint and platform = plat and status in ('handed', 'queued');
  end loop;
  -- people who unsubscribed on the platform
  update crm.people set email_opt_out = true
   where email in (select lower(trim(x)) from jsonb_array_elements_text(coalesce(p->'optouts', '[]')) x) and not email_opt_out;

  begin jt := crm.journeys_tick(); exception when others then jt := jsonb_build_object('error', sqlerrm); end;

  -- hand queued e-mails to this platform, within the daily cap (an unconfirmed hand-out is offered again after 2 h)
  select v into caps from crm.settings where k = 'mail_caps';
  select count(*) into today from crm.outbox where platform = plat and status in ('handed', 'sent') and handed_at > now() - interval '24 hours';
  n := greatest(0, least(coalesce((caps->>'per_sync')::int, 25), coalesce((caps->>'per_platform_per_day')::int, 60) - today));
  with pick as (
    select id from crm.outbox
     where platform = plat and (status = 'queued' or (status = 'handed' and handed_at < now() - interval '2 hours'))
     order by created_at limit n for update skip locked
  ), upd as (
    update crm.outbox o set status = 'handed', handed_at = now() from pick where o.id = pick.id
    returning o.id, o.email, o.lang, o.subject, o.body, o.cta, o.link, o.template, o.journey_key
  )
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'to', email, 'lang', lang, 'subject', subject, 'body', body, 'cta', cta, 'link', link,
           'template', template, 'marketing', coalesce((select jj.kind = 'marketing' from crm.journeys jj where jj.key = upd.journey_key), false))), '[]') into mails from upd;

  return res || jsonb_build_object('journeys', jt, 'emails', mails);
end $$;
revoke all on function crm.ingest(jsonb) from public, authenticated, anon;
grant execute on function crm.ingest(jsonb) to service_role;

-- ---------- e-mail templates (en, ar, he; other languages fall back to en) ----------
insert into crm.email_templates (key, lang, subject, body, cta) values
  ('welcome', 'ar', $t$أهلاً بك في {brand}، {name}$t$, $t$يسعدنا انضمامك إلى {brand}.

حسابك جاهز: ادخل واختر ما تريد تعلّمه، والدرس الأول مجاني لتجرّب قبل أن تقرّر.

إن احتجت أي مساعدة، اضغط على زر المساعد في أسفل أي صفحة.$t$, $t$ادخل إلى حسابك$t$),
  ('welcome', 'en', $t$Welcome to {brand}, {name}$t$, $t$We are glad you joined {brand}.

Your account is ready: sign in and choose what you want to learn. The first lesson is free, so you can try before you decide.

If you need any help, use the assistant button at the bottom of any page.$t$, $t$Go to my account$t$),
  ('welcome', 'he', $t$ברוכים הבאים ל-{brand}, {name}$t$, $t$שמחים שהצטרפת ל-{brand}.

החשבון שלך מוכן: היכנס/י ובחר/י מה ללמוד. השיעור הראשון חינם, כדי שתוכל/י לנסות לפני שתחליט/י.

לכל עזרה, לחצו על כפתור העוזר בתחתית כל עמוד.$t$, $t$לחשבון שלי$t$),
  ('trial_recap', 'ar', $t$كيف كانت تجربتك في «{course}»؟$t$, $t$مرحباً {name}،

رأينا أنك جرّبت المحاضرة الأولى في «{course}». نتمنى أن تكون قد أعجبتك.

بقية البرنامج تنتظرك في حسابك، ومعها مساعد دراسي يلخّص كل محاضرة ويجيب على أسئلتك.$t$, $t$أكمل التعلّم$t$),
  ('trial_recap', 'en', $t$How was your first lesson in “{course}”?$t$, $t$Hi {name},

We saw you tried the first lesson of “{course}”. We hope you enjoyed it.

The rest of the program is waiting in your account, together with a study assistant that summarizes every lesson and answers your questions.$t$, $t$Continue learning$t$),
  ('trial_recap', 'he', $t$איך היה השיעור הראשון ב„{course}”?$t$, $t$שלום {name},

ראינו שניסית את השיעור הראשון ב„{course}”. מקווים שנהנית.

שאר התוכנית מחכה בחשבון שלך, יחד עם עוזר לימוד שמסכם כל שיעור ועונה על שאלות.$t$, $t$להמשיך ללמוד$t$),
  ('what_next', 'ar', $t$خطوتك التالية في «{course}»$t$, $t$مرحباً {name}،

إذا كان «{course}» مناسباً لك، يمكنك فتح البرنامج كاملاً الآن، والدفع مرة واحدة أو على أقساط شهرية حيث تتوفر.

لديك أيضاً ضمان استرجاع خلال 14 يوماً حسب سياسة الدفع والاسترجاع.$t$, $t$افتح البرنامج كاملاً$t$),
  ('what_next', 'en', $t$Your next step in “{course}”$t$, $t$Hi {name},

If “{course}” is right for you, you can open the full program now and pay at once, or in monthly instalments where offered.

You are also covered by a 14-day refund guarantee under our payment and refund policy.$t$, $t$Open the full program$t$),
  ('what_next', 'he', $t$הצעד הבא שלך ב„{course}”$t$, $t$שלום {name},

אם „{course}” מתאים לך, אפשר לפתוח עכשיו את התוכנית המלאה ולשלם בבת אחת או בתשלומים חודשיים, כשהאפשרות קיימת.

יש לך גם אחריות החזר של 14 יום לפי מדיניות התשלום וההחזרים.$t$, $t$לפתוח את התוכנית המלאה$t$),
  ('offer', 'ar', $t$ما زال مكانك محفوظاً في «{course}»$t$, $t$مرحباً {name}،

مرّ أسبوع على تجربتك لـ«{course}». تقدّمك محفوظ في حسابك، ويمكنك المتابعة من حيث توقفت في أي وقت.

إن كان لديك سؤال قبل أن تقرّر، اكتب للمساعد في الموقع وسيجيبك فوراً.$t$, $t$تابع من حيث توقفت$t$),
  ('offer', 'en', $t$Your place in “{course}” is still saved$t$, $t$Hi {name},

It has been a week since you tried “{course}”. Your progress is saved, and you can continue from where you stopped at any time.

If you have a question before you decide, ask the assistant on the site and it will answer at once.$t$, $t$Continue where I stopped$t$),
  ('offer', 'he', $t$המקום שלך ב„{course}” עדיין שמור$t$, $t$שלום {name},

עבר שבוע מאז שניסית את „{course}”. ההתקדמות שלך שמורה, ואפשר להמשיך מאיפה שעצרת בכל זמן.

אם יש לך שאלה לפני ההחלטה, שאל/י את העוזר באתר והוא יענה מיד.$t$, $t$להמשיך מאיפה שעצרתי$t$),
  ('we_miss_you', 'ar', $t$اشتقنا لك في «{course}»$t$, $t$مرحباً {name}،

لم نرك منذ أسبوع في «{course}». حتى عشر دقائق اليوم تُبقيك على المسار.

إن واجهتك صعوبة في محاضرة أو مشكلة تقنية، اكتب للمساعد في الموقع وسنساعدك.$t$, $t$عُد إلى الدرس$t$),
  ('we_miss_you', 'en', $t$We miss you in “{course}”$t$, $t$Hi {name},

We have not seen you in “{course}” for a week. Even ten minutes today keeps you on track.

If a lesson is hard or something is not working, write to the assistant on the site and we will help.$t$, $t$Back to my lesson$t$),
  ('we_miss_you', 'he', $t$מתגעגעים אליך ב„{course}”$t$, $t$שלום {name},

לא ראינו אותך ב„{course}” כבר שבוע. גם עשר דקות היום ישאירו אותך במסלול.

אם שיעור קשה או שמשהו לא עובד, כתבו לעוזר באתר ונעזור.$t$, $t$לחזור לשיעור$t$),
  ('exam_ready', 'ar', $t$أنهيت محاضرات «{course}»: الامتحان بانتظارك$t$, $t$أحسنت يا {name}!

أكملت كل محاضرات «{course}». الخطوة التالية هي الامتحان النهائي، ثم الشهادة.

نصيحة: استخدم المساعد الدراسي لمراجعة النقاط الأساسية واختبار نفسك قبل البدء.$t$, $t$ابدأ الامتحان$t$),
  ('exam_ready', 'en', $t$You finished “{course}”: the exam is waiting$t$, $t$Well done, {name}!

You completed every lesson of “{course}”. The next step is the final exam, then your certificate.

Tip: use the study assistant to review the key points and quiz yourself before you start.$t$, $t$Start the exam$t$),
  ('exam_ready', 'he', $t$סיימת את „{course}”: המבחן מחכה$t$, $t$כל הכבוד, {name}!

סיימת את כל השיעורים של „{course}”. הצעד הבא הוא המבחן הסופי, ואחריו התעודה.

טיפ: השתמש/י בעוזר הלימוד כדי לחזור על הנקודות העיקריות ולבחון את עצמך לפני שמתחילים.$t$, $t$להתחיל את המבחן$t$),
  ('congrats', 'ar', $t$مبروك يا {name}! شهادتك في «{course}» جاهزة$t$, $t$مبارك عليك هذا الإنجاز!

شهادتك في «{course}» صدرت ويمكنك تنزيلها ومشاركتها من حسابك، ولها رابط تحقق خاص.

نفخر بك ونتمنى لك النجاح في الخطوة القادمة.$t$, $t$شهادتي$t$),
  ('congrats', 'en', $t$Congratulations, {name}! Your “{course}” certificate is ready$t$, $t$Congratulations on this achievement!

Your certificate for “{course}” has been issued. You can download and share it from your account, and it has its own verification link.

We are proud of you and wish you success in your next step.$t$, $t$My certificate$t$),
  ('congrats', 'he', $t$מזל טוב, {name}! התעודה שלך ב„{course}” מוכנה$t$, $t$מזל טוב על ההישג!

התעודה שלך ב„{course}” הונפקה. אפשר להוריד ולשתף אותה מהחשבון, ויש לה קישור אימות משלה.

אנחנו גאים בך ומאחלים הצלחה בצעד הבא.$t$, $t$התעודה שלי$t$),
  ('review_request', 'ar', $t$رأيك في «{course}» يهمّنا$t$, $t$مرحباً {name}،

هل تخبرنا برأيك في «{course}»؟ تقييمك يساعد طلاباً آخرين على الاختيار ويساعدنا على التحسين.

يستغرق ذلك دقيقة واحدة من صفحة البرنامج في حسابك.$t$, $t$أضف تقييمك$t$),
  ('review_request', 'en', $t$What did you think of “{course}”?$t$, $t$Hi {name},

Would you tell us what you thought of “{course}”? Your review helps other learners choose and helps us improve.

It takes one minute from the program page in your account.$t$, $t$Write a review$t$),
  ('review_request', 'he', $t$מה דעתך על „{course}”?$t$, $t$שלום {name},

נשמח לשמוע מה דעתך על „{course}”. הביקורת שלך עוזרת ללומדים אחרים לבחור ועוזרת לנו להשתפר.

זה לוקח דקה אחת מעמוד התוכנית בחשבון שלך.$t$, $t$לכתוב ביקורת$t$),
  ('expiry_notice', 'ar', $t$بقي {days} يوماً على انتهاء وصولك إلى «{course}»$t$, $t$مرحباً {name}،

ينتهي وصولك إلى «{course}» بعد {days} يوماً. هذا وقت جيد لإنهاء المحاضرات المتبقية والامتحان والحصول على الشهادة.

إن احتجت مساعدة في التخطيط، اكتب للمساعد في الموقع.$t$, $t$أكمل الآن$t$),
  ('expiry_notice', 'en', $t${days} days left in “{course}”$t$, $t$Hi {name},

Your access to “{course}” ends in {days} days. This is a good time to finish the remaining lessons, take the exam and get your certificate.

If you need help planning, write to the assistant on the site.$t$, $t$Continue now$t$),
  ('expiry_notice', 'he', $t$נותרו {days} ימים ב„{course}”$t$, $t$שלום {name},

הגישה שלך ל„{course}” מסתיימת בעוד {days} ימים. זה זמן טוב לסיים את השיעורים שנותרו, לגשת למבחן ולקבל תעודה.

לעזרה בתכנון, כתבו לעוזר באתר.$t$, $t$להמשיך עכשיו$t$),
  ('card_failed', 'ar', $t$لم تنجح عملية الدفع الأخيرة$t$, $t$مرحباً {name}،

لم ننجح في تحصيل الدفعة الأخيرة من بطاقتك. سيعيد Stripe المحاولة تلقائياً، لكن الوصول إلى المحاضرات يتوقف مؤقتاً حتى تتم الدفعة.

تأكد من أن البطاقة سارية وبها رصيد كافٍ، أو حدّث وسيلة الدفع من حسابك.$t$, $t$حسابي$t$),
  ('card_failed', 'en', $t$Your last payment did not go through$t$, $t$Hi {name},

We could not charge your last payment. Stripe will retry automatically, but access to the lessons pauses until the payment goes through.

Please check that your card is valid and has enough balance, or update your payment method in your account.$t$, $t$My account$t$),
  ('card_failed', 'he', $t$התשלום האחרון לא עבר$t$, $t$שלום {name},

לא הצלחנו לחייב את התשלום האחרון. Stripe ינסה שוב אוטומטית, אך הגישה לשיעורים מושהית עד שהתשלום יעבור.

בדקו שהכרטיס בתוקף ויש בו יתרה מספקת, או עדכנו את אמצעי התשלום בחשבון.$t$, $t$החשבון שלי$t$),
  ('card_failed_2', 'ar', $t$تذكير: الدفعة ما زالت معلّقة$t$, $t$مرحباً {name}،

ما زالت الدفعة معلّقة، والوصول إلى المحاضرات متوقف مؤقتاً.

بمجرد نجاح الدفع يعود كل شيء كما كان، وتقدّمك محفوظ. إن احتجت مساعدة اكتب للمساعد في الموقع.$t$, $t$حسابي$t$),
  ('card_failed_2', 'en', $t$Reminder: your payment is still pending$t$, $t$Hi {name},

Your payment is still pending, and access to the lessons is paused.

As soon as the payment goes through, everything returns as it was and your progress is saved. If you need help, write to the assistant on the site.$t$, $t$My account$t$),
  ('card_failed_2', 'he', $t$תזכורת: התשלום עדיין ממתין$t$, $t$שלום {name},

התשלום עדיין ממתין, והגישה לשיעורים מושהית.

ברגע שהתשלום יעבור הכול יחזור כמו שהיה וההתקדמות שמורה. לעזרה, כתבו לעוזר באתר.$t$, $t$החשבון שלי$t$)
on conflict (key, lang) do nothing;

-- ---------- figures per journey for the interface (RLS applies) ----------
create or replace view crm.journey_stats with (security_invoker = true) as
select j.key,
  (select count(*) from crm.journey_runs r where r.journey_key = j.key and r.status = 'running') running,
  (select count(*) from crm.journey_runs r where r.journey_key = j.key and r.status = 'done') done,
  (select count(*) from crm.journey_runs r where r.journey_key = j.key and r.status = 'stopped') stopped,
  (select count(*) from crm.outbox o where o.journey_key = j.key and o.status = 'sent') sent,
  (select count(*) from crm.outbox o where o.journey_key = j.key and o.status in ('queued', 'handed')) waiting,
  (select count(*) from crm.outbox o where o.journey_key = j.key and o.status = 'failed') failed
from crm.journeys j;
grant select on crm.journey_stats to authenticated;
