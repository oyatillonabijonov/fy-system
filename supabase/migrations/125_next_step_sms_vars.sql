-- 125: (1) a stage may ask when the next step is (crm_stages.ask_next_step): the seller's move asks for a time and opens
-- a task then; a move with no dialog (a trigger) opens a "set the date" task for today. (2) A trigger's SMS text may
-- hold the client's own data: {ism} {tadbir} {tadbir_sana} {tolangan_summa} {qoldiq_summa}.
BEGIN;

-- ═══ 1. The next step's date ═══════════════════════════════════════════════════════════════════════════════
ALTER TABLE public.crm_stages
  ADD COLUMN IF NOT EXISTS ask_next_step      boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS next_step_question text    NOT NULL DEFAULT 'Keyingi qadam qachon?' CHECK (btrim(next_step_question) <> ''),
  ADD COLUMN IF NOT EXISTS next_step_task     text    NOT NULL DEFAULT 'Keyingi qadam' CHECK (btrim(next_step_task) <> '');
-- one question per move, and only where the work goes on
ALTER TABLE public.crm_stages DROP CONSTRAINT IF EXISTS crm_stages_one_question;
ALTER TABLE public.crm_stages ADD CONSTRAINT crm_stages_one_question CHECK (NOT (ask_next_step AND (ask_call_result OR is_won OR is_lost)));
-- the bitim's one open "next step" task: a new date, the next asking stage or closing the bitim ends it
ALTER TABLE public.crm_tasks ADD COLUMN IF NOT EXISTS next_step boolean NOT NULL DEFAULT false;

ALTER TABLE public.crm_notes DROP CONSTRAINT IF EXISTS crm_notes_kind_check;
ALTER TABLE public.crm_notes ADD CONSTRAINT crm_notes_kind_check
  CHECK (kind IN ('note', 'created', 'stage', 'lead', 'merged', 'trigger', 'call_result', 'next_step'));

-- 121's, changed: not where the next step is asked already
CREATE OR REPLACE FUNCTION public.crm_stage_ask_default()
RETURNS trigger LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF TG_OP = 'UPDATE' THEN   -- renamed to it just now (a switch turned off by hand stays off)
    IF lower(btrim(OLD.name)) = 'qayta aloqa' THEN RETURN NEW; END IF;
  END IF;
  IF lower(btrim(NEW.name)) = 'qayta aloqa' AND NOT NEW.ask_next_step AND EXISTS (SELECT 1 FROM public.crm_pipelines WHERE id = NEW.pipeline_id AND NOT triggers_legacy) THEN
    NEW.ask_call_result := true;
  END IF;
  RETURN NEW;
END $$;

