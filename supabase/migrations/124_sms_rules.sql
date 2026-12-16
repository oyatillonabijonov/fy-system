-- 124: SMS rules (owner's task, 2026-12-16), in place of "no limit on the hour":
--   · an advertising text (kind promo) goes only 09:00–18:00 Tashkent whoever sends it (trigger, SMS page, client and
--     bitim card, test SMS); later ones wait for the next 09:00. A reminder goes at once.
--   · the kind is ours, set by an admin per text (set_sms_template_kind); Eskiz's own label no longer decides it, and a
--     new or changed text is advertising until an admin says otherwise.
--   · sms_campaigns.send_at is the time it really goes; sms_take() re-checks right before each send, so a trigger SMS
--     that waited doesn't go to a bitim that has left the stage.
--   · a trigger SMS over the daily limit is put on the next free day's 09:00, not dropped.
-- Deploy: stop the old worker first — its template sync would write Eskiz's labels over the kinds.
BEGIN;

-- ── When an SMS of this kind goes, asked at p_at: [09:00, 18:00) for advertising
CREATE OR REPLACE FUNCTION public.sms_next_send(p_kind text, p_at timestamptz)
RETURNS timestamptz LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN p_kind = 'reminder' OR (l::time >= '09:00' AND l::time < '18:00') THEN p_at
              ELSE (l::date + CASE WHEN l::time < '09:00' THEN 0 ELSE 1 END + time '09:00') AT TIME ZONE 'Asia/Tashkent' END
  FROM (SELECT p_at AT TIME ZONE 'Asia/Tashkent' AS l) x $$;

-- Every writer's send_at (the RPCs, triggers, the test SMS, the worker) passes here
CREATE OR REPLACE FUNCTION public.sms_campaign_hours()
RETURNS trigger LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  NEW.send_at := public.sms_next_send(NEW.kind, NEW.send_at);
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS trigger_sms_campaign_hours ON public.sms_campaigns;
CREATE TRIGGER trigger_sms_campaign_hours BEFORE INSERT OR UPDATE OF kind, send_at ON public.sms_campaigns
  FOR EACH ROW EXECUTE FUNCTION public.sms_campaign_hours();

-- ── The kind of a text
-- 095's guard; new here: a row without a kind gets its twin's (the same text in Eskiz again) or promo, and a changed
-- text starts over, whatever its state
CREATE OR REPLACE FUNCTION public.guard_sms_template()
RETURNS trigger LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF current_user IN ('authenticated', 'anon') THEN
    IF TG_OP = 'INSERT' THEN
      IF NEW.status NOT IN ('draft', 'moderation') OR NEW.eskiz_id IS NOT NULL OR NEW.kind IS NOT NULL
         OR NEW.pattern IS NOT NULL OR NEW.submitted_at IS NOT NULL OR NEW.checked_at IS NOT NULL OR NEW.error IS NOT NULL THEN
        RAISE EXCEPTION 'Shablon holatini faqat tizim belgilaydi' USING ERRCODE = '42501';
      END IF;
    ELSE
      IF (NEW.eskiz_id, NEW.kind, NEW.pattern, NEW.submitted_at, NEW.checked_at, NEW.error) IS DISTINCT FROM (OLD.eskiz_id, OLD.kind, OLD.pattern, OLD.submitted_at, OLD.checked_at, OLD.error)
         OR (NEW.status IS DISTINCT FROM OLD.status AND (NEW.status NOT IN ('draft', 'moderation') OR OLD.status = 'approved')) THEN
        RAISE EXCEPTION 'Shablon holatini faqat tizim belgilaydi' USING ERRCODE = '42501';
      END IF;
      IF NEW.text IS DISTINCT FROM OLD.text THEN
        NEW.kind := NULL;
        IF OLD.status <> 'draft' THEN
          NEW.status := 'moderation'; NEW.eskiz_id := NULL; NEW.pattern := NULL; NEW.submitted_at := NULL; NEW.error := NULL;
        END IF;
      END IF;
    END IF;
  END IF;
  IF NEW.kind IS NULL THEN
    NEW.kind := COALESCE((SELECT t.kind FROM public.sms_templates t
                          WHERE t.id <> NEW.id AND t.kind IS NOT NULL
                            AND public.sms_text_key(COALESCE(t.pattern, t.text)) = public.sms_text_key(COALESCE(NEW.pattern, NEW.text))
                          LIMIT 1), 'promo');
  END IF;
  RETURN NEW;
END $$;

-- Admin: the kind of a text and its twins; what is still waiting follows. Eskiz isn't asked again — its text is untouched.
CREATE OR REPLACE FUNCTION public.set_sms_template_kind(p_template uuid, p_kind text)
RETURNS int LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_ids uuid[];
BEGIN
  IF NOT public.is_admin(auth.uid()) THEN RAISE EXCEPTION 'Matn turini faqat admin o''zgartiradi' USING ERRCODE = 'insufficient_privilege'; END IF;
  IF p_kind IS NULL OR p_kind NOT IN ('promo', 'reminder') THEN RAISE EXCEPTION 'Noto''g''ri tur' USING ERRCODE = 'check_violation'; END IF;
  SELECT array_agg(id) INTO v_ids FROM public.sms_templates
  WHERE public.sms_text_key(COALESCE(pattern, text)) = (SELECT public.sms_text_key(COALESCE(pattern, text)) FROM public.sms_templates WHERE id = p_template);
  UPDATE public.sms_templates SET kind = p_kind WHERE id = ANY (v_ids);
  UPDATE public.sms_campaigns c SET kind = p_kind
  WHERE c.template_id = ANY (v_ids) AND c.kind <> p_kind AND EXISTS (SELECT 1 FROM public.sms_messages m WHERE m.campaign_id = c.id AND m.status = 'queued');
  RETURN COALESCE(array_length(v_ids, 1), 0);
END $$;
REVOKE ALL ON FUNCTION public.set_sms_template_kind(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_sms_template_kind(uuid, text) TO authenticated;

-- Today's texts: the payment confirmation and the app's sign-in code are reminders, everything else is advertising
UPDATE public.sms_templates SET kind = CASE WHEN public.sms_text_key(text) LIKE 'to_lovingiz qabul qilindi%' OR public.sms_text_key(text) LIKE '%tasdiqlash kodi%' THEN 'reminder' ELSE 'promo' END;
UPDATE public.sms_campaigns c SET kind = t.kind FROM public.sms_templates t
WHERE t.id = c.template_id AND EXISTS (SELECT 1 FROM public.sms_messages m WHERE m.campaign_id = c.id AND m.status = 'queued');

-- 083's free-text send let the caller name the kind (and kept 9–21); the web stopped using it in 095
REVOKE EXECUTE ON FUNCTION public.send_sms(text, text, uuid[]) FROM authenticated;

-- ── Does the run still hold? 122's checks, shared by the run itself and by its SMS that waited (p_queued). NULL = yes.
CREATE OR REPLACE FUNCTION public.crm_trigger_stale(r public.crm_trigger_runs, t public.crm_triggers, l public.crm_leads, ep public.event_participants, p_queued boolean)
RETURNS text LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.crm_pipelines WHERE id = t.pipeline_id AND triggers_enabled) THEN
    RETURN 'Voronka triggerlari o''chiq';
  ELSIF NOT t.enabled OR t.archived_at IS NOT NULL THEN
    RETURN 'Trigger o''chiq';
  -- Another voronka is another event (and may have triggers off): nothing follows a bitim there
  ELSIF r.lead_id IS NOT NULL AND l.pipeline_id IS DISTINCT FROM t.pipeline_id THEN
    RETURN 'Bitim boshqa voronkaga o''tgan';
  -- The brake: triggers can feed each other in ways no single rule sees (no open task → a task → overdue → close …)
  ELSIF NOT p_queued AND r.lead_id IS NOT NULL AND (SELECT count(*) FROM public.crm_trigger_runs x WHERE x.lead_id = r.lead_id AND x.trigger_id = r.trigger_id
                                   AND x.status = 'done' AND x.finished_at > now() - interval '24 hours') >= 5 THEN
    RETURN 'Aylanib qoldi: 24 soatda 5 martadan ko''p';
  -- Where the bitim is. Stage runs: still in the same entry. All-stages runs: still open. Participant runs have no bitim.
  ELSIF r.entry_id IS NOT NULL AND t.stage_id IS DISTINCT FROM (SELECT stage_id FROM public.crm_lead_stage_entries WHERE id = r.entry_id) THEN
    RETURN 'Trigger o''zgartirildi';
  ELSIF r.entry_id IS NOT NULL AND (l.id IS NULL OR r.entry_id IS DISTINCT FROM (SELECT max(id) FROM public.crm_lead_stage_entries WHERE lead_id = l.id)) THEN
    RETURN 'Bitim bosqichdan chiqqan';
  ELSIF r.entry_id IS NULL AND r.lead_id IS NOT NULL AND t.stage_id IS NULL AND (COALESCE(l.is_lost, false)
        OR COALESCE(l.is_won, false) AND NOT (p_queued AND t.event IN ('pay_partial', 'pay_full'))) THEN   -- a bitim paid, then won: its payment SMS still goes
    RETURN 'Bitim yopilgan';
  ELSIF r.entry_id IS NULL AND r.lead_id IS NOT NULL AND t.stage_id IS NOT NULL AND l.stage_id IS DISTINCT FROM t.stage_id THEN
    RETURN 'Bitim bosqichdan chiqqan';
  ELSIF r.lead_id IS NULL AND t.action <> 'sms' THEN
    RETURN 'Ishtirokchilarga faqat SMS yuboriladi';
  ELSIF r.lead_id IS NULL AND NOT COALESCE(ep.paid > 0, false) THEN
    RETURN 'To''lov qaytarilgan';
  ELSIF r.lead_id IS NULL AND ep.no_show_at IS NOT NULL THEN
    RETURN 'Qatnashmagan';
  -- What happened may no longer be so
  ELSIF t.event = 'pay_partial' AND NOT COALESCE(ep.paid > 0 AND ep.paid < ep.price AND ep.no_show_at IS NULL, false) THEN
    RETURN 'To''lov to''liq bo''lgan';
  ELSIF t.event = 'pay_full' AND NOT COALESCE(ep.price > 0 AND ep.paid >= ep.price AND ep.no_show_at IS NULL, false) THEN
    RETURN 'To''lov qaytarilgan';
  ELSIF t.event = 'task_overdue' AND NOT EXISTS (SELECT 1 FROM public.crm_tasks WHERE id = split_part(r.event_key, ':', 2)::uuid AND NOT is_done AND due_date < now()) THEN
    RETURN 'Vazifa yopilgan yoki ko''chirilgan';
  ELSIF t.event = 'no_open_tasks' AND EXISTS (SELECT 1 FROM public.crm_tasks WHERE lead_id = l.id AND NOT is_done) THEN
    RETURN 'Ochiq vazifa bor';
  ELSIF t.event_cfg->>'photos' = 'true' AND NOT public.crm_photos_ready(t.id) THEN
    RETURN 'Suratlar havolasi yo''q';
  ELSIF r.event_key LIKE 'entry:%' AND (SELECT answer FROM public.crm_call_results WHERE entry_id = r.entry_id ORDER BY id DESC LIMIT 1) = 'later' THEN
    RETURN 'Mijoz keyinroq dedi';
  ELSIF r.event_key LIKE 'entry:%'
        AND EXISTS (SELECT 1 FROM public.crm_stages s JOIN public.crm_lead_stage_entries e ON e.stage_id = s.id WHERE e.id = r.entry_id AND s.ask_call_result AND e.via <> 'create')
        AND NOT EXISTS (SELECT 1 FROM public.crm_call_results WHERE entry_id = r.entry_id) THEN
    RETURN 'Qo''ng''iroq natijasi yo''q';
  END IF;
  RETURN NULL;
END $$;

-- The voronka's event is over (122's check): only a lost stage with a general or a coming event's text still sends
CREATE OR REPLACE FUNCTION public.crm_trigger_event_over(t public.crm_triggers, l public.crm_leads, tp public.sms_templates, p_day date)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT t.event <> 'event_after' AND EXISTS (SELECT 1 FROM public.crm_pipelines p JOIN public.events e ON e.id = p.event_id
                      WHERE p.id = t.pipeline_id AND (COALESCE(e.end_date, e.date) AT TIME ZONE 'Asia/Tashkent')::date < p_day)
              AND NOT (COALESCE(l.is_lost, false) AND (COALESCE(tp.is_general, false) OR EXISTS (SELECT 1 FROM public.events e2 WHERE e2.id = tp.event_id
                                       AND (COALESCE(e2.end_date, e2.date) AT TIME ZONE 'Asia/Tashkent')::date >= p_day))) $$;

