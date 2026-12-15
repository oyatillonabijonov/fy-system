-- 119: CRM triggers, part 2 — the SMS action (docs/superpowers/specs/2026-12-15-crm-triggers-design.md).
-- Texts carry an ERP-side event tag (Eskiz's text is untouched); a trigger sends an approved, blank-free text
-- exactly as approved, within the per-bitim and per-number-per-day limits, at any hour; dry run by default
-- (the worker passes its TRIGGER_SMS_* settings to crm_trigger_execute).

ALTER TABLE public.sms_templates
  ADD COLUMN IF NOT EXISTS event_id   uuid REFERENCES public.events(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS is_general boolean NOT NULL DEFAULT false;
ALTER TABLE public.crm_pipelines
  ADD COLUMN IF NOT EXISTS sms_per_lead_max int NOT NULL DEFAULT 6 CHECK (sms_per_lead_max >= 0);
ALTER TABLE public.sms_campaigns
  ADD COLUMN IF NOT EXISTS any_hour       boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS trigger_run_id bigint REFERENCES public.crm_trigger_runs(id) ON DELETE SET NULL;
-- check = Eskiz may or may not have taken it (a network error mid-request): never resent automatically
ALTER TABLE public.sms_messages DROP CONSTRAINT IF EXISTS sms_messages_status_check;
ALTER TABLE public.sms_messages ADD CONSTRAINT sms_messages_status_check
  CHECK (status IN ('queued', 'sent', 'delivered', 'failed', 'cancelled', 'check'));
ALTER TABLE public.crm_triggers DROP CONSTRAINT IF EXISTS crm_triggers_action_check;
ALTER TABLE public.crm_triggers ADD CONSTRAINT crm_triggers_action_check
  CHECK (action IN ('task_open', 'tasks_close', 'stage_set', 'owner_set', 'sms'));

-- The same text in Eskiz several times (spacing / line breaks only) is one text here
CREATE OR REPLACE FUNCTION public.sms_text_key(p text)
RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT lower(btrim(regexp_replace(p, '\s+', ' ', 'g'))) $$;

-- Tag a text (and its twins) with an event, or Umumiy, or nothing
CREATE OR REPLACE FUNCTION public.set_sms_template_tag(p_template uuid, p_event uuid, p_general boolean)
RETURNS int LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE n int;
BEGIN
  IF NOT (public.has_permission(auth.uid(), 'sms') OR public.has_permission(auth.uid(), 'sotuv-crmn')) THEN
    RAISE EXCEPTION 'Ruxsat yo''q' USING ERRCODE = 'insufficient_privilege';
  END IF;
  UPDATE public.sms_templates
  SET event_id = CASE WHEN p_general THEN NULL ELSE p_event END, is_general = COALESCE(p_general, false)
  WHERE public.sms_text_key(COALESCE(pattern, text)) = (SELECT public.sms_text_key(COALESCE(pattern, text)) FROM public.sms_templates WHERE id = p_template);
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;
REVOKE ALL ON FUNCTION public.set_sms_template_tag(uuid, uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_sms_template_tag(uuid, uuid, boolean) TO authenticated;

-- The trigger form's text list: approved, visible, a fixed text (Eskiz's pattern without %w / %d), one per text;
-- this voronka's event first. The text shown is Eskiz's approved pattern — exactly what a trigger sends.
CREATE OR REPLACE FUNCTION public.trigger_sms_templates(p_pipeline uuid)
RETURNS TABLE (id uuid, text text, eskiz_id int, kind text, event_id uuid, is_general boolean, scope text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = public, pg_temp AS $$
  WITH ev AS (SELECT event_id FROM public.crm_pipelines WHERE id = p_pipeline),
  one AS (
    SELECT DISTINCT ON (public.sms_text_key(t.pattern)) t.id, t.pattern AS text, t.eskiz_id, t.kind, t.event_id, t.is_general
    FROM public.sms_templates t
    WHERE t.status = 'approved' AND NOT t.hidden AND t.kind IS NOT NULL AND t.pattern IS NOT NULL AND t.pattern !~ '%w|%d'
    ORDER BY public.sms_text_key(t.pattern), (t.kind = 'reminder') DESC, t.eskiz_id NULLS LAST, t.created_at
  )
  SELECT o.id, o.text, o.eskiz_id, o.kind, o.event_id, o.is_general,
         CASE WHEN o.is_general THEN 'general'
              WHEN o.event_id IS NULL THEN 'untagged'
              WHEN o.event_id = (SELECT event_id FROM ev) THEN 'this'
              ELSE 'other' END AS scope
  FROM one o
  ORDER BY CASE WHEN o.is_general THEN 2 WHEN o.event_id IS NULL THEN 4
                WHEN o.event_id = (SELECT event_id FROM ev) THEN 1 ELSE 3 END, o.text
$$;
GRANT EXECUTE ON FUNCTION public.trigger_sms_templates(uuid) TO authenticated;

-- ═══ The sms action ═══════════════════════════════════════════════════════════════════════════════════════
-- crm_trigger_execute gains the worker's dry-run settings (default: dry run) and the sms branch; the rest of
-- 118's body is unchanged. Order of SMS checks: usable text → client phone → opt-out → event over → (lock the
-- number) → this text on this bitim → this text to this number today → per-bitim cap → per-number daily cap.
DROP FUNCTION IF EXISTS public.crm_trigger_execute(bigint);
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
REVOKE ALL ON FUNCTION public.crm_trigger_execute(bigint, boolean, text[]) FROM PUBLIC, anon, authenticated;