-- 122's, changed: the two blocks marked 125
CREATE OR REPLACE FUNCTION public.crm_lead_entry()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_via text; v_entry public.crm_lead_stage_entries; s public.crm_stages;
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.stage_id IS NOT DISTINCT FROM OLD.stage_id THEN RETURN NULL; END IF;
  v_via := CASE WHEN current_setting('fy.bulk', true) = 'on' THEN 'bulk'
                WHEN current_setting('fy.by_trigger', true) = 'on' THEN 'trigger'
                WHEN current_setting('fy.dialog', true) = 'on' THEN 'dialog'
                WHEN TG_OP = 'INSERT' THEN 'create' ELSE 'user' END;

  IF TG_OP = 'UPDATE' THEN
    UPDATE public.crm_trigger_runs SET status = 'cancelled', reason = 'Bosqichdan chiqdi', finished_at = now()
    WHERE lead_id = NEW.id AND status = 'pending' AND entry_id IS NOT NULL;
    UPDATE public.crm_tasks SET is_done = true, result = 'Bosqich o''zgardi'
    WHERE lead_id = NEW.id AND NOT is_done AND trigger_run_id IN (SELECT id FROM public.crm_trigger_runs WHERE lead_id = NEW.id AND entry_id IS NOT NULL);
  END IF;

  SELECT * INTO s FROM public.crm_stages WHERE id = NEW.stage_id;
  -- 125: the date set for an earlier stage ends where the next one is asked for, or where the bitim closes
  IF TG_OP = 'UPDATE' AND (s.ask_next_step OR s.is_won OR s.is_lost) THEN
    UPDATE public.crm_tasks SET is_done = true, result = 'Bosqich o''zgardi' WHERE lead_id = NEW.id AND NOT is_done AND next_step;
  END IF;

  INSERT INTO public.crm_lead_stage_entries (lead_id, stage_id, via) VALUES (NEW.id, NEW.stage_id, v_via)
  RETURNING * INTO v_entry;

  -- 121: in a stage that asks for the call result, moving in queues nothing — the answer does (crm_save_call_result)
  IF v_via <> 'bulk' AND (TG_OP = 'INSERT' OR NOT s.ask_call_result) THEN
    PERFORM public.crm_queue_entry(v_entry.id, 'entry:' || v_entry.id, v_entry.entered_at, TG_OP = 'INSERT', v_via = 'trigger');
  END IF;
  -- 125: moved with no dialog (a trigger, an old tab): the owner is asked by a task due today
  IF TG_OP = 'UPDATE' AND s.ask_next_step AND v_via IN ('trigger', 'user') THEN
    INSERT INTO public.crm_tasks (lead_id, kind, text, due_date, assignee_id, next_step)
    VALUES (NEW.id, 'other', 'Keyingi qadam sanasini belgilash: ' || s.next_step_question,
            ((now() AT TIME ZONE 'Asia/Tashkent')::date + time '23:59') AT TIME ZONE 'Asia/Tashkent', NEW.responsible_user_id, true);
  END IF;
  RETURN NULL;
END $$;