-- The Tashkent day a run's SMS goes (runs before 124 went the day they ran)
CREATE OR REPLACE FUNCTION public.crm_run_sms_day(p_result jsonb, p_finished timestamptz)
RETURNS date LANGUAGE sql STABLE AS $$ SELECT (COALESCE((p_result->>'send_at')::timestamptz, p_finished) AT TIME ZONE 'Asia/Tashkent')::date $$;

-- ── 122's execute: the checks above, the hour and the next free day. p_now is for the tests.
DROP FUNCTION IF EXISTS public.crm_trigger_execute(bigint, boolean, text[]);
CREATE OR REPLACE FUNCTION public.crm_trigger_execute(p_run bigint, p_dry_run boolean DEFAULT true, p_test_phones text[] DEFAULT '{}', p_now timestamptz DEFAULT now())
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  r public.crm_trigger_runs; t public.crm_triggers; l public.crm_leads;
  c jsonb; v_status text := 'done'; v_reason text; v_res jsonb; v_what text;
  v_task uuid; v_owner uuid; v_n int;
  tp public.sms_templates; cl public.clients; v_imp boolean; v_key text; v_campaign uuid; v_dry boolean;
  v_today date := (p_now AT TIME ZONE 'Asia/Tashkent')::date; v_max int; v_at timestamptz; v_day date;
  ep public.event_participants; v_ids uuid[]; v_chats text[]; v_names text;
