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
