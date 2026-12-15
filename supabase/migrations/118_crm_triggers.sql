-- 118: CRM triggers, part 1 — the engine (docs/superpowers/specs/2026-12-15-crm-triggers-design.md).
-- A bitim's every stage entry is recorded; enabled triggers of that stage are queued in crm_trigger_runs and
-- executed by the amo-sync worker (crm_trigger_claim / crm_trigger_execute) after a re-check.
-- Existing voronkalar are switched OFF (legacy; only an admin turns them on). This migration queues nothing.

-- ── Voronka switch
ALTER TABLE public.crm_pipelines
  ADD COLUMN IF NOT EXISTS triggers_enabled boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS triggers_legacy  boolean NOT NULL DEFAULT false;
UPDATE public.crm_pipelines SET triggers_enabled = false, triggers_legacy = true;

-- ── Triggers: event + delay + action. Deleting = archived_at (kept for history).
CREATE TABLE IF NOT EXISTS public.crm_triggers (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  pipeline_id  uuid NOT NULL REFERENCES public.crm_pipelines(id) ON DELETE CASCADE,
  stage_id     uuid REFERENCES public.crm_stages(id) ON DELETE CASCADE,
  name         text NOT NULL,
  event        text NOT NULL CHECK (event IN ('stage_enter', 'stage_create', 'stage_enter_or_create')),
  event_cfg    jsonb NOT NULL DEFAULT '{}'::jsonb,
  delay_amount int  NOT NULL DEFAULT 0 CHECK (delay_amount >= 0),
  delay_unit   text NOT NULL DEFAULT 'min' CHECK (delay_unit IN ('min', 'hour', 'day')),
  action       text NOT NULL CHECK (action IN ('task_open', 'tasks_close', 'stage_set', 'owner_set')),
  action_cfg   jsonb NOT NULL DEFAULT '{}'::jsonb,
  enabled      boolean NOT NULL DEFAULT false,
  position     int  NOT NULL DEFAULT 0,
  archived_at  timestamptz,
  created_by   uuid DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now(),
  CHECK (stage_id IS NOT NULL)   -- stage events need a stage; "all open stages" (NULL) comes with part 5's events
);
CREATE INDEX IF NOT EXISTS idx_crm_triggers_stage ON public.crm_triggers (stage_id) WHERE archived_at IS NULL;

-- ── Every stage entry of a bitim: delays and event keys hang on it (left and came back = a new entry)
CREATE TABLE IF NOT EXISTS public.crm_lead_stage_entries (
  id         bigserial PRIMARY KEY,
  lead_id    uuid NOT NULL REFERENCES public.crm_leads(id) ON DELETE CASCADE,
  stage_id   uuid NOT NULL,
  entered_at timestamptz NOT NULL DEFAULT now(),
  via        text NOT NULL CHECK (via IN ('create', 'user', 'trigger', 'bulk'))
);
CREATE INDEX IF NOT EXISTS idx_crm_lead_stage_entries_lead ON public.crm_lead_stage_entries (lead_id, id DESC);

-- ── Queue + history: one run per (trigger, event)
CREATE TABLE IF NOT EXISTS public.crm_trigger_runs (
  id          bigserial PRIMARY KEY,
  trigger_id  uuid NOT NULL REFERENCES public.crm_triggers(id) ON DELETE CASCADE,
  lead_id     uuid REFERENCES public.crm_leads(id) ON DELETE CASCADE,
  entry_id    bigint REFERENCES public.crm_lead_stage_entries(id) ON DELETE CASCADE,
  event_key   text NOT NULL,
  due_at      timestamptz NOT NULL,
  status      text NOT NULL DEFAULT 'pending'
              CHECK (status IN ('pending', 'running', 'done', 'skipped', 'cancelled', 'failed', 'check')),
  reason      text,
  attempts    int NOT NULL DEFAULT 0,
  started_at  timestamptz,
  result      jsonb,
  created_at  timestamptz NOT NULL DEFAULT now(),
  finished_at timestamptz,
  UNIQUE (trigger_id, event_key)
);
CREATE INDEX IF NOT EXISTS idx_crm_trigger_runs_due ON public.crm_trigger_runs (due_at) WHERE status IN ('pending', 'running');
CREATE INDEX IF NOT EXISTS idx_crm_trigger_runs_lead ON public.crm_trigger_runs (lead_id) WHERE status = 'pending';

