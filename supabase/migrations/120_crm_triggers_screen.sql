-- 120: CRM triggers, part 3 — what the screen needs (docs/superpowers/plans/2026-12-15-crm-triggers-part3-screen.md).

-- "Hozirgi bitimlarga ham qo'llash": bitimlar already in the trigger's stage. Preview (p_commit false) only counts;
-- commit queues one run per current entry, as if it had just been entered with the delay counted from the entry
-- (an overdue one is due now). One run per entry (the 118 key), so applying twice or after a normal entry adds nothing.
CREATE OR REPLACE FUNCTION public.crm_trigger_apply_existing(p_trigger uuid, p_commit boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE t public.crm_triggers; n int;
BEGIN
  IF NOT public.has_permission(auth.uid(), 'sotuv-crmn') THEN
    RAISE EXCEPTION 'Ruxsat yo''q' USING ERRCODE = 'insufficient_privilege';
  END IF;
  SELECT * INTO t FROM public.crm_triggers WHERE id = p_trigger AND archived_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Trigger topilmadi' USING ERRCODE = 'no_data_found'; END IF;
  IF p_commit AND NOT (t.enabled AND EXISTS (SELECT 1 FROM public.crm_pipelines WHERE id = t.pipeline_id AND triggers_enabled)) THEN
    RAISE EXCEPTION 'Avval triggerni yoqing' USING ERRCODE = 'check_violation';
  END IF;

  IF t.event NOT IN ('stage_enter', 'stage_enter_or_create') THEN RETURN jsonb_build_object('leads', 0, 'sms', 0); END IF;
  CREATE TEMP TABLE IF NOT EXISTS _apply (entry_id bigint, lead_id uuid, entered_at timestamptz) ON COMMIT DROP;
  TRUNCATE _apply;
  INSERT INTO _apply
  SELECT e.id, l.id, COALESCE(e.entered_at, l.stage_changed_at, l.created_at)
  FROM public.crm_leads l
  LEFT JOIN LATERAL (SELECT id, stage_id, entered_at FROM public.crm_lead_stage_entries WHERE lead_id = l.id ORDER BY id DESC LIMIT 1) e ON true
  WHERE l.stage_id = t.stage_id
    AND (e.id IS NULL OR (e.stage_id = t.stage_id
         AND NOT EXISTS (SELECT 1 FROM public.crm_trigger_runs r WHERE r.trigger_id = t.id AND r.event_key = 'entry:' || e.id)));
  SELECT count(*) INTO n FROM _apply;

  IF p_commit THEN
    -- a bitim from before 118 has no entry row yet: give it one, dated when it entered the stage
    WITH made AS (
      INSERT INTO public.crm_lead_stage_entries (lead_id, stage_id, entered_at, via)
      SELECT lead_id, t.stage_id, entered_at, 'bulk' FROM _apply WHERE entry_id IS NULL RETURNING id, lead_id)
    UPDATE _apply a SET entry_id = made.id FROM made WHERE made.lead_id = a.lead_id;
    INSERT INTO public.crm_trigger_runs (trigger_id, lead_id, entry_id, event_key, due_at)
    SELECT t.id, a.lead_id, a.entry_id, 'entry:' || a.entry_id,
           greatest(now(), a.entered_at + public.crm_trigger_delay(t.delay_amount, t.delay_unit))
    FROM _apply a
    ON CONFLICT (trigger_id, event_key) DO NOTHING;
    GET DIAGNOSTICS n = ROW_COUNT;
  END IF;
  RETURN jsonb_build_object('leads', n, 'sms', CASE WHEN t.action = 'sms' THEN n ELSE 0 END);
END $$;
REVOKE ALL ON FUNCTION public.crm_trigger_apply_existing(uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.crm_trigger_apply_existing(uuid, boolean) TO authenticated;

-- A colleague's edits show live (LiveSync)
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'crm_triggers') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.crm_triggers;
  END IF;
END $$;