BEGIN
  SELECT * INTO r FROM public.crm_trigger_runs WHERE id = p_run FOR UPDATE;
  IF NOT FOUND OR r.status <> 'running' THEN RETURN jsonb_build_object('status', 'noop'); END IF;
  SELECT * INTO t FROM public.crm_triggers WHERE id = r.trigger_id;
  -- the lock first: a seller's move in flight commits before we look (its entry is then the latest), and no move
  -- starts while we act — otherwise a stale run could override the seller's choice
  SELECT * INTO l FROM public.crm_leads WHERE id = r.lead_id FOR UPDATE;
  SELECT * INTO ep FROM public.event_participants WHERE id = r.participant_id;
  c := t.action_cfg;

  v_reason := public.crm_trigger_stale(r, t, l, ep, false);
  IF v_reason IS NOT NULL THEN
    v_status := 'skipped';
  ELSE
    BEGIN
      CASE t.action
      WHEN 'task_open' THEN
        IF COALESCE(c->>'kind', 'call') = 'call'
           AND EXISTS (SELECT 1 FROM public.crm_tasks WHERE lead_id = l.id AND kind = 'call' AND NOT is_done) THEN
          v_status := 'skipped'; v_reason := 'Ochiq qo''ng''iroq vazifasi bor';
        ELSE
          INSERT INTO public.crm_tasks (lead_id, kind, text, due_date, assignee_id, created_by, trigger_run_id)
          VALUES (l.id, COALESCE(c->>'kind', 'call'), COALESCE(c->>'text', ''),
                  public.crm_task_due(now(), COALESCE(c->'due', '{}'::jsonb)),
                  CASE WHEN COALESCE(c->>'assignee', 'owner') = 'owner' THEN l.responsible_user_id ELSE (c->>'assignee')::uuid END,
                  NULL, r.id)
          RETURNING id INTO v_task;
          v_res := jsonb_build_object('task_id', v_task); v_what := 'vazifa ochildi';
        END IF;
      WHEN 'tasks_close' THEN
        UPDATE public.crm_tasks SET is_done = true, result = 'Trigger yopdi'
        WHERE lead_id = l.id AND NOT is_done AND (COALESCE(c->>'scope', 'all') = 'all' OR trigger_run_id IS NOT NULL);
        GET DIAGNOSTICS v_n = ROW_COUNT;
        v_res := jsonb_build_object('closed', v_n); v_what := v_n || ' ta vazifa yopildi';
      WHEN 'stage_set' THEN
        IF l.stage_id = (c->>'stage_id')::uuid THEN
          v_status := 'skipped'; v_reason := 'Bitim allaqachon shu bosqichda';
        ELSE
          PERFORM set_config('fy.by_trigger', 'on', true);
          UPDATE public.crm_leads SET stage_id = (c->>'stage_id')::uuid, loss_reason = COALESCE(c->>'loss_reason', loss_reason)
          WHERE id = l.id;
          PERFORM set_config('fy.by_trigger', 'off', true);
          v_res := jsonb_build_object('stage_id', c->>'stage_id');
          v_what := 'bosqich o''zgardi: ' || (SELECT name FROM public.crm_stages WHERE id = (c->>'stage_id')::uuid);
        END IF;
      WHEN 'owner_set' THEN
        -- ponytail: round robin by this trigger's own history (latest done run per person); no counter table
        SELECT u.id INTO v_owner
        FROM unnest(ARRAY(SELECT jsonb_array_elements_text(COALESCE(c->'users', '[]'::jsonb))::uuid)) WITH ORDINALITY AS u(id, pos)
        JOIN public.profiles p ON p.id = u.id AND p.is_active
        LEFT JOIN LATERAL (SELECT max(x.id) AS last FROM public.crm_trigger_runs x
                           WHERE x.trigger_id = t.id AND x.status = 'done' AND x.result->>'owner' = u.id::text) h ON true
        ORDER BY CASE WHEN c->>'mode' = 'round_robin' THEN COALESCE(h.last, 0) ELSE 0 END, u.pos
        LIMIT 1;
        IF v_owner IS NULL THEN
          v_status := 'skipped'; v_reason := 'Faol xodim yo''q';
        ELSE
          PERFORM set_config('fy.by_trigger', 'on', true);   -- crm_owner_event: no owner_set answers this
          UPDATE public.crm_leads SET responsible_user_id = v_owner WHERE id = l.id;
          PERFORM set_config('fy.by_trigger', 'off', true);
          v_res := jsonb_build_object('owner', v_owner);
          v_what := 'mas''ul: ' || COALESCE((SELECT full_name FROM public.profiles WHERE id = v_owner), '—');
        END IF;
      WHEN 'sms' THEN
        SELECT * INTO tp FROM public.sms_templates WHERE id = (c->>'template_id')::uuid;
        SELECT * INTO cl FROM public.clients WHERE id = COALESCE(l.client_id, ep.contact_id);
        IF cl.id IS NULL AND l.id IS NULL THEN   -- a participant without a card: theirs by phone (its "no SMS" counts), else the bare number
          SELECT * INTO cl FROM public.clients WHERE phone = public.normalize_phone(ep.phone);
          IF cl.id IS NULL THEN cl.phone := public.normalize_phone(ep.phone); END IF;
        END IF;
        v_imp := COALESCE((c->>'important')::boolean, false);
        -- what goes out is Eskiz's approved pattern (a moderator may have changed our text), and only a fixed one
        IF tp.id IS NULL OR tp.status <> 'approved' OR tp.hidden OR tp.kind IS NULL OR tp.pattern IS NULL OR tp.pattern ~ '%w|%d' THEN
          v_status := 'skipped'; v_reason := 'Shablon yaroqsiz';
        ELSIF cl.id IS NULL AND l.id IS NOT NULL THEN
          v_status := 'skipped'; v_reason := 'Mijoz yo''q';
        ELSIF cl.phone IS NULL OR cl.phone !~ '^\+998\d{9}$' THEN
          v_status := 'skipped'; v_reason := 'Raqam noto''g''ri';
        ELSIF cl.sms_opt_out THEN
          v_status := 'skipped'; v_reason := 'Mijoz SMS''dan voz kechgan';
        ELSIF public.crm_trigger_event_over(t, l, tp, v_today) THEN
          v_status := 'skipped'; v_reason := 'Tadbir o''tgan';
        ELSE
          v_key := public.sms_text_key(tp.pattern);
          v_at := public.sms_next_send(tp.kind, p_now);   -- an advertising text outside 09:00–18:00 waits, important or not
          v_dry := p_dry_run AND NOT (cl.phone = ANY (COALESCE(p_test_phones, '{}')));
          -- one number at a time: two runs for the same phone can't both pass the limits
          PERFORM pg_advisory_xact_lock(hashtext('sms:' || cl.phone));
          -- what waits for this number but no longer holds (the bitim left the stage and came back) frees its place first
          PERFORM public.crm_sms_recheck(m.id, p_now) FROM public.sms_messages m JOIN public.sms_campaigns s ON s.id = m.campaign_id
          WHERE m.phone = cl.phone AND m.status = 'queued' AND s.trigger_run_id IS NOT NULL AND s.send_at > p_now;
          -- the limits count only sends of the same kind: dry runs don't use up the real ones
          -- ponytail: limits count done sms runs by result jsonb (no index on phone); a column + index if runs grow large
          SELECT sms_per_lead_max INTO v_max FROM public.crm_pipelines WHERE id = t.pipeline_id;
          IF t.event_cfg->>'photos' = 'true' AND public.crm_photos_had(t.id, cl.phone) THEN
            v_status := 'skipped'; v_reason := 'Bu tadbir suratlari shu raqamga yuborilgan';
          ELSIF EXISTS (SELECT 1 FROM public.crm_trigger_runs x WHERE x.lead_id = l.id AND x.status = 'done' AND x.result->>'text_key' = v_key
                AND COALESCE((x.result->>'dry_run')::boolean, false) = v_dry) THEN
            v_status := 'skipped'; v_reason := 'Bu matn bitimga yuborilgan';
          ELSIF v_imp AND EXISTS (SELECT 1 FROM public.crm_trigger_runs x WHERE x.status = 'done' AND x.result->>'phone' = cl.phone
                        AND x.result->>'text_key' = v_key AND public.crm_run_sms_day(x.result, x.finished_at) = (v_at AT TIME ZONE 'Asia/Tashkent')::date
                AND COALESCE((x.result->>'dry_run')::boolean, false) = v_dry) THEN
            v_status := 'skipped'; v_reason := 'Bugun shu raqamga yuborilgan';
          ELSIF NOT v_imp AND (SELECT count(*) FROM public.crm_trigger_runs x WHERE x.lead_id = l.id AND x.status = 'done'
                               AND x.result ? 'text_key' AND NOT COALESCE((x.result->>'important')::boolean, false)
                AND COALESCE((x.result->>'dry_run')::boolean, false) = v_dry) >= v_max THEN
            v_status := 'skipped'; v_reason := 'Bitim bo''yicha chegara (' || v_max || ')';
          ELSE
            -- one ordinary trigger SMS per number per day (whatever the text): a taken day moves this one to the next day's 09:00
            WHILE NOT v_imp LOOP
              v_day := (v_at AT TIME ZONE 'Asia/Tashkent')::date;
              EXIT WHEN NOT EXISTS (SELECT 1 FROM public.crm_trigger_runs x WHERE x.status = 'done' AND x.result->>'phone' = cl.phone
                                    AND (NOT COALESCE((x.result->>'important')::boolean, false) OR x.result->>'text_key' = v_key)
                                    AND public.crm_run_sms_day(x.result, x.finished_at) = v_day
                                    AND COALESCE((x.result->>'dry_run')::boolean, false) = v_dry);
              v_at := (v_day + 1 + time '09:00') AT TIME ZONE 'Asia/Tashkent';
            END LOOP;
            v_res := jsonb_build_object('template_id', tp.id, 'text_key', v_key, 'phone', cl.phone, 'important', v_imp, 'dry_run', v_dry, 'send_at', v_at);
            IF v_dry THEN
              v_what := 'SMS — sinov rejimi, yuborilmadi';
            ELSE
              INSERT INTO public.sms_campaigns (kind, text, created_by, created_at, send_at, template_id, any_hour, trigger_run_id)
              VALUES (tp.kind, tp.pattern, NULL, p_now, v_at, tp.id, true, r.id) RETURNING id INTO v_campaign;
              INSERT INTO public.sms_messages (campaign_id, client_id, phone, text) VALUES (v_campaign, cl.id, cl.phone, tp.pattern);
              PERFORM pg_notify('sms_outbox', v_campaign::text);
              v_res := v_res || jsonb_build_object('campaign_id', v_campaign);
              v_what := CASE WHEN v_at > p_now THEN 'SMS navbatda, ' || to_char(v_at AT TIME ZONE 'Asia/Tashkent', 'DD.MM HH24:MI') || ' da ketadi' ELSE 'SMS yuborildi' END;
            END IF;
          END IF;
        END IF;
      WHEN 'notify_staff' THEN
        v_ids := CASE WHEN COALESCE(c->>'to', 'owner') = 'owner' THEN ARRAY[l.responsible_user_id]
                      ELSE ARRAY(SELECT jsonb_array_elements_text(COALESCE(c->'users', '[]'::jsonb))::uuid) END;
        SELECT array_agg(telegram_chat_id::text) FILTER (WHERE telegram_chat_id IS NOT NULL),
               COALESCE(string_agg(full_name, ', ' ORDER BY full_name) FILTER (WHERE telegram_chat_id IS NOT NULL) || COALESCE(' (Start bosmagan: ' || string_agg(full_name, ', ' ORDER BY full_name) FILTER (WHERE telegram_chat_id IS NULL) || ')', ''),
                        string_agg(full_name, ', ' ORDER BY full_name))
        INTO v_chats, v_names FROM public.profiles WHERE id = ANY (v_ids) AND COALESCE(is_active, true);
        IF v_names IS NULL THEN
          v_status := 'skipped'; v_reason := CASE WHEN COALESCE(c->>'to', 'owner') = 'owner' THEN 'Bitimda mas''ul yo''q' ELSE 'Faol xodim yo''q' END;
        ELSIF v_chats IS NULL THEN
          v_status := 'skipped'; v_reason := 'Botda Start bosilmagan: ' || v_names;
        ELSE
          -- the worker sends it after this commits
          v_res := jsonb_build_object('chats', to_jsonb(v_chats), 'text', COALESCE(c->>'text', t.name), 'lead_id', l.id,
                     'lead', COALESCE((SELECT full_name FROM public.clients WHERE id = l.client_id), l.name),
                     'stage', (SELECT name FROM public.crm_stages WHERE id = l.stage_id), 'pipeline', (SELECT name FROM public.crm_pipelines WHERE id = l.pipeline_id));
          v_what := 'xodimga xabar: ' || v_names;
        END IF;
      END CASE;
    EXCEPTION WHEN OTHERS THEN
      v_status := 'failed'; v_reason := SQLERRM; v_res := NULL;
    END;
  END IF;

  UPDATE public.crm_trigger_runs SET status = v_status, reason = v_reason, result = v_res, finished_at = p_now WHERE id = p_run;
  IF v_status = 'done' AND l.id IS NOT NULL THEN
    INSERT INTO public.crm_notes (lead_id, kind, text, meta, created_by)
    VALUES (l.id, 'trigger', 'Trigger «' || t.name || '»: ' || v_what,
            jsonb_build_object('trigger_id', t.id, 'run_id', r.id, 'action', t.action), NULL);
  END IF;
  RETURN jsonb_build_object('status', v_status, 'reason', v_reason, 'result', v_res);