ALTER TABLE public.crm_tasks
  ADD COLUMN IF NOT EXISTS trigger_run_id bigint REFERENCES public.crm_trigger_runs(id) ON DELETE SET NULL;

ALTER TABLE public.crm_notes DROP CONSTRAINT IF EXISTS crm_notes_kind_check;
ALTER TABLE public.crm_notes ADD CONSTRAINT crm_notes_kind_check
  CHECK (kind IN ('note', 'created', 'stage', 'lead', 'merged', 'trigger'));

-- ── Rights: the Sotuv module reads and writes triggers (no delete: archive); runs/entries are read-only
ALTER TABLE public.crm_triggers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.crm_lead_stage_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.crm_trigger_runs ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "crm_triggers read" ON public.crm_triggers;
DROP POLICY IF EXISTS "crm_triggers insert" ON public.crm_triggers;
DROP POLICY IF EXISTS "crm_triggers update" ON public.crm_triggers;
CREATE POLICY "crm_triggers read" ON public.crm_triggers FOR SELECT USING (public.has_permission(auth.uid(), 'sotuv-crmn'));
CREATE POLICY "crm_triggers insert" ON public.crm_triggers FOR INSERT WITH CHECK (public.has_permission(auth.uid(), 'sotuv-crmn'));
CREATE POLICY "crm_triggers update" ON public.crm_triggers FOR UPDATE
  USING (public.has_permission(auth.uid(), 'sotuv-crmn')) WITH CHECK (public.has_permission(auth.uid(), 'sotuv-crmn'));
DROP POLICY IF EXISTS "crm_lead_stage_entries read" ON public.crm_lead_stage_entries;
CREATE POLICY "crm_lead_stage_entries read" ON public.crm_lead_stage_entries FOR SELECT USING (public.has_permission(auth.uid(), 'sotuv-crmn'));
DROP POLICY IF EXISTS "crm_trigger_runs read" ON public.crm_trigger_runs;
CREATE POLICY "crm_trigger_runs read" ON public.crm_trigger_runs FOR SELECT USING (public.has_permission(auth.uid(), 'sotuv-crmn'));

-- ── The voronka switch: crm_pipelines is admin-write (072), so the Sotuv module switches through this.
-- A legacy voronka is turned ON only by an admin (guard below also covers an admin-side direct UPDATE).
CREATE OR REPLACE FUNCTION public.crm_pipeline_triggers_guard()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = public, pg_temp AS $$
BEGIN
  IF NEW.triggers_enabled AND NOT OLD.triggers_enabled AND NEW.triggers_legacy AND NOT public.is_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Faqat admin yoqa oladi' USING ERRCODE = 'insufficient_privilege';
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS trigger_crm_pipeline_triggers_guard ON public.crm_pipelines;
CREATE TRIGGER trigger_crm_pipeline_triggers_guard BEFORE UPDATE OF triggers_enabled ON public.crm_pipelines
  FOR EACH ROW EXECUTE FUNCTION public.crm_pipeline_triggers_guard();