-- The answer: the move (p_stage, or NULL = the bitim is already there), the task and the feed row together
CREATE OR REPLACE FUNCTION public.set_next_step(p_lead uuid, p_at timestamptz, p_stage uuid DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE l public.crm_leads; s public.crm_stages;
BEGIN
  IF NOT public.has_permission(auth.uid(), 'sotuv-crmn') THEN RAISE EXCEPTION 'Ruxsat yo''q' USING ERRCODE = 'insufficient_privilege'; END IF;
  IF p_at IS NULL OR p_at <= now() THEN RAISE EXCEPTION 'Kelajakdagi vaqtni tanlang' USING ERRCODE = 'check_violation'; END IF;
  SELECT * INTO l FROM public.crm_leads WHERE id = p_lead FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Bitim topilmadi' USING ERRCODE = 'no_data_found'; END IF;
  SELECT * INTO s FROM public.crm_stages WHERE id = COALESCE(p_stage, l.stage_id);
  IF NOT COALESCE(s.ask_next_step, false) THEN RAISE EXCEPTION 'Bu bosqich keyingi qadam sanasini so''ramaydi' USING ERRCODE = 'check_violation'; END IF;
  IF s.id <> l.stage_id THEN
    PERFORM set_config('fy.dialog', 'on', true);
    UPDATE public.crm_leads SET pipeline_id = s.pipeline_id, stage_id = s.id WHERE id = l.id;
    PERFORM set_config('fy.dialog', 'off', true);
  END IF;
  UPDATE public.crm_tasks SET is_done = true, result = 'Yangi sana belgilandi' WHERE lead_id = l.id AND NOT is_done AND next_step;
  -- "Qayta qo'ng'iroq" is a call: it shows as one, and a trigger doesn't open a second call beside it
  INSERT INTO public.crm_tasks (lead_id, kind, text, due_date, assignee_id, next_step)
  VALUES (l.id, CASE WHEN s.next_step_task ~* 'qo.?ng.?iroq' THEN 'call' ELSE 'other' END, s.next_step_task, p_at, COALESCE(l.responsible_user_id, auth.uid()), true);
  INSERT INTO public.crm_notes (lead_id, kind, text, meta, created_by)
  VALUES (l.id, 'next_step', s.next_step_question || ' — ' || to_char(p_at AT TIME ZONE 'Asia/Tashkent', 'DD.MM HH24:MI'), jsonb_build_object('at', p_at), auth.uid());
END $$;
REVOKE ALL ON FUNCTION public.set_next_step(uuid, timestamptz, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_next_step(uuid, timestamptz, uuid) TO authenticated;

-- ═══ 2. The client's data in a trigger's SMS ═══════════════════════════════════════════════════════════════
-- Eskiz approves the text with its blanks as %w (one word) / %w{1,10} (up to ten: "5 000 000" is three) — amo-sync's
-- toPattern. Our own text keeps the blanks' names; the n-th hole of the approved pattern is the n-th blank.

-- The approved text with its holes filled. NULL = a value is missing or doesn't fit its hole, or the two don't line up.
CREATE OR REPLACE FUNCTION public.crm_sms_fill(p_text text, p_pattern text, p_vals jsonb)
RETURNS text LANGUAGE plpgsql IMMUTABLE SET search_path = public, pg_temp AS $$
DECLARE
  parts text[] := regexp_split_to_array(p_pattern, '%[wd](?:\{\d+,\d+\})?');
  holes text[] := ARRAY(SELECT m[1] FROM regexp_matches(p_pattern, '(%[wd](?:\{\d+,\d+\})?)', 'g') WITH ORDINALITY AS x(m, i) ORDER BY i);
  names text[] := ARRAY(SELECT m[1] FROM regexp_matches(p_text, '\{([^{}[:space:]]+)\}', 'g') WITH ORDINALITY AS x(m, i) ORDER BY i);
  v text; v_out text := parts[1];
BEGIN
  IF p_pattern IS NULL OR cardinality(holes) <> cardinality(names) THEN RETURN NULL; END IF;
  FOR i IN 1 .. cardinality(holes) LOOP
    v := NULLIF(btrim(p_vals->>names[i]), '');
    IF v IS NULL OR cardinality(regexp_split_to_array(v, '\s+')) > COALESCE(substring(holes[i] FROM ',(\d+)\}')::int, 1)
       OR (holes[i] LIKE '\%d%' AND v !~ '^[\d ]+$') THEN RETURN NULL; END IF;
    v_out := v_out || v || parts[i + 1];
  END LOOP;
  RETURN v_out;
END $$;

-- May a trigger send it: a fixed text, or one with only the names we can fill
CREATE OR REPLACE FUNCTION public.crm_sms_usable(p_text text, p_pattern text)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path = public, pg_temp AS $$
  SELECT public.crm_sms_fill(p_text, p_pattern, '{"ism": "1", "tadbir": "1", "tadbir_sana": "1", "tolangan_summa": "1", "qoldiq_summa": "1"}') IS NOT NULL $$;

-- 5000000 → "5 000 000"
CREATE OR REPLACE FUNCTION public.crm_sms_sum(p numeric)
RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT replace(to_char(round(p), 'FM999,999,999,999'), ',', ' ') $$;

-- "24-dekabr", "22-24-yanvar", "30-yanvardan 2-fevralgacha" (Tashkent days)
CREATE OR REPLACE FUNCTION public.crm_sms_days(p_from timestamptz, p_to timestamptz)
RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN a IS NULL THEN NULL WHEN b IS NULL OR b <= a THEN extract(day FROM a) || '-' || mon[extract(month FROM a)::int]
              WHEN date_trunc('month', a) = date_trunc('month', b) THEN extract(day FROM a) || '-' || extract(day FROM b) || '-' || mon[extract(month FROM a)::int]
              ELSE extract(day FROM a) || '-' || mon[extract(month FROM a)::int] || 'dan ' || extract(day FROM b) || '-' || mon[extract(month FROM b)::int] || 'gacha' END
  FROM (SELECT (p_from AT TIME ZONE 'Asia/Tashkent')::date AS a, (p_to AT TIME ZONE 'Asia/Tashkent')::date AS b,
               ARRAY['yanvar', 'fevral', 'mart', 'aprel', 'may', 'iyun', 'iyul', 'avgust', 'sentabr', 'oktabr', 'noyabr', 'dekabr'] AS mon) x $$;

-- What we know of this client at the voronka's event; a key with nothing to say is NULL (the SMS then doesn't go).
-- p_ep: the participant the run is about; without one, the client's own place at the event.
CREATE OR REPLACE FUNCTION public.crm_sms_vals(p_pipeline uuid, p_client public.clients, p_ep public.event_participants)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE e public.events; ep public.event_participants := p_ep; v_name text;
BEGIN
  SELECT x.* INTO e FROM public.events x JOIN public.crm_pipelines p ON p.event_id = x.id WHERE p.id = p_pipeline;
  IF ep.id IS NULL AND p_client.id IS NOT NULL THEN
    SELECT * INTO ep FROM public.event_participants WHERE event_id = e.id AND contact_id = p_client.id AND no_show_at IS NULL;
  END IF;
  v_name := split_part(btrim(COALESCE(p_client.full_name, ep.full_name, '')), ' ', 1);
  RETURN jsonb_build_object(
    'ism', CASE WHEN v_name !~ '^[+(]?\d' THEN NULLIF(translate(v_name, 'ʻʼ’‘`', ''''''''''''), '') END,   -- a call's client is named by the number
    'tadbir', NULLIF(btrim(translate(split_part(e.name, '|', 1), 'ʻʼ’‘`', '''''''''''')), ''),   -- "Tog' safari 8.0 | Sherwood": the name, not our note after it
    'tadbir_sana', public.crm_sms_days(e.date, e.end_date),
    'tolangan_summa', CASE WHEN ep.paid > 0 THEN public.crm_sms_sum(ep.paid) END,
    'qoldiq_summa', CASE WHEN ep.price > ep.paid THEN public.crm_sms_sum(ep.price - ep.paid) END);
END $$;

-- Why the text can't be filled, for the trigger history
CREATE OR REPLACE FUNCTION public.crm_sms_lack(p_text text, p_vals jsonb)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path = public, pg_temp AS $$
  SELECT COALESCE((SELECT CASE WHEN m[1] <> 'ism' AND p_vals->>'tadbir' IS NULL THEN 'Voronka tadbirga bog''lanmagan' ELSE CASE m[1] WHEN 'ism' THEN 'Mijozning ismi yozilmagan' WHEN 'tadbir_sana' THEN 'Tadbir sanasi yo''q'
                                    WHEN 'tolangan_summa' THEN 'Mijoz hali to''lamagan' WHEN 'qoldiq_summa' THEN 'Mijozning qarzi yo''q' END END
                   FROM regexp_matches(p_text, '\{([^{}[:space:]]+)\}', 'g') WITH ORDINALITY AS x(m, i) WHERE p_vals->>m[1] IS NULL ORDER BY i LIMIT 1),
                  'Ma''lumot Eskiz shabloniga sig''madi') $$;

-- 124's, changed: the filled text (v_msg) in place of the pattern
CREATE OR REPLACE FUNCTION public.crm_trigger_execute(p_run bigint, p_dry_run boolean DEFAULT true, p_test_phones text[] DEFAULT '{}', p_now timestamptz DEFAULT now())
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  r public.crm_trigger_runs; t public.crm_triggers; l public.crm_leads;
  c jsonb; v_status text := 'done'; v_reason text; v_res jsonb; v_what text;
  v_task uuid; v_owner uuid; v_n int;
  tp public.sms_templates; cl public.clients; v_imp boolean; v_key text; v_campaign uuid; v_dry boolean;
  v_today date := (p_now AT TIME ZONE 'Asia/Tashkent')::date; v_max int; v_at timestamptz; v_day date;
  ep public.event_participants; v_ids uuid[]; v_chats text[]; v_names text; v_msg text;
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
        -- what goes out is Eskiz's approved pattern (a moderator may have changed our text), its blanks filled (125)
        v_msg := public.crm_sms_fill(tp.text, tp.pattern, public.crm_sms_vals(t.pipeline_id, cl, ep));
        IF tp.id IS NULL OR tp.status <> 'approved' OR tp.hidden OR tp.kind IS NULL OR NOT public.crm_sms_usable(tp.text, tp.pattern) THEN
          v_status := 'skipped'; v_reason := 'Shablon yaroqsiz';
        ELSIF cl.id IS NULL AND l.id IS NOT NULL THEN
          v_status := 'skipped'; v_reason := 'Mijoz yo''q';
        ELSIF cl.phone IS NULL OR cl.phone !~ '^\+998\d{9}$' THEN
          v_status := 'skipped'; v_reason := 'Raqam noto''g''ri';
        ELSIF cl.sms_opt_out THEN
          v_status := 'skipped'; v_reason := 'Mijoz SMS''dan voz kechgan';
        ELSIF public.crm_trigger_event_over(t, l, tp, v_today) THEN
          v_status := 'skipped'; v_reason := 'Tadbir o''tgan';
        ELSIF v_msg IS NULL THEN
          v_status := 'skipped'; v_reason := public.crm_sms_lack(tp.text, public.crm_sms_vals(t.pipeline_id, cl, ep));
        ELSE
          v_key := public.sms_text_key(v_msg);   -- the filled text: a second payment's sum is another SMS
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
              VALUES (tp.kind, v_msg, NULL, p_now, v_at, tp.id, true, r.id) RETURNING id INTO v_campaign;
              INSERT INTO public.sms_messages (campaign_id, client_id, phone, text) VALUES (v_campaign, cl.id, cl.phone, v_msg);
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

-- 124's, changed: an SMS that waited is filled again
CREATE OR REPLACE FUNCTION public.crm_sms_recheck(p_message bigint, p_now timestamptz)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  m public.sms_messages; c public.sms_campaigns; r public.crm_trigger_runs; t public.crm_triggers;
  l public.crm_leads; ep public.event_participants; tp public.sms_templates; cl public.clients; v_why text; v_msg text;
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
  -- 125: the sums may have changed while it waited
  IF v_why IS NULL AND tp.text ~ '\{[^{}[:space:]]+\}' THEN
    SELECT * INTO cl FROM public.clients WHERE id = m.client_id;
    v_msg := public.crm_sms_fill(tp.text, tp.pattern, public.crm_sms_vals(t.pipeline_id, cl, ep));
    IF v_msg IS NULL THEN v_why := public.crm_sms_lack(tp.text, public.crm_sms_vals(t.pipeline_id, cl, ep));
    ELSIF v_msg <> m.text THEN
      UPDATE public.sms_messages SET text = v_msg, updated_at = now() WHERE id = m.id;
      UPDATE public.sms_campaigns SET text = v_msg WHERE id = c.id;
      UPDATE public.crm_trigger_runs SET result = result || jsonb_build_object('text_key', public.sms_text_key(v_msg)) WHERE id = r.id;
    END IF;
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
REVOKE ALL ON FUNCTION public.crm_sms_recheck(bigint, timestamptz), public.crm_sms_vals(uuid, public.clients, public.event_participants) FROM PUBLIC, anon, authenticated;

-- The trigger form's "Namuna": the text filled with a real bitim of this voronka (one with a payment and a debt first).
-- What that bitim lacks is filled with an example and named in "examples".
CREATE OR REPLACE FUNCTION public.trigger_sms_preview(p_pipeline uuid, p_template uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE t public.sms_templates; l record; cl public.clients; ep public.event_participants; v jsonb; v_text text;
  v_example jsonb := '{"ism": "Ali", "tadbir": "Tadbir nomi", "tadbir_sana": "24-dekabr", "tolangan_summa": "5 000 000", "qoldiq_summa": "2 000 000"}';
BEGIN
  IF NOT public.has_permission(auth.uid(), 'sotuv-crmn') THEN RAISE EXCEPTION 'Ruxsat yo''q' USING ERRCODE = 'insufficient_privilege'; END IF;
  SELECT * INTO t FROM public.sms_templates WHERE id = p_template AND status = 'approved' AND NOT hidden;
  SELECT x.id, x.name, x.client_id INTO l
  FROM public.crm_leads x JOIN public.crm_pipelines p ON p.id = x.pipeline_id JOIN public.clients c ON c.id = x.client_id
  LEFT JOIN public.event_participants q ON q.event_id = p.event_id AND q.contact_id = x.client_id AND q.no_show_at IS NULL
  WHERE x.pipeline_id = p_pipeline
  ORDER BY (COALESCE(q.paid, 0) > 0 AND q.price > q.paid) DESC, (COALESCE(q.paid, 0) > 0) DESC, (c.full_name !~ '^[+(]?\d') DESC, x.created_at DESC LIMIT 1;
  SELECT * INTO cl FROM public.clients WHERE id = l.client_id;
  v := public.crm_sms_vals(p_pipeline, cl, ep);
  v_text := public.crm_sms_fill(t.text, t.pattern, v_example || jsonb_strip_nulls(v));
  IF v_text IS NULL THEN RAISE EXCEPTION 'Shablon yaroqsiz' USING ERRCODE = 'check_violation'; END IF;
  RETURN jsonb_build_object('text', v_text, 'lead', cl.full_name,
    'examples', ARRAY(SELECT DISTINCT m[1] FROM regexp_matches(t.text, '\{([^{}[:space:]]+)\}', 'g') AS m WHERE v->>m[1] IS NULL ORDER BY 1));
END $$;
REVOKE ALL ON FUNCTION public.trigger_sms_preview(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.trigger_sms_preview(uuid, uuid) TO authenticated;

-- 121's list, changed: texts with our blanks too, shown with the blanks' names (two texts that differ only in a name
-- share Eskiz's pattern, so the names decide what is one text)
CREATE OR REPLACE FUNCTION public.trigger_sms_templates(p_pipeline uuid)
RETURNS TABLE (id uuid, text text, eskiz_id int, kind text, event_id uuid, is_general boolean, scope text, ids uuid[])
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = public, pg_temp AS $$
  WITH ev AS (SELECT event_id FROM public.crm_pipelines WHERE id = p_pipeline),
  ok AS (
    SELECT t.*, n.named, public.sms_text_key(n.named) AS key
    FROM public.sms_templates t,
    LATERAL (SELECT public.crm_sms_fill(t.text, t.pattern, '{"ism": "{ism}", "tadbir": "{tadbir}", "tadbir_sana": "{tadbir_sana}", "tolangan_summa": "{tolangan_summa}", "qoldiq_summa": "{qoldiq_summa}"}') AS named) n
    WHERE t.status = 'approved' AND NOT t.hidden AND t.kind IS NOT NULL AND n.named IS NOT NULL
  ),
  one AS (
    SELECT DISTINCT ON (o.key) o.id, o.named AS text, o.eskiz_id, o.kind, o.event_id, o.is_general,
           (SELECT array_agg(x.id) FROM ok x WHERE x.key = o.key) AS ids
    FROM ok o ORDER BY o.key, (o.kind = 'reminder') DESC, o.eskiz_id NULLS LAST, o.created_at
  )
  SELECT o.id, o.text, o.eskiz_id, o.kind, o.event_id, o.is_general,
         CASE WHEN o.is_general THEN 'general' WHEN o.event_id IS NULL THEN 'untagged'
              WHEN o.event_id = (SELECT event_id FROM ev) THEN 'this' ELSE 'other' END,
         o.ids
  FROM one o
  ORDER BY CASE WHEN o.is_general THEN 2 WHEN o.event_id IS NULL THEN 4
                WHEN o.event_id = (SELECT event_id FROM ev) THEN 1 ELSE 3 END, o.text
$$;

COMMIT;