END $$;
REVOKE ALL ON FUNCTION public.crm_trigger_execute(bigint, boolean, text[], timestamptz) FROM PUBLIC, anon, authenticated;

-- ── A trigger's SMS that waited: does it still hold? If not it is cancelled with the reason, its run becomes skipped (so
-- it stops counting in the limits) and the bitim's feed says so. Returns whether it may go.
CREATE OR REPLACE FUNCTION public.crm_sms_recheck(p_message bigint, p_now timestamptz)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  m public.sms_messages; c public.sms_campaigns; r public.crm_trigger_runs; t public.crm_triggers;
  l public.crm_leads; ep public.event_participants; tp public.sms_templates; v_why text;
BEGIN
  SELECT * INTO m FROM public.sms_messages WHERE id = p_message AND status = 'queued' FOR UPDATE;
  IF NOT FOUND THEN RETURN false; END IF;
  SELECT * INTO c FROM public.sms_campaigns WHERE id = m.campaign_id;
  SELECT * INTO r FROM public.crm_trigger_runs WHERE id = c.trigger_run_id;
  IF r.id IS NULL THEN
    v_why := 'Bitim yoki trigger o''chirilgan';   -- the run went with it
  ELSE
    SELECT * INTO t FROM public.crm_triggers WHERE id = r.trigger_id;
    SELECT * INTO l FROM public.crm_leads WHERE id = r.lead_id;
    SELECT * INTO ep FROM public.event_participants WHERE id = r.participant_id;
    SELECT * INTO tp FROM public.sms_templates WHERE id = c.template_id;
    v_why := public.crm_trigger_stale(r, t, l, ep, true);
    IF v_why IS NULL AND EXISTS (SELECT 1 FROM public.clients WHERE id = m.client_id AND sms_opt_out) THEN v_why := 'Mijoz SMS''dan voz kechgan'; END IF;
    IF v_why IS NULL AND public.crm_trigger_event_over(t, l, tp, (p_now AT TIME ZONE 'Asia/Tashkent')::date) THEN v_why := 'Tadbir o''tgan'; END IF;
  END IF;
  IF v_why IS NULL THEN RETURN true; END IF;

  UPDATE public.sms_messages SET status = 'cancelled', error = v_why, updated_at = now() WHERE id = m.id;
  UPDATE public.crm_trigger_runs SET status = 'skipped', reason = v_why, finished_at = p_now WHERE id = r.id;
  IF l.id IS NOT NULL THEN
    INSERT INTO public.crm_notes (lead_id, kind, text, meta, created_by)
    VALUES (l.id, 'trigger', 'Trigger «' || t.name || '»: SMS yuborilmadi — ' || v_why, jsonb_build_object('trigger_id', t.id, 'run_id', r.id, 'action', 'sms'), NULL);
  END IF;
  RETURN false;
