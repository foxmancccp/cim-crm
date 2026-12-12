-- =====================================================================
-- CIM CRM — 0010: "checkout not completed" journey + journey e-mails in all 8 languages
--   * the sites now report every checkout they open (payload "checkouts") → event checkout_started
--   * the abandoned_checkout journey can run (OFF until the owner switches it on); it stops as soon as the person pays
--   * templates in es, de, fr, pt, ru for every journey, and the two checkout templates in all 8 languages
--   * Novara partners agent: AI review of each application (shown with the approval); business leads → deal + quote approval
-- =====================================================================

update crm.journeys set supported = true, kind = 'marketing', trigger_type = 'checkout_started',
  note = 'Started paying but did not finish. A message after 1 hour and a reminder after 1 day; stops as soon as the person pays.',
  steps = '[{"wait":"1h","action":"send_email","template":"checkout_help"},{"wait":"23h","action":"send_email","template":"checkout_reminder"}]'
 where key = 'abandoned_checkout';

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
      select e.person_id, e.platform, 'ev:' || e.id ref, jsonb_build_object('course', e.payload->>'course', 'course_ref', e.payload->>'course_ref') vars
        from crm.events e
       where j.trigger_type in ('signup', 'certificate_issued', 'payment_failed', 'checkout_started')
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
      when j.trigger_type = 'checkout_started' and (exists (select 1 from crm.payments x where x.person_id = r.person_id and x.status = 'succeeded' and x.created_at > r.started_at - interval '2 hours')
           or exists (select 1 from crm.enrollments e where e.person_id = r.person_id and e.course_ref = r.vars->>'course_ref' and e.status in ('active', 'completed'))) then 'paid'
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
        values (r.id, p.id, coalesce(r.platform, 'cim_online'), j.key, tpl.key, tpl.lang, p.email, subj, body,
                replace(replace(coalesce(tpl.cta, ''), '{course}', coalesce(r.vars->>'course', brand)), '{brand}', brand), link);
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

alter table crm.deals add column if not exists source_ref text unique;

-- ---------- ingest: checkouts → timeline events; application reviews; business leads ----------
alter function crm.ingest(jsonb) rename to ingest_v8;
revoke all on function crm.ingest_v8(jsonb) from public, authenticated, anon;

