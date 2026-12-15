-- 121: CRM triggers, part 4 — the "Qayta aloqa" dialog (docs/superpowers/plans/2026-12-15-crm-triggers-part4-dialog.md).
-- A stage may ask what the call gave: "Telefonni ko'tarmadi" starts the stage's triggers, "Keyinroq dedi" opens a call
-- task at the chosen time and starts nothing. The move, the answer and the task are one transaction (the RPCs below).

ALTER TABLE public.crm_stages ADD COLUMN IF NOT EXISTS ask_call_result boolean NOT NULL DEFAULT false;

-- New voronkalar only: a stage made as "Qayta aloqa" asks from the start (legacy ones stay as they are)
CREATE OR REPLACE FUNCTION public.crm_stage_ask_default()
RETURNS trigger LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF TG_OP = 'UPDATE' THEN   -- renamed to it just now (a switch turned off by hand stays off)
    IF lower(btrim(OLD.name)) = 'qayta aloqa' THEN RETURN NEW; END IF;
  END IF;
  IF lower(btrim(NEW.name)) = 'qayta aloqa' AND EXISTS (SELECT 1 FROM public.crm_pipelines WHERE id = NEW.pipeline_id AND NOT triggers_legacy) THEN
    NEW.ask_call_result := true;
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS trigger_crm_stage_ask_default ON public.crm_stages;
CREATE TRIGGER trigger_crm_stage_ask_default BEFORE INSERT OR UPDATE OF name ON public.crm_stages
  FOR EACH ROW EXECUTE FUNCTION public.crm_stage_ask_default();
-- new voronkalar opened between 118 and this migration
UPDATE public.crm_stages s SET ask_call_result = true
FROM public.crm_pipelines p WHERE p.id = s.pipeline_id AND NOT p.triggers_legacy AND lower(btrim(s.name)) = 'qayta aloqa';

CREATE TABLE IF NOT EXISTS public.crm_call_results (
  id           bigserial PRIMARY KEY,
  lead_id      uuid NOT NULL REFERENCES public.crm_leads(id) ON DELETE CASCADE,
  entry_id     bigint NOT NULL REFERENCES public.crm_lead_stage_entries(id) ON DELETE CASCADE,
  answer       text NOT NULL CHECK (answer IN ('no_answer', 'later')),
  next_call_at timestamptz,
  note         text,
  task_id      uuid REFERENCES public.crm_tasks(id) ON DELETE SET NULL,
  created_by   uuid DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_crm_call_results_entry ON public.crm_call_results (entry_id, id DESC);
CREATE INDEX IF NOT EXISTS idx_crm_call_results_lead ON public.crm_call_results (lead_id);
ALTER TABLE public.crm_call_results ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "crm_call_results read" ON public.crm_call_results;
CREATE POLICY "crm_call_results read" ON public.crm_call_results FOR SELECT USING (public.has_permission(auth.uid(), 'sotuv-crmn'));

ALTER TABLE public.crm_lead_stage_entries DROP CONSTRAINT IF EXISTS crm_lead_stage_entries_via_check;
ALTER TABLE public.crm_lead_stage_entries ADD CONSTRAINT crm_lead_stage_entries_via_check CHECK (via IN ('create', 'user', 'trigger', 'bulk', 'dialog'));
ALTER TABLE public.crm_notes DROP CONSTRAINT IF EXISTS crm_notes_kind_check;
ALTER TABLE public.crm_notes ADD CONSTRAINT crm_notes_kind_check
  CHECK (kind IN ('note', 'created', 'stage', 'lead', 'merged', 'trigger', 'call_result'));

-- ── Queue an entry's triggers (118's INSERT, shared by the stage move and the call answer)
-- p_skip_had: leave out the triggers this entry already had (a bitim created in the stage, then its first answer)
CREATE OR REPLACE FUNCTION public.crm_queue_entry(p_entry bigint, p_key text, p_from timestamptz, p_created boolean, p_by_trigger boolean, p_skip_had boolean DEFAULT false)
RETURNS int LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE n int;
BEGIN
  INSERT INTO public.crm_trigger_runs (trigger_id, lead_id, entry_id, event_key, due_at)
  SELECT t.id, e.lead_id, e.id, p_key, p_from + public.crm_trigger_delay(t.delay_amount, t.delay_unit)
  FROM public.crm_lead_stage_entries e
  JOIN public.crm_triggers t ON t.stage_id = e.stage_id AND t.enabled AND t.archived_at IS NULL
  JOIN public.crm_leads l ON l.id = e.lead_id
  JOIN public.crm_pipelines p ON p.id = l.pipeline_id AND p.triggers_enabled
  WHERE e.id = p_entry
    AND (t.event = 'stage_enter_or_create' OR t.event = CASE WHEN p_created THEN 'stage_create' ELSE 'stage_enter' END)
    AND NOT (p_by_trigger AND t.action = 'stage_set')
    AND NOT (p_skip_had AND EXISTS (SELECT 1 FROM public.crm_trigger_runs r WHERE r.trigger_id = t.id AND r.entry_id = e.id AND r.status NOT IN ('cancelled', 'skipped')))
  ON CONFLICT (trigger_id, event_key) DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;
