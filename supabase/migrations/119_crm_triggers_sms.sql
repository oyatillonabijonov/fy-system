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
  WHERE public.sms_text_key(text) = (SELECT public.sms_text_key(text) FROM public.sms_templates WHERE id = p_template);
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;
REVOKE ALL ON FUNCTION public.set_sms_template_tag(uuid, uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_sms_template_tag(uuid, uuid, boolean) TO authenticated;

-- The trigger form's text list: approved, visible, blank-free, one per text; this voronka's event first
CREATE OR REPLACE FUNCTION public.trigger_sms_templates(p_pipeline uuid)
RETURNS TABLE (id uuid, text text, eskiz_id int, kind text, event_id uuid, is_general boolean, scope text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = public, pg_temp AS $$
  WITH ev AS (SELECT event_id FROM public.crm_pipelines WHERE id = p_pipeline),
  one AS (
    SELECT DISTINCT ON (public.sms_text_key(t.text)) t.id, t.text, t.eskiz_id, t.kind, t.event_id, t.is_general
    FROM public.sms_templates t
    WHERE t.status = 'approved' AND NOT t.hidden AND t.kind IS NOT NULL AND t.text !~ '\{[^{}]+\}'
    ORDER BY public.sms_text_key(t.text), (t.kind = 'reminder') DESC, t.eskiz_id NULLS LAST, t.created_at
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
