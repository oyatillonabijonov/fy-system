-- 122: CRM triggers, part 5 — payment, task, bitim and time events; the staff message
-- (docs/superpowers/plans/2026-12-15-crm-triggers-part5-events.md).

-- ── What a trigger may be
ALTER TABLE public.crm_triggers DROP CONSTRAINT IF EXISTS crm_triggers_event_check;
ALTER TABLE public.crm_triggers ADD CONSTRAINT crm_triggers_event_check CHECK (event IN (
  'stage_enter', 'stage_create', 'stage_enter_or_create', 'pay_partial', 'pay_full', 'task_overdue', 'no_open_tasks',
  'owner_changed', 'repeat_request', 'event_before', 'event_after', 'at_datetime'));
ALTER TABLE public.crm_triggers DROP CONSTRAINT IF EXISTS crm_triggers_action_check;
ALTER TABLE public.crm_triggers ADD CONSTRAINT crm_triggers_action_check
  CHECK (action IN ('task_open', 'tasks_close', 'stage_set', 'owner_set', 'sms', 'notify_staff'));
-- stage_id NULL = "Hamma ochiq bosqichlar": payment, task and time events only
ALTER TABLE public.crm_triggers DROP CONSTRAINT IF EXISTS crm_triggers_stage_id_check;
ALTER TABLE public.crm_triggers ADD CONSTRAINT crm_triggers_stage_id_check CHECK (
  stage_id IS NOT NULL OR event IN ('pay_partial', 'pay_full', 'task_overdue', 'no_open_tasks', 'event_before', 'event_after', 'at_datetime'));
-- a broken time would stop the worker's scan (COALESCE: a missing key is a refusal, not a NULL pass)
ALTER TABLE public.crm_triggers DROP CONSTRAINT IF EXISTS crm_triggers_event_cfg_check;
ALTER TABLE public.crm_triggers ADD CONSTRAINT crm_triggers_event_cfg_check CHECK (CASE
  WHEN event IN ('event_before', 'event_after') THEN
    COALESCE(event_cfg->>'days' ~ '^\d{1,3}$' AND event_cfg->>'at' ~ '^([01]\d|2[0-3]):[0-5]\d$', false) AND COALESCE(event_cfg->>'audience', 'leads') IN ('leads', 'participants')
  WHEN event = 'at_datetime' THEN COALESCE(event_cfg->>'at' ~ '^\d{4}-\d\d-\d\dT([01]\d|2[0-3]):[0-5]\d$', false)
  ELSE true END);

-- ── "Qayta yoqilganda faqat yangi voqealarga": the scans look only at what came after these
ALTER TABLE public.crm_triggers  ADD COLUMN IF NOT EXISTS enabled_at     timestamptz NOT NULL DEFAULT now();
ALTER TABLE public.crm_pipelines ADD COLUMN IF NOT EXISTS triggers_on_at timestamptz NOT NULL DEFAULT now();
CREATE OR REPLACE FUNCTION public.crm_triggers_touch()
RETURNS trigger LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  NEW.updated_at := now();
  IF NEW.enabled AND (NOT OLD.enabled OR (OLD.event, OLD.event_cfg, OLD.stage_id) IS DISTINCT FROM (NEW.event, NEW.event_cfg, NEW.stage_id)) THEN NEW.enabled_at := now(); END IF;
  RETURN NEW;
END $$;
CREATE OR REPLACE FUNCTION public.crm_pipeline_triggers_guard()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = public, pg_temp AS $$
BEGIN
  IF NEW.triggers_enabled AND NOT OLD.triggers_enabled THEN
    IF NEW.triggers_legacy AND NOT public.is_admin(auth.uid()) THEN
      RAISE EXCEPTION 'Faqat admin yoqa oladi' USING ERRCODE = 'insufficient_privilege';
    END IF;
    NEW.triggers_on_at := now();
  END IF;
  RETURN NEW;
