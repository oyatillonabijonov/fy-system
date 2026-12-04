-- 114: Support for MCP copy_leads, update_task history, and voronka default_assignee_id.
--   1. tasks.updated_by: tracks the signed-in staff member who last updated a task via tasks_touch().
--   2. crm_pipelines.default_assignee_id + updated_by: fallback owner for incoming site/form/call/Telegram
--      leads when round-robin ("Sotuvchilarga navbat bilan") is off or has no active ticked sellers.
--   3. copy_crm_lead(): SECURITY DEFINER helper for copy_leads so lead_score/qualified copy safely
--      (capi stays NULL so Meta CAPI never re-fires) and duplicate open deals are refused atomically.
BEGIN;

-- ─── 1. Tasks: who last edited a task ───────────────────────────────────────
ALTER TABLE public.tasks
  ADD COLUMN IF NOT EXISTS updated_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL;

CREATE OR REPLACE FUNCTION public.tasks_touch()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  NEW.updated_at := now();
  IF TG_OP = 'INSERT' THEN
    NEW.updated_by := COALESCE(auth.uid(), NEW.updated_by);
  ELSE
    NEW.updated_by := auth.uid();
  END IF;
  IF NEW.status = 'done' AND (TG_OP = 'INSERT' OR OLD.status <> 'done') THEN
    NEW.completed_at := now();
    NEW.completed_by := COALESCE(auth.uid(), NEW.completed_by);
  ELSIF NEW.status <> 'done' THEN
    NEW.completed_at := NULL;
    NEW.completed_by := NULL;
  ELSE
    NEW.completed_by := OLD.completed_by;   -- stays done: nobody rewrites who did it
  END IF;
  RETURN NEW;
END;
$$;

-- ─── 2. Voronka default assignee + audit fields ─────────────────────────────
ALTER TABLE public.crm_pipelines
  ADD COLUMN IF NOT EXISTS default_assignee_id uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS updated_by          uuid REFERENCES public.profiles(id) ON DELETE SET NULL;

CREATE OR REPLACE FUNCTION public.crm_pipelines_touch()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  NEW.updated_at := now();
  NEW.updated_by := auth.uid();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trigger_crm_pipelines_touch ON public.crm_pipelines;
CREATE TRIGGER trigger_crm_pipelines_touch
  BEFORE UPDATE ON public.crm_pipelines
  FOR EACH ROW EXECUTE FUNCTION public.crm_pipelines_touch();

-- Round-robin (auto_assign + ticked active sellers) still wins; default_assignee_id is the fallback
-- when auto_assign is off or has no active ticked seller.
CREATE OR REPLACE FUNCTION public.crm_lead_auto_assign()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_auto   boolean;
  v_def    uuid;
  v_seller uuid;
  v_name   text;
BEGIN
  IF NEW.responsible_user_id IS NOT NULL OR NEW.created_by IS NOT NULL THEN RETURN NULL; END IF;
  -- One lead at a time per voronka, or two at once would take the same turn.
  -- NO KEY: doesn't block the foreign-key checks of other bitimlar being inserted.
  SELECT auto_assign, default_assignee_id INTO v_auto, v_def
  FROM public.crm_pipelines WHERE id = NEW.pipeline_id FOR NO KEY UPDATE;
  IF NOT FOUND THEN RETURN NULL; END IF;

  IF v_auto THEN
    SELECT l.responsible_user_id INTO v_seller
    FROM public.crm_leads l
    JOIN public.crm_pipeline_sellers s ON s.pipeline_id = NEW.pipeline_id AND s.user_id = l.responsible_user_id
    JOIN public.profiles p ON p.id = s.user_id AND COALESCE(p.is_active, true)
    WHERE l.client_id = NEW.client_id AND l.id <> NEW.id AND NOT l.is_won AND NOT l.is_lost
    ORDER BY l.created_at DESC LIMIT 1;

    IF v_seller IS NULL THEN
      SELECT s.user_id INTO v_seller
      FROM public.crm_pipeline_sellers s
      JOIN public.profiles p ON p.id = s.user_id AND COALESCE(p.is_active, true)
      WHERE s.pipeline_id = NEW.pipeline_id
      ORDER BY s.last_assigned_at NULLS FIRST, s.created_at, s.user_id LIMIT 1;
    END IF;

    IF v_seller IS NOT NULL THEN
      UPDATE public.crm_pipeline_sellers SET last_assigned_at = clock_timestamp()
      WHERE pipeline_id = NEW.pipeline_id AND user_id = v_seller;
      UPDATE public.crm_leads SET responsible_user_id = v_seller WHERE id = NEW.id;
      INSERT INTO public.crm_notes (lead_id, kind, text, meta, created_at)
      SELECT NEW.id, 'created', 'Avtomatik taqsimlandi: ' || COALESCE(p.full_name, 'sotuvchi'),
             jsonb_build_object('auto_assigned', v_seller), clock_timestamp()
      FROM public.profiles p WHERE p.id = v_seller;
      RETURN NULL;
    END IF;
  END IF;

  IF v_def IS NOT NULL THEN
    SELECT full_name INTO v_name FROM public.profiles WHERE id = v_def AND COALESCE(is_active, true);
    IF FOUND THEN
      UPDATE public.crm_leads SET responsible_user_id = v_def WHERE id = NEW.id;
      INSERT INTO public.crm_notes (lead_id, kind, text, meta, created_at)
      VALUES (NEW.id, 'created', 'Standart mas''ul biriktirildi: ' || COALESCE(v_name, 'xodim'),
              jsonb_build_object('default_assigned', v_def), clock_timestamp());
    END IF;
  END IF;
  RETURN NULL;
END $$;

-- ─── 3. Copy one lead into another pipeline (no move, no duplicate open deal)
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

COMMIT;