CREATE OR REPLACE FUNCTION public.set_pipeline_triggers(p_pipeline uuid, p_on boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NOT public.has_permission(auth.uid(), 'sotuv-crmn') THEN
    RAISE EXCEPTION 'Ruxsat yo''q' USING ERRCODE = 'insufficient_privilege';
  END IF;
  UPDATE public.crm_pipelines SET triggers_enabled = p_on WHERE id = p_pipeline AND triggers_enabled IS DISTINCT FROM p_on;
END $$;
REVOKE ALL ON FUNCTION public.set_pipeline_triggers(uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_pipeline_triggers(uuid, boolean) TO authenticated;

-- ── Audit: who changed which trigger / switch, before and after (shown in Faollik)
CREATE OR REPLACE FUNCTION public.crm_trigger_audit()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE a record; d text;
BEGIN
  SELECT * INTO a FROM public.get_current_actor() LIMIT 1;
  IF TG_ARGV[0] = 'crm_pipeline' THEN   -- separate statement: NEW has no triggers_enabled on crm_triggers
    d := 'Voronka triggerlari ' || CASE WHEN to_jsonb(NEW)->>'triggers_enabled' = 'true' THEN 'yoqildi: ' ELSE 'o''chirildi: ' END || NEW.name;
  ELSIF TG_OP = 'INSERT' THEN d := 'Trigger qo''shildi: ' || NEW.name;
  ELSE d := 'Trigger o''zgartirildi: ' || NEW.name;
  END IF;
  INSERT INTO public.activity_log (actor_id, actor_email, actor_name, actor_role, action, entity_type, entity_id, entity_name, changes, description)
  VALUES (a.actor_id, a.actor_email, a.actor_name, a.actor_role,
          CASE TG_OP WHEN 'INSERT' THEN 'created' ELSE 'updated' END, TG_ARGV[0], NEW.id::text, NEW.name,
          CASE TG_OP WHEN 'INSERT' THEN to_jsonb(NEW) ELSE jsonb_build_object('before', to_jsonb(OLD), 'after', to_jsonb(NEW)) END,
          d);
  RETURN NULL;
END $$;
DROP TRIGGER IF EXISTS trigger_crm_triggers_audit ON public.crm_triggers;
CREATE TRIGGER trigger_crm_triggers_audit AFTER INSERT OR UPDATE ON public.crm_triggers
  FOR EACH ROW EXECUTE FUNCTION public.crm_trigger_audit('crm_trigger');
DROP TRIGGER IF EXISTS trigger_crm_pipelines_triggers_audit ON public.crm_pipelines;
CREATE TRIGGER trigger_crm_pipelines_triggers_audit AFTER UPDATE OF triggers_enabled ON public.crm_pipelines
  FOR EACH ROW WHEN (OLD.triggers_enabled IS DISTINCT FROM NEW.triggers_enabled)
  EXECUTE FUNCTION public.crm_trigger_audit('crm_pipeline');

CREATE OR REPLACE FUNCTION public.crm_triggers_touch()
RETURNS trigger LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN NEW.updated_at := now(); RETURN NEW; END $$;
DROP TRIGGER IF EXISTS trigger_crm_triggers_touch ON public.crm_triggers;
CREATE TRIGGER trigger_crm_triggers_touch BEFORE UPDATE ON public.crm_triggers
  FOR EACH ROW EXECUTE FUNCTION public.crm_triggers_touch();

-- ═══ Stage entries and the queue ═══════════════════════════════════════════════════════════════════════════
CREATE OR REPLACE FUNCTION public.crm_trigger_delay(p_amount int, p_unit text)
RETURNS interval LANGUAGE sql IMMUTABLE AS $$
  SELECT make_interval(mins  => CASE WHEN p_unit = 'min'  THEN p_amount ELSE 0 END,
                       hours => CASE WHEN p_unit = 'hour' THEN p_amount ELSE 0 END,
                       days  => CASE WHEN p_unit = 'day'  THEN p_amount ELSE 0 END)
$$;

-- Every stage entry: record it; leaving a stage cancels its pending runs and closes the tasks triggers opened;
-- then queue the matching triggers of the new stage. Session flags: fy.bulk = copies/imports (record only),
-- fy.by_trigger = a trigger moved it (no stage_set runs: no loops).
CREATE OR REPLACE FUNCTION public.crm_lead_entry()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_via text; v_entry public.crm_lead_stage_entries;
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.stage_id IS NOT DISTINCT FROM OLD.stage_id THEN RETURN NULL; END IF;
  v_via := CASE WHEN current_setting('fy.bulk', true) = 'on' THEN 'bulk'
                WHEN current_setting('fy.by_trigger', true) = 'on' THEN 'trigger'
                WHEN TG_OP = 'INSERT' THEN 'create' ELSE 'user' END;

  IF TG_OP = 'UPDATE' THEN
    UPDATE public.crm_trigger_runs SET status = 'cancelled', reason = 'Bosqichdan chiqdi', finished_at = now()
    WHERE lead_id = NEW.id AND status = 'pending';
    UPDATE public.crm_tasks SET is_done = true, result = 'Bosqich o''zgardi'
    WHERE lead_id = NEW.id AND NOT is_done AND trigger_run_id IS NOT NULL;
  END IF;

  INSERT INTO public.crm_lead_stage_entries (lead_id, stage_id, via) VALUES (NEW.id, NEW.stage_id, v_via)
  RETURNING * INTO v_entry;

  IF v_via = 'bulk' OR NOT EXISTS (SELECT 1 FROM public.crm_pipelines WHERE id = NEW.pipeline_id AND triggers_enabled) THEN
    RETURN NULL;
  END IF;

  INSERT INTO public.crm_trigger_runs (trigger_id, lead_id, entry_id, event_key, due_at)
  SELECT t.id, NEW.id, v_entry.id, 'entry:' || v_entry.id, v_entry.entered_at + public.crm_trigger_delay(t.delay_amount, t.delay_unit)
  FROM public.crm_triggers t
  WHERE t.stage_id = NEW.stage_id AND t.enabled AND t.archived_at IS NULL
    AND (t.event = 'stage_enter_or_create' OR t.event = CASE TG_OP WHEN 'INSERT' THEN 'stage_create' ELSE 'stage_enter' END)
    AND NOT (v_via = 'trigger' AND t.action = 'stage_set')
  ON CONFLICT (trigger_id, event_key) DO NOTHING;
  RETURN NULL;
END $$;
DROP TRIGGER IF EXISTS trigger_crm_lead_entry ON public.crm_leads;
CREATE TRIGGER trigger_crm_lead_entry AFTER INSERT OR UPDATE OF stage_id ON public.crm_leads
  FOR EACH ROW EXECUTE FUNCTION public.crm_lead_entry();

-- A trigger switched off or archived: its pending runs go
CREATE OR REPLACE FUNCTION public.crm_trigger_off()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  UPDATE public.crm_trigger_runs SET status = 'cancelled', reason = 'Trigger o''chirildi', finished_at = now()
  WHERE trigger_id = NEW.id AND status = 'pending';
  RETURN NULL;
END $$;
DROP TRIGGER IF EXISTS trigger_crm_trigger_off ON public.crm_triggers;
CREATE TRIGGER trigger_crm_trigger_off AFTER UPDATE OF enabled, archived_at ON public.crm_triggers
  FOR EACH ROW WHEN ((OLD.enabled AND NOT NEW.enabled) OR (OLD.archived_at IS NULL AND NEW.archived_at IS NOT NULL))
  EXECUTE FUNCTION public.crm_trigger_off();

-- The voronka switch off: every pending run of its triggers goes (each trigger keeps its own state)
CREATE OR REPLACE FUNCTION public.crm_pipeline_triggers_off()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  UPDATE public.crm_trigger_runs r SET status = 'cancelled', reason = 'Voronka triggerlari o''chirildi', finished_at = now()
  FROM public.crm_triggers t WHERE t.id = r.trigger_id AND t.pipeline_id = NEW.id AND r.status = 'pending';
  RETURN NULL;
END $$;
DROP TRIGGER IF EXISTS trigger_crm_pipeline_triggers_off ON public.crm_pipelines;
CREATE TRIGGER trigger_crm_pipeline_triggers_off AFTER UPDATE OF triggers_enabled ON public.crm_pipelines
  FOR EACH ROW WHEN (OLD.triggers_enabled AND NOT NEW.triggers_enabled)
  EXECUTE FUNCTION public.crm_pipeline_triggers_off();

-- copy_crm_lead (114) unchanged except its first line: copies (the connector's copy_leads) fire no trigger
CREATE OR REPLACE FUNCTION public.copy_crm_lead(
  p_lead_id     uuid,
  p_to_pipeline uuid,
  p_to_stage    uuid DEFAULT NULL,
  p_assignee    uuid DEFAULT NULL,
  p_note        text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid   uuid := auth.uid();
  v_stage uuid;
  v_won   boolean;
  v_lost  boolean;
  src     record;
  v_dup   uuid;
  v_resp  uuid;
  v_new   uuid;
  v_note  text := NULLIF(btrim(COALESCE(p_note, '')), '');
BEGIN
  PERFORM set_config('fy.bulk', 'on', true);   -- 118: a copy fires no CRM trigger
  IF NOT public.has_permission(v_uid, 'sotuv-crmn') THEN
    RAISE EXCEPTION 'Sotuv bo''limiga ruxsat yo''q' USING ERRCODE = 'insufficient_privilege';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.crm_pipelines WHERE id = p_to_pipeline) THEN
    RAISE EXCEPTION 'Voronka topilmadi' USING ERRCODE = 'no_data_found';
  END IF;

  IF p_to_stage IS NOT NULL THEN
    SELECT id, is_won, is_lost INTO v_stage, v_won, v_lost
    FROM public.crm_stages WHERE id = p_to_stage AND pipeline_id = p_to_pipeline;
    IF v_stage IS NULL THEN
      RAISE EXCEPTION 'Bosqich bu voronkaga tegishli emas' USING ERRCODE = 'check_violation';
    END IF;
    IF COALESCE(v_won, false) OR COALESCE(v_lost, false) THEN
      RAISE EXCEPTION 'Faqat ochiq bosqichga nusxalash mumkin' USING ERRCODE = 'check_violation';
    END IF;
  ELSE
    SELECT id INTO v_stage FROM public.crm_stages
    WHERE pipeline_id = p_to_pipeline AND NOT is_won AND NOT is_lost
    ORDER BY sort_order, created_at LIMIT 1;
    IF v_stage IS NULL THEN
      RAISE EXCEPTION 'Voronkada ochiq bosqich yo''q' USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  IF p_assignee IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_assignee AND COALESCE(is_active, true)) THEN
      RAISE EXCEPTION 'Xodim topilmadi (assignee_id)' USING ERRCODE = 'no_data_found';
    END IF;
  END IF;

  SELECT l.id, l.name, l.client_id, l.source, l.responsible_user_id, l.fields, l.attribution, l.lead_score, l.qualified,
         c.full_name AS client_name
  INTO src
  FROM public.crm_leads l
  LEFT JOIN public.clients c ON c.id = l.client_id
  WHERE l.id = p_lead_id;

  IF src.id IS NULL THEN
    RETURN jsonb_build_object('status', 'skipped', 'lead_id', p_lead_id, 'reason', 'Bitim topilmadi');
  END IF;

  IF src.client_id IS NULL THEN
    RETURN jsonb_build_object('status', 'skipped', 'lead_id', p_lead_id, 'reason', 'Mijoz biriktirilmagan');
  END IF;

  -- Serialize concurrent copies for the same (target pipeline, client) so duplicates cannot slip in
  PERFORM pg_advisory_xact_lock(hashtextextended('copy_crm_lead:' || p_to_pipeline || ':' || src.client_id, 0));

  SELECT id INTO v_dup FROM public.crm_leads
  WHERE client_id = src.client_id AND pipeline_id = p_to_pipeline AND NOT is_won AND NOT is_lost
  ORDER BY created_at DESC LIMIT 1;

  IF v_dup IS NOT NULL THEN
    RETURN jsonb_build_object(
      'status', 'skipped',
      'lead_id', p_lead_id,
      'client_id', src.client_id,
      'client_name', src.client_name,
      'existing_lead_id', v_dup,
      'reason', 'Mijozda bu voronkada ochiq bitim bor'
    );
  END IF;

  v_resp := COALESCE(p_assignee, src.responsible_user_id);

  INSERT INTO public.crm_leads (
    name, pipeline_id, stage_id, client_id, price, source, responsible_user_id,
    created_by, fields, attribution, lead_score, qualified, capi
  )
  VALUES (
    src.name, p_to_pipeline, v_stage, src.client_id, 0, src.source, v_resp,
    v_uid, src.fields, src.attribution, src.lead_score, src.qualified, NULL
  )
  RETURNING id INTO v_new;

  IF v_note IS NOT NULL THEN
    INSERT INTO public.crm_notes (lead_id, kind, text, created_by, created_at)
    VALUES (v_new, 'note', v_note, v_uid, GREATEST(clock_timestamp(), now() + interval '1 millisecond'));
  END IF;

  RETURN jsonb_build_object(
    'status', 'created',
    'source_lead_id', p_lead_id,
    'lead_id', v_new,
    'client_id', src.client_id,
    'client_name', src.client_name,
    'responsible_user_id', v_resp
  );
END;
$$;

REVOKE ALL ON FUNCTION public.copy_crm_lead(uuid, uuid, uuid, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.copy_crm_lead(uuid, uuid, uuid, uuid, text) TO authenticated;