END $$;
-- editing an event's settings empties the queue too (118's list + event_cfg)
DROP TRIGGER IF EXISTS trigger_crm_trigger_off ON public.crm_triggers;
CREATE TRIGGER trigger_crm_trigger_off AFTER UPDATE ON public.crm_triggers
  FOR EACH ROW WHEN ((OLD.enabled AND NOT NEW.enabled) OR (OLD.archived_at IS NULL AND NEW.archived_at IS NOT NULL)
    OR (OLD.pipeline_id, OLD.stage_id, OLD.event, OLD.event_cfg, OLD.action, OLD.action_cfg, OLD.delay_amount, OLD.delay_unit)
       IS DISTINCT FROM (NEW.pipeline_id, NEW.stage_id, NEW.event, NEW.event_cfg, NEW.action, NEW.action_cfg, NEW.delay_amount, NEW.delay_unit))
  EXECUTE FUNCTION public.crm_trigger_off();

-- ── Runs: for a bitim or for an event's participant (a paying person may have no bitim)
ALTER TABLE public.crm_trigger_runs
  ADD COLUMN IF NOT EXISTS participant_id uuid REFERENCES public.event_participants(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS phone text;
CREATE INDEX IF NOT EXISTS idx_crm_trigger_runs_participant ON public.crm_trigger_runs (participant_id) WHERE participant_id IS NOT NULL;
-- a time event fires once per (trigger, due time, event): a voronka linked to another event starts anew; worker-only
CREATE TABLE IF NOT EXISTS public.crm_trigger_fires (
  trigger_id uuid NOT NULL REFERENCES public.crm_triggers(id) ON DELETE CASCADE,
  due_at     timestamptz NOT NULL,
  event_id   uuid NOT NULL DEFAULT '00000000-0000-0000-0000-000000000000',   -- no FK: zeros = no event (an exact date)
  fired_at   timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (trigger_id, due_at, event_id)
);
ALTER TABLE public.crm_trigger_fires ENABLE ROW LEVEL SECURITY;

-- ── Queue a bitim's event. Stage triggers carry the current entry (leaving cancels them); all-stages ones don't.
CREATE OR REPLACE FUNCTION public.crm_queue_lead_event(p_lead uuid, p_event text, p_key text, p_participant uuid DEFAULT NULL, p_skip_action text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF current_setting('fy.bulk', true) = 'on' THEN RETURN; END IF;
  INSERT INTO public.crm_trigger_runs (trigger_id, lead_id, entry_id, participant_id, event_key, due_at)
  SELECT t.id, l.id, CASE WHEN t.stage_id IS NOT NULL THEN (SELECT max(id) FROM public.crm_lead_stage_entries WHERE lead_id = l.id) END,
         p_participant, p_key, now() + public.crm_trigger_delay(t.delay_amount, t.delay_unit)
  FROM public.crm_leads l
  JOIN public.crm_pipelines p ON p.id = l.pipeline_id AND p.triggers_enabled
  JOIN public.crm_triggers t ON t.pipeline_id = l.pipeline_id AND t.event = p_event AND t.enabled AND t.archived_at IS NULL
    AND (t.stage_id = l.stage_id OR (t.stage_id IS NULL AND NOT COALESCE(l.is_won, false) AND NOT COALESCE(l.is_lost, false)))
  WHERE l.id = p_lead AND t.action IS DISTINCT FROM p_skip_action
  -- the same event again after it came to nothing (paid in full, voided, paid again): it counts; one that acted doesn't repeat
  ON CONFLICT (trigger_id, event_key) DO UPDATE
    SET status = 'pending', due_at = EXCLUDED.due_at, entry_id = EXCLUDED.entry_id, reason = NULL, result = NULL, attempts = 0, started_at = NULL, finished_at = NULL
    WHERE crm_trigger_runs.status IN ('cancelled', 'skipped');
END $$;

-- Every hook below swallows its own error: a trigger must never break a payment, a task or a lead coming in.

-- Payments, at COMMIT: cash + cashback in one transaction is one event, judged by where the row ended up
CREATE OR REPLACE FUNCTION public.crm_payment_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE cur public.event_participants; v_event text; v_key text; v_lead uuid;
BEGIN
  SELECT * INTO cur FROM public.event_participants WHERE id = NEW.id;
  IF NOT FOUND OR cur.no_show_at IS NOT NULL OR cur.contact_id IS NULL THEN RETURN NULL; END IF;
  IF cur.price > 0 AND cur.paid >= cur.price THEN
    IF OLD.price > 0 AND OLD.paid >= OLD.price THEN RETURN NULL; END IF;
    v_event := 'pay_full'; v_key := 'full:' || cur.id;
  ELSIF cur.paid > 0 AND NEW.paid > COALESCE(OLD.paid, 0) THEN
    v_event := 'pay_partial'; v_key := 'part:' || cur.id || ':' || txid_current();
  ELSE RETURN NULL;
  END IF;
  FOR v_lead IN SELECT l.id FROM public.crm_leads l JOIN public.crm_pipelines p ON p.id = l.pipeline_id AND p.event_id = cur.event_id WHERE l.client_id = cur.contact_id LOOP
    -- one payment can meet several bitimlar of the client: the key says which
    PERFORM public.crm_queue_lead_event(v_lead, v_event, v_key || ':' || v_lead, cur.id);
  END LOOP;
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN RAISE WARNING 'crm_payment_event: %', SQLERRM; RETURN NULL;
END $$;
DROP TRIGGER IF EXISTS trigger_crm_payment_event ON public.event_participants;
CREATE CONSTRAINT TRIGGER trigger_crm_payment_event AFTER UPDATE ON public.event_participants
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW WHEN (OLD.paid IS DISTINCT FROM NEW.paid OR OLD.price IS DISTINCT FROM NEW.price)
  EXECUTE FUNCTION public.crm_payment_event();

-- No open task left, at COMMIT: closing one and opening the next is not "none left"
CREATE OR REPLACE FUNCTION public.crm_no_tasks_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.crm_tasks WHERE lead_id = OLD.lead_id AND NOT is_done) THEN
    PERFORM public.crm_queue_lead_event(OLD.lead_id, 'no_open_tasks', 'notasks:' || OLD.lead_id || ':' || txid_current());
  END IF;
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN RAISE WARNING 'crm_no_tasks_event: %', SQLERRM; RETURN NULL;
END $$;
DROP TRIGGER IF EXISTS trigger_crm_no_tasks_closed ON public.crm_tasks;
CREATE CONSTRAINT TRIGGER trigger_crm_no_tasks_closed AFTER UPDATE ON public.crm_tasks
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW WHEN (NEW.is_done AND NOT OLD.is_done) EXECUTE FUNCTION public.crm_no_tasks_event();
DROP TRIGGER IF EXISTS trigger_crm_no_tasks_deleted ON public.crm_tasks;
CREATE CONSTRAINT TRIGGER trigger_crm_no_tasks_deleted AFTER DELETE ON public.crm_tasks
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW WHEN (NOT OLD.is_done) EXECUTE FUNCTION public.crm_no_tasks_event();

-- The owner changed — to someone: a deleted login empties all its bitimlar at once, which is no event.
-- A trigger's own change never starts another owner change.
CREATE OR REPLACE FUNCTION public.crm_owner_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  PERFORM public.crm_queue_lead_event(NEW.id, 'owner_changed', 'owner:' || NEW.id || ':' || txid_current(), NULL,
                                      CASE WHEN current_setting('fy.by_trigger', true) = 'on' THEN 'owner_set' END);
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN RAISE WARNING 'crm_owner_event: %', SQLERRM; RETURN NULL;
END $$;
DROP TRIGGER IF EXISTS trigger_crm_owner_event ON public.crm_leads;
CREATE TRIGGER trigger_crm_owner_event AFTER UPDATE OF responsible_user_id ON public.crm_leads
  FOR EACH ROW WHEN (NEW.responsible_user_id IS NOT NULL AND OLD.responsible_user_id IS DISTINCT FROM NEW.responsible_user_id) EXECUTE FUNCTION public.crm_owner_event();

-- The client sent the form again (intake_lead's "Qayta murojaat" feed row)
CREATE OR REPLACE FUNCTION public.crm_repeat_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  PERFORM public.crm_queue_lead_event(NEW.lead_id, 'repeat_request', 'repeat:' || NEW.id);
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN RAISE WARNING 'crm_repeat_event: %', SQLERRM; RETURN NULL;
END $$;
DROP TRIGGER IF EXISTS trigger_crm_repeat_event ON public.crm_notes;
CREATE TRIGGER trigger_crm_repeat_event AFTER INSERT ON public.crm_notes
  FOR EACH ROW WHEN (NEW.kind = 'lead' AND NEW.text LIKE 'Qayta murojaat%') EXECUTE FUNCTION public.crm_repeat_event();

-- The event's paying participants (no-shows left out), one run per phone; the key holds the trigger's own due time
CREATE OR REPLACE FUNCTION public.crm_queue_participants(p_trigger uuid, p_event uuid, p_key timestamptz, p_due timestamptz)
RETURNS int LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE n int;
BEGIN
  INSERT INTO public.crm_trigger_runs (trigger_id, participant_id, phone, event_key, due_at)
  SELECT DISTINCT ON (COALESCE(x.phone, x.id::text)) p_trigger, x.id, x.phone, 'time:' || extract(epoch FROM p_key)::bigint || ':' || p_event || ':' || COALESCE(x.phone, x.id::text), p_due
  FROM (SELECT ep.id, COALESCE(c.phone, public.normalize_phone(ep.phone)) AS phone, ep.created_at
        FROM public.event_participants ep LEFT JOIN public.clients c ON c.id = ep.contact_id
        WHERE ep.event_id = p_event AND ep.paid > 0 AND ep.no_show_at IS NULL) x
  ORDER BY COALESCE(x.phone, x.id::text), x.created_at
  ON CONFLICT (trigger_id, event_key) DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;
REVOKE ALL ON FUNCTION public.crm_queue_participants(uuid, uuid, timestamptz, timestamptz) FROM PUBLIC, anon, authenticated;

-- Photo triggers (123) have their own scan and their own "is it ready"; until then nothing is a photo trigger
CREATE OR REPLACE FUNCTION public.crm_photos_ready(p_trigger uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$ SELECT true $$;
REVOKE ALL ON FUNCTION public.crm_photos_ready(uuid) FROM PUBLIC, anon, authenticated;
-- "this number already got this event's photos" (123 gives the real answer)
CREATE OR REPLACE FUNCTION public.crm_photos_had(p_trigger uuid, p_phone text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$ SELECT false $$;
REVOKE ALL ON FUNCTION public.crm_photos_had(uuid, text) FROM PUBLIC, anon, authenticated;

-- ── The worker's scan: overdue tasks and time events. Returns how many runs it queued.
CREATE OR REPLACE FUNCTION public.crm_trigger_scan()
RETURNS int LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE n int := 0; k int; t record; v_due timestamptz;
BEGIN
  INSERT INTO public.crm_trigger_runs (trigger_id, lead_id, entry_id, event_key, due_at)
  SELECT t2.id, l.id, CASE WHEN t2.stage_id IS NOT NULL THEN (SELECT max(id) FROM public.crm_lead_stage_entries WHERE lead_id = l.id) END,
         'task:' || a.id || ':' || extract(epoch FROM a.due_date)::bigint, a.due_date + public.crm_trigger_delay(t2.delay_amount, t2.delay_unit)
  FROM public.crm_triggers t2
  JOIN public.crm_pipelines p ON p.id = t2.pipeline_id AND p.triggers_enabled
  JOIN public.crm_leads l ON l.pipeline_id = t2.pipeline_id
    AND (t2.stage_id = l.stage_id OR (t2.stage_id IS NULL AND NOT COALESCE(l.is_won, false) AND NOT COALESCE(l.is_lost, false)))
  JOIN public.crm_tasks a ON a.lead_id = l.id AND NOT a.is_done AND a.due_date < now() AND a.due_date >= greatest(t2.enabled_at, p.triggers_on_at)
  LEFT JOIN public.crm_trigger_runs own ON own.id = a.trigger_run_id
  WHERE t2.event = 'task_overdue' AND t2.enabled AND t2.archived_at IS NULL AND own.trigger_id IS DISTINCT FROM t2.id   -- not its own task: no endless chain
  ON CONFLICT (trigger_id, event_key) DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;

  FOR t IN
    SELECT t2.*, e.id AS ev, (e.date AT TIME ZONE 'Asia/Tashkent')::date AS first_day, (COALESCE(e.end_date, e.date) AT TIME ZONE 'Asia/Tashkent')::date AS last_day,
           greatest(t2.enabled_at, p.triggers_on_at) AS since
    FROM public.crm_triggers t2
    JOIN public.crm_pipelines p ON p.id = t2.pipeline_id AND p.triggers_enabled
    LEFT JOIN public.events e ON e.id = p.event_id
    WHERE t2.event IN ('event_before', 'event_after', 'at_datetime') AND t2.enabled AND t2.archived_at IS NULL
      AND COALESCE(t2.event_cfg->>'photos', '') <> 'true'
  LOOP
    BEGIN   -- one trigger's bad date must not stop the others
      v_due := CASE t.event
        WHEN 'event_before' THEN (t.first_day - (t.event_cfg->>'days')::int + (t.event_cfg->>'at')::time) AT TIME ZONE 'Asia/Tashkent'
        WHEN 'event_after'  THEN (t.last_day + (t.event_cfg->>'days')::int + (t.event_cfg->>'at')::time) AT TIME ZONE 'Asia/Tashkent'
        ELSE (t.event_cfg->>'at')::timestamp AT TIME ZONE 'Asia/Tashkent' END;
      CONTINUE WHEN v_due IS NULL OR v_due > now() OR v_due <= now() - interval '12 hours' OR v_due < t.since;
      INSERT INTO public.crm_trigger_fires (trigger_id, due_at, event_id) VALUES (t.id, v_due, CASE WHEN t.event = 'at_datetime' THEN '00000000-0000-0000-0000-000000000000' ELSE t.ev END) ON CONFLICT DO NOTHING;
      CONTINUE WHEN NOT FOUND;
      IF t.event_cfg->>'audience' = 'participants' THEN
        PERFORM public.crm_queue_participants(t.id, t.ev, v_due, v_due);
      ELSE
        INSERT INTO public.crm_trigger_runs (trigger_id, lead_id, entry_id, event_key, due_at)
        SELECT t.id, l.id, CASE WHEN t.stage_id IS NOT NULL THEN (SELECT max(id) FROM public.crm_lead_stage_entries WHERE lead_id = l.id) END,
               'time:' || extract(epoch FROM v_due)::bigint || ':' || CASE WHEN t.event = 'at_datetime' THEN '' ELSE t.ev::text END || ':' || l.id, v_due
        FROM public.crm_leads l
        WHERE l.pipeline_id = t.pipeline_id
          AND (l.stage_id = t.stage_id OR (t.stage_id IS NULL AND NOT COALESCE(l.is_won, false) AND NOT COALESCE(l.is_lost, false)))
        ON CONFLICT (trigger_id, event_key) DO NOTHING;
      END IF;
      GET DIAGNOSTICS k = ROW_COUNT;
      n := n + k;
    EXCEPTION WHEN OTHERS THEN RAISE WARNING 'crm_trigger_scan %: %', t.id, SQLERRM;
    END;
  END LOOP;
  RETURN n;
END $$;

-- ── 118's claim, in order: UPDATE … RETURNING gives rows in any order, and "no open task" must not overtake the new
-- stage's own "open a task"
CREATE OR REPLACE FUNCTION public.crm_trigger_claim(p_limit int DEFAULT 20)
RETURNS SETOF bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  UPDATE public.crm_trigger_runs SET status = 'failed', reason = '3 urinishdan keyin', finished_at = now()
  WHERE status = 'running' AND started_at < now() - interval '10 min' AND attempts >= 3;
  RETURN QUERY
  WITH got AS (
    UPDATE public.crm_trigger_runs SET status = 'running', attempts = attempts + 1, started_at = now()
    WHERE id IN (SELECT id FROM public.crm_trigger_runs
                 WHERE (status = 'pending' AND due_at <= now()) OR (status = 'running' AND started_at < now() - interval '10 min')
                 ORDER BY due_at, id LIMIT p_limit FOR UPDATE SKIP LOCKED)
    RETURNING id, due_at)
  SELECT got.id FROM got ORDER BY got.due_at, got.id;
END $$;

-- ── The stage move and the call answer (121's): they cancel only what the stage itself queued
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
    WHERE lead_id = NEW.id AND status = 'pending' AND entry_id IS NOT NULL;
    UPDATE public.crm_tasks SET is_done = true, result = 'Bosqich o''zgardi'
    WHERE lead_id = NEW.id AND NOT is_done AND trigger_run_id IN (SELECT id FROM public.crm_trigger_runs WHERE lead_id = NEW.id AND entry_id IS NOT NULL);
  END IF;

  INSERT INTO public.crm_lead_stage_entries (lead_id, stage_id, via) VALUES (NEW.id, NEW.stage_id, v_via)
  RETURNING * INTO v_entry;

  -- 121: in a stage that asks for the call result, moving in queues nothing — the answer does (crm_save_call_result)
  IF v_via <> 'bulk' AND (TG_OP = 'INSERT' OR NOT EXISTS (SELECT 1 FROM public.crm_stages WHERE id = NEW.stage_id AND ask_call_result)) THEN
    PERFORM public.crm_queue_entry(v_entry.id, 'entry:' || v_entry.id, v_entry.entered_at, TG_OP = 'INSERT', v_via = 'trigger');
  END IF;
  RETURN NULL;
END $$;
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
    WHERE lead_id = l.id AND status = 'pending' AND entry_id IS NOT NULL;
    UPDATE public.crm_tasks SET is_done = true, result = 'Mijoz keyinroq dedi'
    WHERE lead_id = l.id AND NOT is_done AND trigger_run_id IN (SELECT id FROM public.crm_trigger_runs WHERE lead_id = l.id AND entry_id IS NOT NULL);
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

-- ── The worker's function (121's; added: where / whether it still holds for the new events, participants, notify_staff)
CREATE OR REPLACE FUNCTION public.crm_trigger_execute(p_run bigint, p_dry_run boolean DEFAULT true, p_test_phones text[] DEFAULT '{}')
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  r public.crm_trigger_runs; t public.crm_triggers; l public.crm_leads;
  c jsonb; v_status text := 'done'; v_reason text; v_res jsonb; v_what text;
  v_task uuid; v_owner uuid; v_n int;
  tp public.sms_templates; cl public.clients; v_imp boolean; v_key text; v_campaign uuid; v_dry boolean;
  v_today date := (now() AT TIME ZONE 'Asia/Tashkent')::date; v_max int;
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

  IF NOT EXISTS (SELECT 1 FROM public.crm_pipelines WHERE id = t.pipeline_id AND triggers_enabled) THEN
    v_status := 'skipped'; v_reason := 'Voronka triggerlari o''chiq';
  ELSIF NOT t.enabled OR t.archived_at IS NOT NULL THEN
    v_status := 'skipped'; v_reason := 'Trigger o''chiq';
  -- Another voronka is another event (and may have triggers off): nothing follows a bitim there
  ELSIF r.lead_id IS NOT NULL AND l.pipeline_id IS DISTINCT FROM t.pipeline_id THEN
    v_status := 'skipped'; v_reason := 'Bitim boshqa voronkaga o''tgan';
  -- The brake: triggers can feed each other in ways no single rule sees (no open task → a task → overdue → close …)
  ELSIF r.lead_id IS NOT NULL AND (SELECT count(*) FROM public.crm_trigger_runs x WHERE x.lead_id = r.lead_id AND x.trigger_id = r.trigger_id
                                   AND x.status = 'done' AND x.finished_at > now() - interval '24 hours') >= 5 THEN
    v_status := 'skipped'; v_reason := 'Aylanib qoldi: 24 soatda 5 martadan ko''p';
  -- Where the bitim is. Stage runs: still in the same entry. All-stages runs: still open. Participant runs have no bitim.
  ELSIF r.entry_id IS NOT NULL AND t.stage_id IS DISTINCT FROM (SELECT stage_id FROM public.crm_lead_stage_entries WHERE id = r.entry_id) THEN
    v_status := 'skipped'; v_reason := 'Trigger o''zgartirildi';
  ELSIF r.entry_id IS NOT NULL AND (l.id IS NULL OR r.entry_id IS DISTINCT FROM (SELECT max(id) FROM public.crm_lead_stage_entries WHERE lead_id = l.id)) THEN
    v_status := 'skipped'; v_reason := 'Bitim bosqichdan chiqqan';
  ELSIF r.entry_id IS NULL AND r.lead_id IS NOT NULL AND t.stage_id IS NULL AND (COALESCE(l.is_won, false) OR COALESCE(l.is_lost, false)) THEN
    v_status := 'skipped'; v_reason := 'Bitim yopilgan';
  ELSIF r.entry_id IS NULL AND r.lead_id IS NOT NULL AND t.stage_id IS NOT NULL AND l.stage_id IS DISTINCT FROM t.stage_id THEN
    v_status := 'skipped'; v_reason := 'Bitim bosqichdan chiqqan';
  ELSIF r.lead_id IS NULL AND t.action <> 'sms' THEN
    v_status := 'skipped'; v_reason := 'Ishtirokchilarga faqat SMS yuboriladi';
  ELSIF r.lead_id IS NULL AND NOT COALESCE(ep.paid > 0, false) THEN
    v_status := 'skipped'; v_reason := 'To''lov qaytarilgan';
  ELSIF r.lead_id IS NULL AND ep.no_show_at IS NOT NULL THEN
    v_status := 'skipped'; v_reason := 'Qatnashmagan';
  -- What happened may no longer be so
  ELSIF t.event = 'pay_partial' AND NOT COALESCE(ep.paid > 0 AND ep.paid < ep.price AND ep.no_show_at IS NULL, false) THEN
    v_status := 'skipped'; v_reason := 'To''lov to''liq bo''lgan';
  ELSIF t.event = 'pay_full' AND NOT COALESCE(ep.price > 0 AND ep.paid >= ep.price AND ep.no_show_at IS NULL, false) THEN
    v_status := 'skipped'; v_reason := 'To''lov qaytarilgan';
  ELSIF t.event = 'task_overdue' AND NOT EXISTS (SELECT 1 FROM public.crm_tasks WHERE id = split_part(r.event_key, ':', 2)::uuid AND NOT is_done AND due_date < now()) THEN
    v_status := 'skipped'; v_reason := 'Vazifa yopilgan yoki ko''chirilgan';
  ELSIF t.event = 'no_open_tasks' AND EXISTS (SELECT 1 FROM public.crm_tasks WHERE lead_id = l.id AND NOT is_done) THEN
    v_status := 'skipped'; v_reason := 'Ochiq vazifa bor';
  ELSIF t.event_cfg->>'photos' = 'true' AND NOT public.crm_photos_ready(t.id) THEN
    v_status := 'skipped'; v_reason := 'Suratlar havolasi yo''q';
  ELSIF r.event_key LIKE 'entry:%' AND (SELECT answer FROM public.crm_call_results WHERE entry_id = r.entry_id ORDER BY id DESC LIMIT 1) = 'later' THEN
    v_status := 'skipped'; v_reason := 'Mijoz keyinroq dedi';
  ELSIF r.event_key LIKE 'entry:%'
        AND EXISTS (SELECT 1 FROM public.crm_stages s JOIN public.crm_lead_stage_entries e ON e.stage_id = s.id WHERE e.id = r.entry_id AND s.ask_call_result AND e.via <> 'create')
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
        ELSIF t.event <> 'event_after' AND EXISTS (SELECT 1 FROM public.crm_pipelines p JOIN public.events e ON e.id = p.event_id
                      WHERE p.id = t.pipeline_id AND (COALESCE(e.end_date, e.date) AT TIME ZONE 'Asia/Tashkent')::date < v_today)
              AND NOT (COALESCE(l.is_lost, false) AND (tp.is_general OR EXISTS (SELECT 1 FROM public.events e2 WHERE e2.id = tp.event_id
                                       AND (COALESCE(e2.end_date, e2.date) AT TIME ZONE 'Asia/Tashkent')::date >= v_today))) THEN
          v_status := 'skipped'; v_reason := 'Tadbir o''tgan';
        ELSE
          v_key := public.sms_text_key(tp.pattern);
          v_dry := p_dry_run AND NOT (cl.phone = ANY (COALESCE(p_test_phones, '{}')));
          -- one number at a time: two runs for the same phone can't both pass the limits
          PERFORM pg_advisory_xact_lock(hashtext('sms:' || cl.phone));
          -- the limits count only sends of the same kind: dry runs don't use up the real ones
          -- ponytail: limits count done sms runs by result jsonb (no index on phone); a column + index if runs grow large
          SELECT sms_per_lead_max INTO v_max FROM public.crm_pipelines WHERE id = t.pipeline_id;
          IF t.event_cfg->>'photos' = 'true' AND public.crm_photos_had(t.id, cl.phone) THEN
            v_status := 'skipped'; v_reason := 'Bu tadbir suratlari shu raqamga yuborilgan';
          ELSIF EXISTS (SELECT 1 FROM public.crm_trigger_runs x WHERE x.lead_id = l.id AND x.status = 'done' AND x.result->>'text_key' = v_key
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

  IF v_status = 'pending' THEN   -- the daily SMS limit: back in the queue for tomorrow 09:00, re-checked then
    UPDATE public.crm_trigger_runs
    SET status = 'pending', reason = v_reason, attempts = 0, started_at = NULL,
        due_at = ((v_today + 1) + time '09:00') AT TIME ZONE 'Asia/Tashkent'
    WHERE id = p_run;
    RETURN jsonb_build_object('status', v_status, 'reason', v_reason);
  END IF;
  UPDATE public.crm_trigger_runs SET status = v_status, reason = v_reason, result = v_res, finished_at = now() WHERE id = p_run;
  IF v_status = 'done' AND l.id IS NOT NULL THEN
    INSERT INTO public.crm_notes (lead_id, kind, text, meta, created_by)
    VALUES (l.id, 'trigger', 'Trigger «' || t.name || '»: ' || v_what,
            jsonb_build_object('trigger_id', t.id, 'run_id', r.id, 'action', t.action), NULL);
  END IF;
  RETURN jsonb_build_object('status', v_status, 'reason', v_reason, 'result', v_res);
END $$;

REVOKE ALL ON FUNCTION public.crm_queue_lead_event(uuid, text, text, uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.crm_trigger_scan() FROM PUBLIC, anon, authenticated;