END $$;

-- The worker asks this right before each send: true = send it now
CREATE OR REPLACE FUNCTION public.sms_take(p_message bigint, p_now timestamptz DEFAULT now())
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE c public.sms_campaigns;
BEGIN
  SELECT x.* INTO c FROM public.sms_campaigns x JOIN public.sms_messages m ON m.campaign_id = x.id WHERE m.id = p_message AND m.status = 'queued';
  IF NOT FOUND OR c.cancelled_at IS NOT NULL OR c.send_at > p_now OR public.sms_next_send(c.kind, p_now) > p_now THEN RETURN false; END IF;
  -- Only triggers queue any_hour rows without an author. One sent at once was checked when its run ran, and the same
  -- tick's next trigger may have moved the bitim on by design; 2 minutes = the worker was down, or this is a retry.
  IF c.any_hour AND c.created_by IS NULL AND (c.send_at > c.created_at OR c.created_at < p_now - interval '2 minutes') THEN
    RETURN public.crm_sms_recheck(p_message, p_now);
  END IF;
  RETURN true;
END $$;
REVOKE ALL ON FUNCTION public.sms_take(bigint, timestamptz), public.crm_sms_recheck(bigint, timestamptz), public.crm_trigger_stale(public.crm_trigger_runs, public.crm_triggers, public.crm_leads, public.event_participants, boolean),
  public.crm_trigger_event_over(public.crm_triggers, public.crm_leads, public.sms_templates, date) FROM PUBLIC, anon, authenticated;