REVOKE ALL ON FUNCTION public.crm_queue_entry(bigint, text, timestamptz, boolean, boolean, boolean) FROM PUBLIC, anon, authenticated;

-- ── The move (118's function; changed: the 'dialog' via, and asking stages wait for the answer)
CREATE OR REPLACE FUNCTION public.crm_lead_entry()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_via text; v_entry public.crm_lead_stage_entries;
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.stage_id IS NOT DISTINCT FROM OLD.stage_id THEN RETURN NULL; END IF;
  v_via := CASE WHEN current_setting('fy.bulk', true) = 'on' THEN 'bulk'
                WHEN current_setting('fy.by_trigger', true) = 'on' THEN 'trigger'
                WHEN current_setting('fy.dialog', true) = 'on' THEN 'dialog'
                WHEN TG_OP = 'INSERT' THEN 'create' ELSE 'user' END;

  IF TG_OP = 'UPDATE' THEN
    UPDATE public.crm_trigger_runs SET status = 'cancelled', reason = 'Bosqichdan chiqdi', finished_at = now()
    WHERE lead_id = NEW.id AND status = 'pending';
    UPDATE public.crm_tasks SET is_done = true, result = 'Bosqich o''zgardi'
    WHERE lead_id = NEW.id AND NOT is_done AND trigger_run_id IS NOT NULL;
  END IF;

  INSERT INTO public.crm_lead_stage_entries (lead_id, stage_id, via) VALUES (NEW.id, NEW.stage_id, v_via)
  RETURNING * INTO v_entry;

  -- 121: in a stage that asks for the call result, moving in queues nothing — the answer does (crm_save_call_result)
  IF v_via <> 'bulk' AND (TG_OP = 'INSERT' OR NOT EXISTS (SELECT 1 FROM public.crm_stages WHERE id = NEW.stage_id AND ask_call_result)) THEN
    PERFORM public.crm_queue_entry(v_entry.id, 'entry:' || v_entry.id, v_entry.entered_at, TG_OP = 'INSERT', v_via = 'trigger');
  END IF;
  RETURN NULL;
END $$;

-- ── The answer. One row per answer; what it does follows the spec's table (§6.3):
--   no_answer → starts the stage's triggers, unless the last answer was no_answer too (then the queue just goes on)
--   later     → cancels what the stage queued and the tasks its triggers opened; one call task at the chosen time
--               (the open one from an earlier "later" is moved, not doubled)
CREATE OR REPLACE FUNCTION public.crm_save_call_result(p_lead uuid, p_answer text, p_next_call_at timestamptz, p_note text)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  l public.crm_leads; e public.crm_lead_stage_entries; last public.crm_call_results;
  v_note text := NULLIF(btrim(COALESCE(p_note, '')), ''); v_task uuid; v_id bigint;
BEGIN
  SELECT * INTO l FROM public.crm_leads WHERE id = p_lead FOR UPDATE;
  SELECT * INTO e FROM public.crm_lead_stage_entries WHERE lead_id = p_lead ORDER BY id DESC LIMIT 1;
  IF e.id IS NULL OR e.stage_id <> l.stage_id THEN   -- a bitim from before 118: its entry row now
    INSERT INTO public.crm_lead_stage_entries (lead_id, stage_id, entered_at, via)
    VALUES (l.id, l.stage_id, COALESCE(l.stage_changed_at, l.created_at), 'user') RETURNING * INTO e;
  END IF;
  SELECT * INTO last FROM public.crm_call_results WHERE entry_id = e.id ORDER BY id DESC LIMIT 1;
  -- the open "keyinroq" call task, if any
  SELECT k.id INTO v_task FROM public.crm_call_results c JOIN public.crm_tasks k ON k.id = c.task_id AND NOT k.is_done
  WHERE c.lead_id = l.id ORDER BY c.id DESC LIMIT 1;

  IF p_answer = 'later' THEN
    IF p_next_call_at IS NULL OR p_next_call_at <= now() THEN
      RAISE EXCEPTION 'Kelajakdagi vaqtni tanlang' USING ERRCODE = 'check_violation';
    END IF;
    UPDATE public.crm_trigger_runs SET status = 'cancelled', reason = 'Mijoz keyinroq dedi', finished_at = now()
    WHERE lead_id = l.id AND status = 'pending';
    UPDATE public.crm_tasks SET is_done = true, result = 'Mijoz keyinroq dedi'
    WHERE lead_id = l.id AND NOT is_done AND trigger_run_id IS NOT NULL;
    IF v_task IS NOT NULL THEN
      UPDATE public.crm_tasks SET due_date = p_next_call_at WHERE id = v_task;
    ELSE
      INSERT INTO public.crm_tasks (lead_id, kind, text, due_date, assignee_id)
      VALUES (l.id, 'call', 'Mijoz keyinroq dedi — qo''ng''iroq qiling', p_next_call_at, COALESCE(l.responsible_user_id, auth.uid()))
      RETURNING id INTO v_task;
    END IF;
  ELSIF p_answer = 'no_answer' THEN
    -- the "keyinroq" call was just made: its task is done, or the trigger's own call task would be a duplicate
    IF v_task IS NOT NULL THEN UPDATE public.crm_tasks SET is_done = true, result = 'Telefonni ko''tarmadi' WHERE id = v_task; END IF;
    v_task := NULL;
  ELSE
    RAISE EXCEPTION 'Javobni tanlang' USING ERRCODE = 'check_violation';
  END IF;

  INSERT INTO public.crm_call_results (lead_id, entry_id, answer, next_call_at, note, task_id, created_by)
  VALUES (l.id, e.id, p_answer, CASE WHEN p_answer = 'later' THEN p_next_call_at END, v_note, v_task, auth.uid()) RETURNING id INTO v_id;
  INSERT INTO public.crm_notes (lead_id, kind, text, meta, created_by)
  VALUES (l.id, 'call_result',
          CASE p_answer WHEN 'later' THEN 'Keyinroq dedi — qo''ng''iroq: ' || to_char(p_next_call_at AT TIME ZONE 'Asia/Tashkent', 'DD.MM HH24:MI') ELSE 'Telefonni ko''tarmadi' END
          || COALESCE(E'\n' || v_note, ''),
          jsonb_build_object('answer', p_answer, 'next_call_at', p_next_call_at), auth.uid());
  IF p_answer = 'no_answer' AND last.answer IS DISTINCT FROM 'no_answer' THEN
    PERFORM public.crm_queue_entry(e.id, 'entry:' || e.id || ':' || v_id, now(), false, false, last.id IS NULL);
  END IF;
  RETURN v_id;
END $$;
REVOKE ALL ON FUNCTION public.crm_save_call_result(uuid, text, timestamptz, text) FROM PUBLIC, anon, authenticated;

-- The dialog on a move: nothing is saved until the answer; then the move, the answer and the task together
CREATE OR REPLACE FUNCTION public.move_lead_with_call_result(p_lead uuid, p_stage uuid, p_answer text, p_next_call_at timestamptz DEFAULT NULL, p_note text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE s public.crm_stages;
BEGIN
  IF NOT public.has_permission(auth.uid(), 'sotuv-crmn') THEN RAISE EXCEPTION 'Ruxsat yo''q' USING ERRCODE = 'insufficient_privilege'; END IF;
  SELECT * INTO s FROM public.crm_stages WHERE id = p_stage;
  IF NOT COALESCE(s.ask_call_result, false) THEN RAISE EXCEPTION 'Bu bosqich qo''ng''iroq natijasini so''ramaydi' USING ERRCODE = 'check_violation'; END IF;
  PERFORM set_config('fy.dialog', 'on', true);
  UPDATE public.crm_leads SET pipeline_id = s.pipeline_id, stage_id = s.id WHERE id = p_lead;
  IF NOT FOUND THEN RAISE EXCEPTION 'Bitim topilmadi' USING ERRCODE = 'no_data_found'; END IF;
  PERFORM set_config('fy.dialog', 'off', true);
  PERFORM public.crm_save_call_result(p_lead, p_answer, p_next_call_at, p_note);
END $$;

-- "Qo'ng'iroq natijasi" on a bitim already in such a stage
CREATE OR REPLACE FUNCTION public.record_call_result(p_lead uuid, p_answer text, p_next_call_at timestamptz DEFAULT NULL, p_note text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NOT public.has_permission(auth.uid(), 'sotuv-crmn') THEN RAISE EXCEPTION 'Ruxsat yo''q' USING ERRCODE = 'insufficient_privilege'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.crm_leads l JOIN public.crm_stages s ON s.id = l.stage_id AND s.ask_call_result WHERE l.id = p_lead) THEN
    RAISE EXCEPTION 'Bu bosqich qo''ng''iroq natijasini so''ramaydi' USING ERRCODE = 'check_violation';
  END IF;
  PERFORM public.crm_save_call_result(p_lead, p_answer, p_next_call_at, p_note);
END $$;
REVOKE ALL ON FUNCTION public.move_lead_with_call_result(uuid, uuid, text, timestamptz, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.record_call_result(uuid, text, timestamptz, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.move_lead_with_call_result(uuid, uuid, text, timestamptz, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.record_call_result(uuid, text, timestamptz, text) TO authenticated;

-- ── The worker's function (119's; added: the two call-answer checks)
CREATE OR REPLACE FUNCTION public.crm_trigger_execute(p_run bigint, p_dry_run boolean DEFAULT true, p_test_phones text[] DEFAULT '{}')
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  r public.crm_trigger_runs; t public.crm_triggers; l public.crm_leads;
  c jsonb; v_status text := 'done'; v_reason text; v_res jsonb; v_what text;
  v_task uuid; v_owner uuid; v_n int;
  tp public.sms_templates; cl public.clients; v_imp boolean; v_key text; v_campaign uuid; v_dry boolean;
  v_today date := (now() AT TIME ZONE 'Asia/Tashkent')::date; v_max int;
BEGIN
  SELECT * INTO r FROM public.crm_trigger_runs WHERE id = p_run FOR UPDATE;
  IF NOT FOUND OR r.status <> 'running' THEN RETURN jsonb_build_object('status', 'noop'); END IF;
  SELECT * INTO t FROM public.crm_triggers WHERE id = r.trigger_id;
  -- the lock first: a seller's move in flight commits before we look (its entry is then the latest), and no move
  -- starts while we act — otherwise a stale run could override the seller's choice
  SELECT * INTO l FROM public.crm_leads WHERE id = r.lead_id FOR UPDATE;
  c := t.action_cfg;

  IF NOT EXISTS (SELECT 1 FROM public.crm_pipelines WHERE id = t.pipeline_id AND triggers_enabled) THEN
    v_status := 'skipped'; v_reason := 'Voronka triggerlari o''chiq';
  ELSIF NOT t.enabled OR t.archived_at IS NOT NULL THEN
    v_status := 'skipped'; v_reason := 'Trigger o''chiq';
  ELSIF t.stage_id IS DISTINCT FROM (SELECT stage_id FROM public.crm_lead_stage_entries WHERE id = r.entry_id) THEN
    v_status := 'skipped'; v_reason := 'Trigger o''zgartirildi';
  ELSIF l.id IS NULL OR r.entry_id IS DISTINCT FROM (SELECT max(id) FROM public.crm_lead_stage_entries WHERE lead_id = l.id) THEN
    v_status := 'skipped'; v_reason := 'Bitim bosqichdan chiqqan';
  ELSIF (SELECT answer FROM public.crm_call_results WHERE entry_id = r.entry_id ORDER BY id DESC LIMIT 1) = 'later' THEN
    v_status := 'skipped'; v_reason := 'Mijoz keyinroq dedi';
  ELSIF EXISTS (SELECT 1 FROM public.crm_stages s JOIN public.crm_lead_stage_entries e ON e.stage_id = s.id WHERE e.id = r.entry_id AND s.ask_call_result AND e.via <> 'create')
        AND NOT EXISTS (SELECT 1 FROM public.crm_call_results WHERE entry_id = r.entry_id) THEN
    v_status := 'skipped'; v_reason := 'Qo''ng''iroq natijasi yo''q';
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
          UPDATE public.crm_leads SET responsible_user_id = v_owner WHERE id = l.id;
          v_res := jsonb_build_object('owner', v_owner);
          v_what := 'mas''ul: ' || COALESCE((SELECT full_name FROM public.profiles WHERE id = v_owner), '—');
        END IF;
      WHEN 'sms' THEN
        SELECT * INTO tp FROM public.sms_templates WHERE id = (c->>'template_id')::uuid;
        SELECT * INTO cl FROM public.clients WHERE id = l.client_id;
        v_imp := COALESCE((c->>'important')::boolean, false);
        -- what goes out is Eskiz's approved pattern (a moderator may have changed our text), and only a fixed one
        IF tp.id IS NULL OR tp.status <> 'approved' OR tp.hidden OR tp.kind IS NULL OR tp.pattern IS NULL OR tp.pattern ~ '%w|%d' THEN
          v_status := 'skipped'; v_reason := 'Shablon yaroqsiz';
        ELSIF cl.id IS NULL THEN
          v_status := 'skipped'; v_reason := 'Mijoz yo''q';
        ELSIF cl.phone IS NULL OR cl.phone !~ '^\+998\d{9}$' THEN
          v_status := 'skipped'; v_reason := 'Raqam noto''g''ri';
        ELSIF cl.sms_opt_out THEN
          v_status := 'skipped'; v_reason := 'Mijoz SMS''dan voz kechgan';
        ELSIF EXISTS (SELECT 1 FROM public.crm_pipelines p JOIN public.events e ON e.id = p.event_id
                      WHERE p.id = l.pipeline_id AND (COALESCE(e.end_date, e.date) AT TIME ZONE 'Asia/Tashkent')::date < v_today)
              AND NOT (l.is_lost AND (tp.is_general OR EXISTS (SELECT 1 FROM public.events e2 WHERE e2.id = tp.event_id
                                       AND (COALESCE(e2.end_date, e2.date) AT TIME ZONE 'Asia/Tashkent')::date >= v_today))) THEN
          v_status := 'skipped'; v_reason := 'Tadbir o''tgan';
        ELSE
          v_key := public.sms_text_key(tp.pattern);
          v_dry := p_dry_run AND NOT (cl.phone = ANY (COALESCE(p_test_phones, '{}')));
          -- one number at a time: two runs for the same phone can't both pass the limits
          PERFORM pg_advisory_xact_lock(hashtext('sms:' || cl.phone));
          -- the limits count only sends of the same kind: dry runs don't use up the real ones
          -- ponytail: limits count done sms runs by result jsonb (no index on phone); a column + index if runs grow large
          SELECT sms_per_lead_max INTO v_max FROM public.crm_pipelines WHERE id = l.pipeline_id;
          IF EXISTS (SELECT 1 FROM public.crm_trigger_runs x WHERE x.lead_id = l.id AND x.status = 'done' AND x.result->>'text_key' = v_key
                AND COALESCE((x.result->>'dry_run')::boolean, false) = v_dry) THEN
            v_status := 'skipped'; v_reason := 'Bu matn bitimga yuborilgan';
          ELSIF EXISTS (SELECT 1 FROM public.crm_trigger_runs x WHERE x.status = 'done' AND x.result->>'phone' = cl.phone
                        AND x.result->>'text_key' = v_key AND (x.finished_at AT TIME ZONE 'Asia/Tashkent')::date = v_today
                AND COALESCE((x.result->>'dry_run')::boolean, false) = v_dry) THEN
            v_status := 'skipped'; v_reason := 'Bugun shu raqamga yuborilgan';
          ELSIF NOT v_imp AND (SELECT count(*) FROM public.crm_trigger_runs x WHERE x.lead_id = l.id AND x.status = 'done'
                               AND x.result ? 'text_key' AND NOT COALESCE((x.result->>'important')::boolean, false)
                AND COALESCE((x.result->>'dry_run')::boolean, false) = v_dry) >= v_max THEN
            v_status := 'skipped'; v_reason := 'Bitim bo''yicha chegara (' || v_max || ')';
          ELSIF NOT v_imp AND EXISTS (SELECT 1 FROM public.crm_trigger_runs x WHERE x.status = 'done' AND x.result->>'phone' = cl.phone
                                      AND NOT COALESCE((x.result->>'important')::boolean, false)
                                      AND (x.finished_at AT TIME ZONE 'Asia/Tashkent')::date = v_today
                AND COALESCE((x.result->>'dry_run')::boolean, false) = v_dry) THEN
            v_status := 'pending'; v_reason := 'Kunlik chegara — ertaga 09:00';
          ELSE
            v_res := jsonb_build_object('template_id', tp.id, 'text_key', v_key, 'phone', cl.phone, 'important', v_imp, 'dry_run', v_dry);
            IF v_dry THEN
              v_what := 'SMS — sinov rejimi, yuborilmadi';
            ELSE
              INSERT INTO public.sms_campaigns (kind, text, created_by, send_at, template_id, any_hour, trigger_run_id)
              VALUES (tp.kind, tp.pattern, NULL, now(), tp.id, true, r.id) RETURNING id INTO v_campaign;
              INSERT INTO public.sms_messages (campaign_id, client_id, phone, text) VALUES (v_campaign, cl.id, cl.phone, tp.pattern);
              PERFORM pg_notify('sms_outbox', v_campaign::text);
              v_res := v_res || jsonb_build_object('campaign_id', v_campaign);
              v_what := 'SMS yuborildi';
            END IF;
          END IF;
        END IF;
      END CASE;
    EXCEPTION WHEN OTHERS THEN
      v_status := 'failed'; v_reason := SQLERRM; v_res := NULL;
    END;
  END IF;

  IF v_status = 'pending' THEN   -- the daily SMS limit: back in the queue for tomorrow 09:00, re-checked then
    UPDATE public.crm_trigger_runs
    SET status = 'pending', reason = v_reason, attempts = 0, started_at = NULL,
        due_at = ((v_today + 1) + time '09:00') AT TIME ZONE 'Asia/Tashkent'
    WHERE id = p_run;
    RETURN jsonb_build_object('status', v_status, 'reason', v_reason);
  END IF;
  UPDATE public.crm_trigger_runs SET status = v_status, reason = v_reason, result = v_res, finished_at = now() WHERE id = p_run;
  IF v_status = 'done' THEN
    INSERT INTO public.crm_notes (lead_id, kind, text, meta, created_by)
    VALUES (l.id, 'trigger', 'Trigger «' || t.name || '»: ' || v_what,
            jsonb_build_object('trigger_id', t.id, 'run_id', r.id, 'action', t.action), NULL);
  END IF;
  RETURN jsonb_build_object('status', v_status, 'reason', v_reason, 'result', v_res);
END $$;

-- ── "Hozirgi bitimlarga ham qo'llash" (120's, reworked after its review):
--   a cancelled run (the trigger was edited or switched off) doesn't count as "had it" — applying again revives it;
--   in an asking stage only the unanswered; the bitimlar are locked, so one moving away meanwhile is left out;
--   the voronka switch off has its own message.
CREATE OR REPLACE FUNCTION public.crm_trigger_apply_existing(p_trigger uuid, p_commit boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE t public.crm_triggers; n int := 0; v_ask boolean; b record; v_entry bigint;
BEGIN
  IF NOT public.has_permission(auth.uid(), 'sotuv-crmn') THEN
    RAISE EXCEPTION 'Ruxsat yo''q' USING ERRCODE = 'insufficient_privilege';
  END IF;
  SELECT * INTO t FROM public.crm_triggers WHERE id = p_trigger AND archived_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Trigger topilmadi' USING ERRCODE = 'no_data_found'; END IF;
  IF p_commit THEN
    IF NOT EXISTS (SELECT 1 FROM public.crm_pipelines WHERE id = t.pipeline_id AND triggers_enabled) THEN
      RAISE EXCEPTION 'Voronkaning umumiy tugmasi o''chiq — avval uni yoqing' USING ERRCODE = 'check_violation';
    END IF;
    IF NOT t.enabled THEN RAISE EXCEPTION 'Avval triggerni yoqing' USING ERRCODE = 'check_violation'; END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('trigger_apply:' || t.id, 0));
    PERFORM 1 FROM public.crm_leads WHERE stage_id = t.stage_id ORDER BY id FOR UPDATE;
  END IF;
  IF t.event NOT IN ('stage_enter', 'stage_enter_or_create') THEN RETURN jsonb_build_object('leads', 0, 'sms', 0); END IF;
  SELECT ask_call_result INTO v_ask FROM public.crm_stages WHERE id = t.stage_id;

  FOR b IN
    -- in an asking stage the clock starts at the first unanswered call since the last "keyinroq"
    SELECT l.id AS lead_id, e.id AS entry_id,
           COALESCE((SELECT min(c.created_at) FROM public.crm_call_results c WHERE v_ask AND c.entry_id = e.id AND c.answer = 'no_answer'
                     AND c.id > COALESCE((SELECT max(x.id) FROM public.crm_call_results x WHERE x.entry_id = e.id AND x.answer = 'later'), 0)),
                    e.entered_at, l.stage_changed_at, l.created_at) AS entered_at
    FROM public.crm_leads l
    LEFT JOIN LATERAL (SELECT id, stage_id, entered_at FROM public.crm_lead_stage_entries WHERE lead_id = l.id ORDER BY id DESC LIMIT 1) e ON true
    WHERE l.stage_id = t.stage_id
      AND (e.id IS NULL OR (e.stage_id = t.stage_id
           AND NOT EXISTS (SELECT 1 FROM public.crm_trigger_runs r WHERE r.trigger_id = t.id AND r.status <> 'cancelled'
                           AND (r.event_key = 'entry:' || e.id OR r.event_key LIKE 'entry:' || e.id || ':%'))))
      AND (NOT COALESCE(v_ask, false) OR (SELECT c.answer FROM public.crm_call_results c WHERE c.entry_id = e.id ORDER BY c.id DESC LIMIT 1) = 'no_answer')
  LOOP
    n := n + 1;
    IF p_commit THEN
      v_entry := b.entry_id;
      IF v_entry IS NULL THEN   -- a bitim from before 118: its entry row, dated when it entered the stage
        INSERT INTO public.crm_lead_stage_entries (lead_id, stage_id, entered_at, via) VALUES (b.lead_id, t.stage_id, b.entered_at, 'bulk') RETURNING id INTO v_entry;
      END IF;
      INSERT INTO public.crm_trigger_runs (trigger_id, lead_id, entry_id, event_key, due_at)
      VALUES (t.id, b.lead_id, v_entry, 'entry:' || v_entry, greatest(now(), b.entered_at + public.crm_trigger_delay(t.delay_amount, t.delay_unit)))
      ON CONFLICT (trigger_id, event_key) DO UPDATE
        SET status = 'pending', due_at = EXCLUDED.due_at, reason = NULL, result = NULL, attempts = 0, started_at = NULL, finished_at = NULL
        WHERE crm_trigger_runs.status = 'cancelled';
    END IF;
  END LOOP;
  RETURN jsonb_build_object('leads', n, 'sms', CASE WHEN t.action = 'sms' THEN n ELSE 0 END);
END $$;

-- ── The trigger form's texts (119's; added: ids = every copy of the text, so a trigger holding any copy is recognised)
DROP FUNCTION IF EXISTS public.trigger_sms_templates(uuid);
CREATE FUNCTION public.trigger_sms_templates(p_pipeline uuid)
RETURNS TABLE (id uuid, text text, eskiz_id int, kind text, event_id uuid, is_general boolean, scope text, ids uuid[])
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = public, pg_temp AS $$
  WITH ev AS (SELECT event_id FROM public.crm_pipelines WHERE id = p_pipeline),
  ok AS (
    SELECT t.*, public.sms_text_key(t.pattern) AS key
    FROM public.sms_templates t
    WHERE t.status = 'approved' AND NOT t.hidden AND t.kind IS NOT NULL AND t.pattern IS NOT NULL AND t.pattern !~ '%w|%d'
  ),
  one AS (
    SELECT DISTINCT ON (o.key) o.id, o.pattern AS text, o.eskiz_id, o.kind, o.event_id, o.is_general,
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
REVOKE ALL ON FUNCTION public.trigger_sms_templates(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.trigger_sms_templates(uuid) TO authenticated;