create or replace function crm.ingest(p jsonb) returns jsonb
language plpgsql security definer set search_path = crm, public as $$
declare res jsonb; pfx text; plat crm.platform; r jsonb; pid uuid; oid uuid; did uuid; n int := 0; nl int := 0;
begin
  if jsonb_typeof(p) = 'string' then p := (p #>> '{}')::jsonb; end if;
  pfx := p->>'platform'; plat := pfx::crm.platform;
  -- checkouts first, so the journeys run in this same sync sees them
  for r in select * from jsonb_array_elements(coalesce(p->'checkouts', '[]')) loop
    pid := crm.upsert_person(r->>'email', r->>'name', r->>'lang', null, pfx || '_checkout');
    continue when pid is null;
    perform crm.log_event_once(pid, plat, 'checkout_started', pfx || ':co:' || (r->>'id'),
      jsonb_build_object('course', r->>'course_title', 'course_ref', pfx || ':' || (r->>'course_id'), 'amount', r->'amount'), (r->>'at')::timestamptz);
    n := n + 1;
  end loop;
  res := crm.ingest_v8(p);

  -- AI review of instructor / institution applications (advice for the owner, shown with the approval)
  for r in select * from jsonb_array_elements(coalesce(p->'applications', '[]')) loop
    if coalesce(r->>'ai_assessment', '') <> '' then
      update crm.partner_applications set ai_assessment = r->>'ai_assessment'
       where source_ref = pfx || ':app:' || (r->>'id') and ai_assessment is distinct from r->>'ai_assessment';
    end if;
  end loop;

  -- companies / institutions that asked the agent for Novara for their people → deal + quote approval
  for r in select * from jsonb_array_elements(coalesce(p->'b2b_leads', '[]')) loop
    pid := crm.upsert_person(r->>'email', r->>'name', r->>'lang', null, pfx || '_b2b');
    select id into oid from crm.organizations where lower(name) = lower(r->>'org') limit 1;
    if oid is null then
      insert into crm.organizations (name, kind, country) values (r->>'org', case when r->>'kind' = 'institution' then 'institution' else 'company' end, r->>'country') returning id into oid;
    end if;
    if pid is not null then insert into crm.organization_members (organization_id, person_id, is_primary) values (oid, pid, true) on conflict do nothing; end if;
    insert into crm.deals (organization_id, contact_id, platform, title, stage, seats, source_ref)
    values (oid, pid, plat, left(coalesce(r->>'need', 'Novara for ' || (r->>'org')), 200), 'interest', nullif(r->>'seats', '')::int, pfx || ':lead:' || (r->>'id'))
    on conflict (source_ref) do nothing returning id into did;
    if did is not null then
      insert into crm.approvals (kind, ref_table, ref_id, summary, requested_by, platform, person_id)
      values ('quote', 'deals', did::text,
              format('%s (%s، %s) تريد Novara لـ%s شخص. الحاجة: %s. التواصل: %s %s %s. صفقة جديدة في الصفقات؛ الموافقة تعني أنك ستتابع وترسل عرض سعر.',
                     r->>'org', case when r->>'kind' = 'institution' then 'مؤسسة' else 'شركة' end, coalesce(r->>'country', '—'),
                     coalesce(r->>'seats', '?'), left(coalesce(r->>'need', '—'), 600), coalesce(r->>'name', ''), coalesce(r->>'email', ''), coalesce(r->>'phone', '')),
              pfx || '_agent', plat, pid);
      insert into crm.audit_log (actor_type, actor, action, target, details) values ('ai_agent', pfx || '_agent', 'b2b_lead', 'deals:' || did, jsonb_build_object('org', r->>'org'));
      nl := nl + 1;
    end if;
    did := null; oid := null;
  end loop;
  return res || jsonb_build_object('checkouts', n, 'b2b_leads', nl);
end $$;
revoke all on function crm.ingest(jsonb) from public, authenticated, anon;
grant execute on function crm.ingest(jsonb) to service_role;

-- ---------- e-mail templates ----------
insert into crm.email_templates (key, lang, subject, body, cta) values
  ('welcome', 'es', $t$Bienvenido/a a {brand}, {name}$t$, $t$Nos alegra que te hayas unido a {brand}.

Tu cuenta está lista: entra y elige lo que quieres aprender. La primera lección es gratis, para que pruebes antes de decidir.

Si necesitas ayuda, usa el botón del asistente al pie de cualquier página.$t$, $t$Ir a mi cuenta$t$),
  ('welcome', 'de', $t$Willkommen bei {brand}, {name}$t$, $t$Schön, dass du bei {brand} bist.

Dein Konto ist bereit: Melde dich an und wähle, was du lernen möchtest. Die erste Lektion ist kostenlos, damit du vor deiner Entscheidung ausprobieren kannst.

Wenn du Hilfe brauchst, nutze den Assistenten-Button unten auf jeder Seite.$t$, $t$Zu meinem Konto$t$),
  ('welcome', 'fr', $t$Bienvenue sur {brand}, {name}$t$, $t$Nous sommes ravis de vous compter parmi nous sur {brand}.

Votre compte est prêt : connectez-vous et choisissez ce que vous voulez apprendre. La première leçon est gratuite, pour essayer avant de décider.

Pour toute aide, utilisez le bouton de l’assistant en bas de chaque page.$t$, $t$Accéder à mon compte$t$),
  ('welcome', 'pt', $t$Bem-vindo(a) à {brand}, {name}$t$, $t$Ficamos felizes por você se juntar à {brand}.

Sua conta está pronta: entre e escolha o que deseja aprender. A primeira aula é gratuita, para você experimentar antes de decidir.

Se precisar de ajuda, use o botão do assistente no rodapé de qualquer página.$t$, $t$Ir para minha conta$t$),
  ('welcome', 'ru', $t$Добро пожаловать в {brand}, {name}$t$, $t$Мы рады, что вы с нами в {brand}.

Ваш аккаунт готов: войдите и выберите, что хотите изучать. Первый урок бесплатный — можно попробовать, прежде чем решить.

Если нужна помощь, нажмите кнопку помощника внизу любой страницы.$t$, $t$В мой аккаунт$t$),
  ('trial_recap', 'es', $t$¿Qué tal tu primera lección de «{course}»?$t$, $t$Hola, {name}:

Vimos que probaste la primera lección de «{course}». Esperamos que te haya gustado.

El resto del programa te espera en tu cuenta, junto con un asistente de estudio que resume cada lección y responde tus preguntas.$t$, $t$Seguir aprendiendo$t$),
  ('trial_recap', 'de', $t$Wie war deine erste Lektion in „{course}“?$t$, $t$Hallo {name},

wir haben gesehen, dass du die erste Lektion von „{course}“ ausprobiert hast. Wir hoffen, sie hat dir gefallen.

Der Rest des Programms wartet in deinem Konto – zusammen mit einem Lernassistenten, der jede Lektion zusammenfasst und deine Fragen beantwortet.$t$, $t$Weiterlernen$t$),
  ('trial_recap', 'fr', $t$Comment s’est passée votre première leçon de « {course} » ?$t$, $t$Bonjour {name},

Nous avons vu que vous avez essayé la première leçon de « {course} ». Nous espérons qu’elle vous a plu.

La suite du programme vous attend dans votre compte, avec un assistant d’étude qui résume chaque leçon et répond à vos questions.$t$, $t$Continuer à apprendre$t$),
  ('trial_recap', 'pt', $t$Como foi sua primeira aula de “{course}”?$t$, $t$Olá, {name},

Vimos que você experimentou a primeira aula de “{course}”. Esperamos que tenha gostado.

O restante do programa espera por você na sua conta, junto com um assistente de estudo que resume cada aula e responde às suas perguntas.$t$, $t$Continuar aprendendo$t$),
  ('trial_recap', 'ru', $t$Как вам первый урок «{course}»?$t$, $t$Здравствуйте, {name}!

Мы видим, что вы попробовали первый урок «{course}». Надеемся, он вам понравился.

Остальная часть программы ждёт вас в аккаунте — вместе с учебным помощником, который кратко пересказывает каждый урок и отвечает на вопросы.$t$, $t$Продолжить обучение$t$),
  ('what_next', 'es', $t$Tu siguiente paso en «{course}»$t$, $t$Hola, {name}:

Si «{course}» es para ti, puedes abrir ahora el programa completo y pagar de una vez o en cuotas mensuales, cuando estén disponibles.

Además, tienes una garantía de reembolso de 14 días según nuestra política de pagos y reembolsos.$t$, $t$Abrir el programa completo$t$),
  ('what_next', 'de', $t$Dein nächster Schritt in „{course}“$t$, $t$Hallo {name},

wenn „{course}“ zu dir passt, kannst du jetzt das ganze Programm freischalten und auf einmal oder – wo angeboten – in Monatsraten zahlen.

Dazu gilt eine 14-tägige Rückerstattungsgarantie gemäß unseren Zahlungs- und Erstattungsbedingungen.$t$, $t$Ganzes Programm freischalten$t$),
  ('what_next', 'fr', $t$Votre prochaine étape dans « {course} »$t$, $t$Bonjour {name},

Si « {course} » vous convient, vous pouvez ouvrir dès maintenant le programme complet et payer en une fois, ou en mensualités lorsqu’elles sont proposées.

Vous bénéficiez aussi d’une garantie de remboursement de 14 jours selon notre politique de paiement et de remboursement.$t$, $t$Ouvrir le programme complet$t$),
  ('what_next', 'pt', $t$Seu próximo passo em “{course}”$t$, $t$Olá, {name},

Se “{course}” é para você, já pode abrir o programa completo e pagar de uma vez ou em parcelas mensais, quando disponíveis.

Você também conta com uma garantia de reembolso de 14 dias, conforme nossa política de pagamento e reembolso.$t$, $t$Abrir o programa completo$t$),
  ('what_next', 'ru', $t$Ваш следующий шаг в «{course}»$t$, $t$Здравствуйте, {name}!

Если «{course}» вам подходит, вы можете открыть всю программу сейчас и оплатить сразу или ежемесячными платежами, где это доступно.

Также действует 14-дневная гарантия возврата согласно нашей политике оплаты и возвратов.$t$, $t$Открыть всю программу$t$),
  ('offer', 'es', $t$Tu lugar en «{course}» sigue guardado$t$, $t$Hola, {name}:

Ha pasado una semana desde que probaste «{course}». Tu progreso está guardado y puedes continuar donde lo dejaste cuando quieras.

Si tienes una pregunta antes de decidir, pregúntale al asistente del sitio y te responderá al instante.$t$, $t$Continuar donde lo dejé$t$),
  ('offer', 'de', $t$Dein Platz in „{course}“ ist noch frei$t$, $t$Hallo {name},

seit du „{course}“ ausprobiert hast, ist eine Woche vergangen. Dein Fortschritt ist gespeichert, und du kannst jederzeit dort weitermachen, wo du aufgehört hast.

Wenn du vor deiner Entscheidung eine Frage hast, frag den Assistenten auf der Seite – er antwortet sofort.$t$, $t$Dort weitermachen$t$),
  ('offer', 'fr', $t$Votre place dans « {course} » est toujours réservée$t$, $t$Bonjour {name},

Cela fait une semaine que vous avez essayé « {course} ». Votre progression est enregistrée et vous pouvez reprendre là où vous vous êtes arrêté(e), à tout moment.

Si vous avez une question avant de décider, posez-la à l’assistant du site : il répond tout de suite.$t$, $t$Reprendre où je me suis arrêté$t$),
  ('offer', 'pt', $t$Seu lugar em “{course}” continua guardado$t$, $t$Olá, {name},

Já faz uma semana que você experimentou “{course}”. Seu progresso está salvo e você pode continuar de onde parou quando quiser.

Se tiver uma pergunta antes de decidir, fale com o assistente do site e ele responderá na hora.$t$, $t$Continuar de onde parei$t$),
  ('offer', 'ru', $t$Ваше место в «{course}» сохранено$t$, $t$Здравствуйте, {name}!

Прошла неделя с тех пор, как вы попробовали «{course}». Ваш прогресс сохранён, и вы можете продолжить с того места, где остановились, в любое время.

Если перед решением есть вопрос, задайте его помощнику на сайте — он ответит сразу.$t$, $t$Продолжить с места остановки$t$),
  ('we_miss_you', 'es', $t$Te echamos de menos en «{course}»$t$, $t$Hola, {name}:

Hace una semana que no te vemos en «{course}». Incluso diez minutos hoy te mantienen en camino.

Si una lección se te hace difícil o algo no funciona, escribe al asistente del sitio y te ayudaremos.$t$, $t$Volver a mi lección$t$),
  ('we_miss_you', 'de', $t$Wir vermissen dich in „{course}“$t$, $t$Hallo {name},

wir haben dich seit einer Woche nicht mehr in „{course}“ gesehen. Schon zehn Minuten heute halten dich auf Kurs.

Wenn eine Lektion schwierig ist oder etwas nicht funktioniert, schreib dem Assistenten auf der Seite – wir helfen dir.$t$, $t$Zurück zur Lektion$t$),
  ('we_miss_you', 'fr', $t$Vous nous manquez dans « {course} »$t$, $t$Bonjour {name},

Nous ne vous avons pas vu(e) dans « {course} » depuis une semaine. Même dix minutes aujourd’hui vous gardent sur la bonne voie.

Si une leçon est difficile ou si quelque chose ne fonctionne pas, écrivez à l’assistant du site : nous vous aiderons.$t$, $t$Retour à ma leçon$t$),
  ('we_miss_you', 'pt', $t$Sentimos sua falta em “{course}”$t$, $t$Olá, {name},

Faz uma semana que não vemos você em “{course}”. Até dez minutos hoje mantêm você no caminho.

Se uma aula estiver difícil ou algo não funcionar, escreva para o assistente do site e nós ajudaremos.$t$, $t$Voltar à minha aula$t$),
  ('we_miss_you', 'ru', $t$Мы скучаем по вам в «{course}»$t$, $t$Здравствуйте, {name}!

Мы не видели вас в «{course}» уже неделю. Даже десять минут сегодня помогут не сбиться с пути.

Если урок даётся трудно или что-то не работает, напишите помощнику на сайте — мы поможем.$t$, $t$Вернуться к уроку$t$),
  ('exam_ready', 'es', $t$Terminaste «{course}»: el examen te espera$t$, $t$¡Bien hecho, {name}!

Completaste todas las lecciones de «{course}». El siguiente paso es el examen final y, después, tu certificado.

Consejo: usa el asistente de estudio para repasar los puntos clave y ponerte a prueba antes de empezar.$t$, $t$Empezar el examen$t$),
  ('exam_ready', 'de', $t$Du hast „{course}“ abgeschlossen: Die Prüfung wartet$t$, $t$Gut gemacht, {name}!

Du hast alle Lektionen von „{course}“ abgeschlossen. Der nächste Schritt ist die Abschlussprüfung, danach dein Zertifikat.

Tipp: Wiederhole mit dem Lernassistenten die wichtigsten Punkte und teste dich, bevor du beginnst.$t$, $t$Prüfung starten$t$),
  ('exam_ready', 'fr', $t$Vous avez terminé « {course} » : l’examen vous attend$t$, $t$Bravo, {name} !

Vous avez terminé toutes les leçons de « {course} ». L’étape suivante est l’examen final, puis votre certificat.

Conseil : utilisez l’assistant d’étude pour réviser les points clés et vous tester avant de commencer.$t$, $t$Commencer l’examen$t$),
  ('exam_ready', 'pt', $t$Você concluiu “{course}”: a prova está esperando$t$, $t$Muito bem, {name}!

Você concluiu todas as aulas de “{course}”. O próximo passo é a prova final e, depois, o seu certificado.

Dica: use o assistente de estudo para revisar os pontos principais e se testar antes de começar.$t$, $t$Começar a prova$t$),
  ('exam_ready', 'ru', $t$Вы прошли «{course}»: впереди экзамен$t$, $t$Отличная работа, {name}!

Вы завершили все уроки «{course}». Следующий шаг — итоговый экзамен, а затем сертификат.

Совет: с помощью учебного помощника повторите главное и проверьте себя перед началом.$t$, $t$Начать экзамен$t$),
  ('congrats', 'es', $t$¡Felicidades, {name}! Tu certificado de «{course}» está listo$t$, $t$¡Felicidades por este logro!

Tu certificado de «{course}» ya fue emitido. Puedes descargarlo y compartirlo desde tu cuenta, y tiene su propio enlace de verificación.

Estamos orgullosos de ti y te deseamos éxito en tu próximo paso.$t$, $t$Mi certificado$t$),
  ('congrats', 'de', $t$Glückwunsch, {name}! Dein Zertifikat für „{course}“ ist bereit$t$, $t$Herzlichen Glückwunsch zu diesem Erfolg!

Dein Zertifikat für „{course}“ wurde ausgestellt. Du kannst es in deinem Konto herunterladen und teilen; es hat einen eigenen Prüflink.

Wir sind stolz auf dich und wünschen dir viel Erfolg beim nächsten Schritt.$t$, $t$Mein Zertifikat$t$),
  ('congrats', 'fr', $t$Félicitations, {name} ! Votre certificat « {course} » est prêt$t$, $t$Félicitations pour cette réussite !

Votre certificat pour « {course} » a été délivré. Vous pouvez le télécharger et le partager depuis votre compte ; il dispose de son propre lien de vérification.

Nous sommes fiers de vous et vous souhaitons plein succès pour la suite.$t$, $t$Mon certificat$t$),
  ('congrats', 'pt', $t$Parabéns, {name}! Seu certificado de “{course}” está pronto$t$, $t$Parabéns por essa conquista!

Seu certificado de “{course}” foi emitido. Você pode baixá-lo e compartilhá-lo pela sua conta, e ele tem um link de verificação próprio.

Temos orgulho de você e desejamos sucesso no seu próximo passo.$t$, $t$Meu certificado$t$),
  ('congrats', 'ru', $t$Поздравляем, {name}! Ваш сертификат «{course}» готов$t$, $t$Поздравляем с этим достижением!

Ваш сертификат по «{course}» выдан. Его можно скачать и поделиться им из аккаунта, у него есть собственная ссылка для проверки.

Мы гордимся вами и желаем успехов в следующем шаге.$t$, $t$Мой сертификат$t$),
  ('review_request', 'es', $t$¿Qué te pareció «{course}»?$t$, $t$Hola, {name}:

¿Nos cuentas qué te pareció «{course}»? Tu opinión ayuda a otros estudiantes a elegir y nos ayuda a mejorar.

Toma un minuto desde la página del programa en tu cuenta.$t$, $t$Escribir una reseña$t$),
  ('review_request', 'de', $t$Wie hat dir „{course}“ gefallen?$t$, $t$Hallo {name},

magst du uns sagen, wie dir „{course}“ gefallen hat? Deine Bewertung hilft anderen bei der Wahl und uns beim Verbessern.

Es dauert eine Minute auf der Programmseite in deinem Konto.$t$, $t$Bewertung schreiben$t$),
  ('review_request', 'fr', $t$Qu’avez-vous pensé de « {course} » ?$t$, $t$Bonjour {name},

Pourriez-vous nous dire ce que vous avez pensé de « {course} » ? Votre avis aide d’autres apprenants à choisir et nous aide à progresser.

Cela prend une minute depuis la page du programme dans votre compte.$t$, $t$Donner mon avis$t$),
  ('review_request', 'pt', $t$O que você achou de “{course}”?$t$, $t$Olá, {name},

Pode nos contar o que achou de “{course}”? Sua avaliação ajuda outros alunos a escolher e nos ajuda a melhorar.

Leva um minuto na página do programa na sua conta.$t$, $t$Escrever uma avaliação$t$),
  ('review_request', 'ru', $t$Как вам «{course}»?$t$, $t$Здравствуйте, {name}!

Расскажите, пожалуйста, что вы думаете о «{course}». Ваш отзыв помогает другим выбрать и помогает нам становиться лучше.

Это займёт минуту на странице программы в вашем аккаунте.$t$, $t$Оставить отзыв$t$),
  ('expiry_notice', 'es', $t$Te quedan {days} días en «{course}»$t$, $t$Hola, {name}:

Tu acceso a «{course}» termina en {days} días. Es un buen momento para terminar las lecciones pendientes, presentar el examen y obtener tu certificado.

Si necesitas ayuda para organizarte, escribe al asistente del sitio.$t$, $t$Continuar ahora$t$),
  ('expiry_notice', 'de', $t$Noch {days} Tage in „{course}“$t$, $t$Hallo {name},

dein Zugang zu „{course}“ endet in {days} Tagen. Jetzt ist ein guter Zeitpunkt, die restlichen Lektionen abzuschließen, die Prüfung abzulegen und dein Zertifikat zu holen.

Wenn du Hilfe bei der Planung brauchst, schreib dem Assistenten auf der Seite.$t$, $t$Jetzt weitermachen$t$),
  ('expiry_notice', 'fr', $t$Plus que {days} jours dans « {course} »$t$, $t$Bonjour {name},

Votre accès à « {course} » se termine dans {days} jours. C’est le bon moment pour finir les leçons restantes, passer l’examen et obtenir votre certificat.

Besoin d’aide pour vous organiser ? Écrivez à l’assistant du site.$t$, $t$Continuer maintenant$t$),
  ('expiry_notice', 'pt', $t$Faltam {days} dias em “{course}”$t$, $t$Olá, {name},

Seu acesso a “{course}” termina em {days} dias. É um bom momento para concluir as aulas restantes, fazer a prova e obter seu certificado.

Se precisar de ajuda para se organizar, escreva para o assistente do site.$t$, $t$Continuar agora$t$),
  ('expiry_notice', 'ru', $t$Осталось {days} дн. в «{course}»$t$, $t$Здравствуйте, {name}!

Ваш доступ к «{course}» закончится через {days} дн. Самое время завершить оставшиеся уроки, сдать экзамен и получить сертификат.

Если нужна помощь с планированием, напишите помощнику на сайте.$t$, $t$Продолжить сейчас$t$),
  ('card_failed', 'es', $t$Tu último pago no se completó$t$, $t$Hola, {name}:

No pudimos cobrar tu último pago. Stripe lo intentará de nuevo automáticamente, pero el acceso a las lecciones queda en pausa hasta que el pago se complete.

Comprueba que tu tarjeta esté vigente y tenga saldo suficiente, o actualiza tu método de pago en tu cuenta.$t$, $t$Mi cuenta$t$),
  ('card_failed', 'de', $t$Deine letzte Zahlung ist nicht durchgegangen$t$, $t$Hallo {name},

wir konnten deine letzte Zahlung nicht einziehen. Stripe versucht es automatisch erneut, aber der Zugang zu den Lektionen ist pausiert, bis die Zahlung durchgeht.

Bitte prüfe, ob deine Karte gültig und gedeckt ist, oder aktualisiere deine Zahlungsmethode in deinem Konto.$t$, $t$Mein Konto$t$),
  ('card_failed', 'fr', $t$Votre dernier paiement n’a pas abouti$t$, $t$Bonjour {name},

Nous n’avons pas pu encaisser votre dernier paiement. Stripe réessaiera automatiquement, mais l’accès aux leçons est suspendu jusqu’à ce que le paiement aboutisse.

Vérifiez que votre carte est valide et suffisamment approvisionnée, ou mettez à jour votre moyen de paiement dans votre compte.$t$, $t$Mon compte$t$),
  ('card_failed', 'pt', $t$Seu último pagamento não foi concluído$t$, $t$Olá, {name},

Não conseguimos cobrar seu último pagamento. A Stripe tentará novamente de forma automática, mas o acesso às aulas fica pausado até o pagamento ser concluído.

Verifique se o cartão está válido e com saldo suficiente, ou atualize sua forma de pagamento na sua conta.$t$, $t$Minha conta$t$),
  ('card_failed', 'ru', $t$Последний платёж не прошёл$t$, $t$Здравствуйте, {name}!

Нам не удалось списать последний платёж. Stripe автоматически повторит попытку, но доступ к урокам приостановлен, пока платёж не пройдёт.

Проверьте, что карта действительна и на ней достаточно средств, или обновите способ оплаты в аккаунте.$t$, $t$Мой аккаунт$t$),
  ('card_failed_2', 'es', $t$Recordatorio: tu pago sigue pendiente$t$, $t$Hola, {name}:

Tu pago sigue pendiente y el acceso a las lecciones está en pausa.

En cuanto el pago se complete, todo volverá a la normalidad y tu progreso está guardado. Si necesitas ayuda, escribe al asistente del sitio.$t$, $t$Mi cuenta$t$),
  ('card_failed_2', 'de', $t$Erinnerung: Deine Zahlung ist noch offen$t$, $t$Hallo {name},

deine Zahlung ist noch offen, und der Zugang zu den Lektionen ist pausiert.

Sobald die Zahlung durchgeht, ist alles wie vorher, und dein Fortschritt bleibt gespeichert. Wenn du Hilfe brauchst, schreib dem Assistenten auf der Seite.$t$, $t$Mein Konto$t$),
  ('card_failed_2', 'fr', $t$Rappel : votre paiement est toujours en attente$t$, $t$Bonjour {name},

Votre paiement est toujours en attente et l’accès aux leçons est suspendu.

Dès que le paiement aboutit, tout redevient comme avant et votre progression est conservée. Besoin d’aide ? Écrivez à l’assistant du site.$t$, $t$Mon compte$t$),
  ('card_failed_2', 'pt', $t$Lembrete: seu pagamento ainda está pendente$t$, $t$Olá, {name},

Seu pagamento ainda está pendente e o acesso às aulas está pausado.

Assim que o pagamento for concluído, tudo volta ao normal e seu progresso continua salvo. Se precisar de ajuda, escreva para o assistente do site.$t$, $t$Minha conta$t$),
  ('card_failed_2', 'ru', $t$Напоминание: платёж всё ещё не прошёл$t$, $t$Здравствуйте, {name}!

Платёж всё ещё не прошёл, и доступ к урокам приостановлен.

Как только платёж пройдёт, всё вернётся, а ваш прогресс сохранён. Если нужна помощь, напишите помощнику на сайте.$t$, $t$Мой аккаунт$t$),
  ('checkout_help', 'en', $t$Did something stop your payment for “{course}”?$t$, $t$Hi {name},

You started paying for “{course}” but did not finish. If something got in the way (the card, the currency, the instalments), the assistant on the site can help at once.

Your place is saved: you can complete the payment from your account whenever you are ready.$t$, $t$Complete my payment$t$),
  ('checkout_help', 'ar', $t$هل واجهتك مشكلة في الدفع لـ«{course}»؟$t$, $t$مرحباً {name}،

بدأت الدفع لـ«{course}» ولم تُكمله. إن واجهتك مشكلة في البطاقة أو العملة أو الأقساط، يساعدك المساعد في الموقع فوراً.

مكانك محفوظ، ويمكنك إكمال الدفع من حسابك متى كنت جاهزاً.$t$, $t$أكمل الدفع$t$),
  ('checkout_help', 'he', $t$משהו עצר את התשלום על „{course}”?$t$, $t$שלום {name},

התחלת לשלם על „{course}” ולא סיימת. אם משהו הפריע (הכרטיס, המטבע, התשלומים), העוזר באתר יעזור מיד.

המקום שלך שמור: אפשר להשלים את התשלום מהחשבון בכל זמן.$t$, $t$להשלים את התשלום$t$),
  ('checkout_help', 'es', $t$¿Algo detuvo tu pago de «{course}»?$t$, $t$Hola, {name}:

Empezaste a pagar «{course}» pero no terminaste. Si algo te lo impidió (la tarjeta, la moneda, las cuotas), el asistente del sitio puede ayudarte al instante.

Tu lugar está guardado: puedes completar el pago desde tu cuenta cuando quieras.$t$, $t$Completar mi pago$t$),
  ('checkout_help', 'de', $t$Hat etwas deine Zahlung für „{course}“ gestoppt?$t$, $t$Hallo {name},

du hast mit der Zahlung für „{course}“ begonnen, sie aber nicht abgeschlossen. Wenn etwas im Weg war (Karte, Währung, Raten), hilft dir der Assistent auf der Seite sofort.

Dein Platz ist gespeichert: Du kannst die Zahlung jederzeit in deinem Konto abschließen.$t$, $t$Zahlung abschließen$t$),
  ('checkout_help', 'fr', $t$Un souci a-t-il interrompu votre paiement pour « {course} » ?$t$, $t$Bonjour {name},

Vous avez commencé à payer « {course} » sans terminer. Si quelque chose vous a bloqué (la carte, la devise, les mensualités), l’assistant du site peut vous aider tout de suite.

Votre place est réservée : vous pouvez finaliser le paiement depuis votre compte quand vous voulez.$t$, $t$Finaliser mon paiement$t$),
  ('checkout_help', 'pt', $t$Algo interrompeu seu pagamento de “{course}”?$t$, $t$Olá, {name},

Você começou a pagar “{course}”, mas não concluiu. Se algo atrapalhou (o cartão, a moeda, as parcelas), o assistente do site pode ajudar na hora.

Seu lugar está guardado: você pode concluir o pagamento pela sua conta quando quiser.$t$, $t$Concluir meu pagamento$t$),
  ('checkout_help', 'ru', $t$Что-то помешало оплатить «{course}»?$t$, $t$Здравствуйте, {name}!

Вы начали оплату «{course}», но не завершили её. Если что-то помешало (карта, валюта, рассрочка), помощник на сайте сразу поможет.

Ваше место сохранено: завершить оплату можно в аккаунте в любое время.$t$, $t$Завершить оплату$t$),
  ('checkout_reminder', 'en', $t$“{course}” is still waiting for you$t$, $t$Hi {name},

A quick reminder: your payment for “{course}” was not completed, so the program is not open yet.

You are covered by our 14-day refund policy, and you can ask the assistant on the site anything before you decide.$t$, $t$Open “{course}”$t$),
  ('checkout_reminder', 'ar', $t$«{course}» ما زال بانتظارك$t$, $t$مرحباً {name}،

تذكير سريع: لم يكتمل دفعك لـ«{course}»، لذلك لم يُفتح البرنامج بعد.

تشملك سياسة الاسترجاع خلال 14 يوماً، ويمكنك سؤال المساعد في الموقع عن أي شيء قبل أن تقرّر.$t$, $t$افتح «{course}»$t$),
  ('checkout_reminder', 'he', $t$„{course}” עדיין מחכה לך$t$, $t$שלום {name},

תזכורת קצרה: התשלום על „{course}” לא הושלם, ולכן התוכנית עדיין לא נפתחה.

מדיניות ההחזר של 14 יום חלה עליך, ואפשר לשאול את העוזר באתר כל שאלה לפני ההחלטה.$t$, $t$לפתוח את „{course}”$t$),
  ('checkout_reminder', 'es', $t$«{course}» todavía te espera$t$, $t$Hola, {name}:

Un breve recordatorio: tu pago de «{course}» no se completó, así que el programa aún no está abierto.

Te cubre nuestra política de reembolso de 14 días, y puedes preguntar al asistente del sitio lo que quieras antes de decidir.$t$, $t$Abrir «{course}»$t$),
  ('checkout_reminder', 'de', $t$„{course}“ wartet noch auf dich$t$, $t$Hallo {name},

kurze Erinnerung: Deine Zahlung für „{course}“ wurde nicht abgeschlossen, daher ist das Programm noch nicht freigeschaltet.

Es gilt unsere 14-tägige Rückerstattungsregel, und du kannst den Assistenten auf der Seite vor deiner Entscheidung alles fragen.$t$, $t$„{course}“ öffnen$t$),
  ('checkout_reminder', 'fr', $t$« {course} » vous attend toujours$t$, $t$Bonjour {name},

Petit rappel : votre paiement pour « {course} » n’a pas été finalisé, le programme n’est donc pas encore ouvert.

Vous êtes couvert(e) par notre politique de remboursement de 14 jours, et vous pouvez poser toutes vos questions à l’assistant du site avant de décider.$t$, $t$Ouvrir « {course} »$t$),
  ('checkout_reminder', 'pt', $t$“{course}” ainda está esperando por você$t$, $t$Olá, {name},

Um lembrete rápido: seu pagamento de “{course}” não foi concluído, então o programa ainda não foi aberto.

Você conta com nossa política de reembolso de 14 dias e pode perguntar qualquer coisa ao assistente do site antes de decidir.$t$, $t$Abrir “{course}”$t$),
  ('checkout_reminder', 'ru', $t$«{course}» всё ещё ждёт вас$t$, $t$Здравствуйте, {name}!

Короткое напоминание: оплата «{course}» не была завершена, поэтому программа ещё не открыта.

На вас распространяется наша 14-дневная политика возврата, и вы можете задать помощнику на сайте любые вопросы, прежде чем решить.$t$, $t$Открыть «{course}»$t$)
on conflict (key, lang) do update set subject = excluded.subject, body = excluded.body, cta = excluded.cta;