-- ── Tarix: when Eskiz took it (the first and the last message of a send), beside when it was queued
CREATE OR REPLACE VIEW public.sms_campaign_stats WITH (security_invoker = true) AS
SELECT c.id, c.kind, c.text, c.created_at, c.created_by, p.full_name AS author,
       count(m.id)::int                                         AS total,
       count(m.id) FILTER (WHERE m.status = 'queued')::int      AS queued,
       count(m.id) FILTER (WHERE m.status = 'sent')::int        AS sent,
       count(m.id) FILTER (WHERE m.status = 'delivered')::int   AS delivered,
       count(m.id) FILTER (WHERE m.status = 'failed')::int      AS failed,
       c.send_at,
       count(m.id) FILTER (WHERE m.status = 'cancelled')::int   AS cancelled,
       t.title AS template_title,
       min(m.sent_at) AS first_sent_at,
       max(m.sent_at) AS last_sent_at
FROM sms_campaigns c
LEFT JOIN profiles p ON p.id = c.created_by
LEFT JOIN sms_templates t ON t.id = c.template_id
LEFT JOIN sms_messages m ON m.campaign_id = c.id
GROUP BY c.id, p.full_name, t.title;

-- 123's: an SMS still waiting for its hour isn't "sent" yet, a cancelled one says why
CREATE OR REPLACE FUNCTION public.event_photos_status(p_event uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE p public.event_photos; t record; r jsonb;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT (public.has_permission(auth.uid(), 'tadbirlar') OR public.has_permission(auth.uid(), 'sotuv-crmn')) THEN
    RAISE EXCEPTION 'Ruxsat yo''q' USING ERRCODE = 'insufficient_privilege';
  END IF;
  SELECT * INTO p FROM public.event_photos WHERE event_id = p_event;
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT x.id, x.pipeline_id, x.event_cfg, (x.enabled AND pl.triggers_enabled) AS on_ INTO t
  FROM public.crm_triggers x JOIN public.crm_pipelines pl ON pl.id = x.pipeline_id AND pl.event_id = p_event
  WHERE x.archived_at IS NULL AND x.event_cfg->>'photos' = 'true' ORDER BY (x.enabled AND pl.triggers_enabled) DESC, x.created_at LIMIT 1;
  WITH runs AS (   -- one line per phone: the SMS's own state when it went out, else the run's
    SELECT CASE WHEN m.status = 'queued' OR m.id IS NULL AND r.status IN ('pending', 'running') THEN 'waiting' WHEN m.status IN ('sent', 'delivered') THEN 'sent' ELSE 'failed' END AS st,
           CASE WHEN m.status = 'check' THEN 'Tekshirish kerak' WHEN m.status = 'cancelled' THEN COALESCE(m.error, 'Bekor qilindi') WHEN m.id IS NOT NULL THEN 'SMS yetmadi' WHEN (r.result->>'dry_run')::boolean THEN 'Sinov rejimi' ELSE COALESCE(r.reason, 'Xato') END AS why
    FROM public.crm_trigger_runs r
    JOIN public.crm_triggers x ON x.id = r.trigger_id AND x.event_cfg->>'photos' = 'true'
    JOIN public.event_participants ep ON ep.id = r.participant_id AND ep.event_id = p_event   -- the event it was for, whatever the voronka is linked to now
    LEFT JOIN public.sms_campaigns c ON c.trigger_run_id = r.id LEFT JOIN public.sms_messages m ON m.campaign_id = c.id
    WHERE r.reason IS DISTINCT FROM 'Bu tadbir suratlari shu raqamga yuborilgan')
  SELECT jsonb_build_object('code', p.code, 'url', p.url, 'opens', p.opens, 'locked', public.event_photos_locked(p.code),
    -- why nothing went: waiting for the link, or too late for it (the scan's own history lines)
    'state', CASE WHEN EXISTS (SELECT 1 FROM public.crm_trigger_runs WHERE event_key LIKE 'photos-expired:' || p_event || ':%') THEN 'expired'
                  WHEN EXISTS (SELECT 1 FROM public.crm_trigger_runs WHERE event_key LIKE 'photos-hold:' || p_event || ':%') THEN 'held' END,
    'recipients', (SELECT count(DISTINCT COALESCE(c.phone, public.normalize_phone(ep.phone), ep.id::text)) FROM public.event_participants ep LEFT JOIN public.clients c ON c.id = ep.contact_id
                   WHERE ep.event_id = p_event AND ep.paid > 0 AND ep.no_show_at IS NULL),
    'trigger', CASE WHEN t.id IS NOT NULL THEN jsonb_build_object('pipeline_id', t.pipeline_id, 'on', t.on_, 'days', (t.event_cfg->>'days')::int, 'at', t.event_cfg->>'at') END,
    'sent', (SELECT count(*) FROM runs WHERE st = 'sent'), 'waiting', (SELECT count(*) FROM runs WHERE st = 'waiting'),
    'failed', COALESCE((SELECT jsonb_agg(jsonb_build_object('reason', why, 'n', n) ORDER BY n DESC) FROM (SELECT why, count(*) AS n FROM runs WHERE st = 'failed' GROUP BY why) f), '[]'::jsonb)) INTO r;
  RETURN r;
END $$;

COMMIT;
