-- Behavioural tests for migration 120 (CRM triggers, part 3: the screen). THROWAWAY DB only.
\set ON_ERROR_STOP on
\ir _helpers.sql
DO $staff$ BEGIN
  PERFORM pg_temp.make_staff('a1200000-0000-0000-0000-000000000001', 'seller120@fy.uz', 'Seller120', 'xodim');
  PERFORM pg_temp.make_staff('a1200000-0000-0000-0000-000000000002', 'nobody120@fy.uz', 'Nobody120', 'xodim');
END $staff$;
INSERT INTO public.user_permissions (user_id, module, can_view, can_edit) VALUES ('a1200000-0000-0000-0000-000000000001', 'sotuv-crmn', true, true);   -- can_edit: sees every bitim (126)
INSERT INTO public.crm_pipelines (id, name) VALUES ('c1200000-0000-0000-0000-000000000001', 'P120');
INSERT INTO public.crm_stages (id, pipeline_id, name, sort_order) VALUES
  ('d1200000-0000-0000-0000-00000000000a', 'c1200000-0000-0000-0000-000000000001', 'A', 0),
  ('d1200000-0000-0000-0000-00000000000b', 'c1200000-0000-0000-0000-000000000001', 'B', 1);
INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id) VALUES
  ('b1200000-0000-0000-0000-000000000001', 'Eski', 'c1200000-0000-0000-0000-000000000001', 'd1200000-0000-0000-0000-00000000000b'),
  ('b1200000-0000-0000-0000-000000000002', 'Yangi', 'c1200000-0000-0000-0000-000000000001', 'd1200000-0000-0000-0000-00000000000b'),
  ('b1200000-0000-0000-0000-000000000003', 'Boshqa', 'c1200000-0000-0000-0000-000000000001', 'd1200000-0000-0000-0000-00000000000a');
UPDATE public.crm_lead_stage_entries SET entered_at = now() - interval '3 days' WHERE lead_id = 'b1200000-0000-0000-0000-000000000001';
INSERT INTO public.crm_triggers (id, pipeline_id, stage_id, name, event, action, delay_amount, delay_unit) VALUES
  ('f1200000-0000-0000-0000-000000000001', 'c1200000-0000-0000-0000-000000000001', 'd1200000-0000-0000-0000-00000000000b', 'T', 'stage_enter_or_create', 'sms', 2, 'day'),
  ('f1200000-0000-0000-0000-000000000002', 'c1200000-0000-0000-0000-000000000001', 'd1200000-0000-0000-0000-00000000000b', 'C', 'stage_create', 'task_open', 0, 'min');
GRANT USAGE ON SCHEMA public TO authenticated;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1200000-0000-0000-0000-000000000001', false);
DO $$
DECLARE x jsonb; ok boolean := false;
BEGIN
  x := public.crm_trigger_apply_existing('f1200000-0000-0000-0000-000000000001', false);
  IF x IS DISTINCT FROM '{"leads": 2, "sms": 2}'::jsonb THEN RAISE EXCEPTION 'TEST 1 FAILED (preview): %', x; END IF;
  IF (SELECT count(*) FROM public.crm_trigger_runs) <> 0 THEN RAISE EXCEPTION 'TEST 1 FAILED (preview wrote)'; END IF;
  x := public.crm_trigger_apply_existing('f1200000-0000-0000-0000-000000000002', false);
  IF x IS DISTINCT FROM '{"leads": 0, "sms": 0}'::jsonb THEN RAISE EXCEPTION 'TEST 2 FAILED (a create-only trigger has nobody): %', x; END IF;
  BEGIN
    PERFORM public.crm_trigger_apply_existing('f1200000-0000-0000-0000-000000000001', true);
  EXCEPTION WHEN OTHERS THEN ok := SQLERRM LIKE '%Avval triggerni yoqing%';
  END;
  IF NOT ok THEN RAISE EXCEPTION 'TEST 3 FAILED (applied an off trigger)'; END IF;
  UPDATE public.crm_triggers SET enabled = true WHERE id = 'f1200000-0000-0000-0000-000000000001';
  x := public.crm_trigger_apply_existing('f1200000-0000-0000-0000-000000000001', true);
  IF x IS DISTINCT FROM '{"leads": 2, "sms": 2}'::jsonb THEN RAISE EXCEPTION 'TEST 4 FAILED (commit): %', x; END IF;
  x := public.crm_trigger_apply_existing('f1200000-0000-0000-0000-000000000001', true);
  IF x IS DISTINCT FROM '{"leads": 0, "sms": 0}'::jsonb THEN RAISE EXCEPTION 'TEST 5 FAILED (second commit): %', x; END IF;
END $$;
SELECT set_config('request.jwt.claim.sub', 'a1200000-0000-0000-0000-000000000002', false);
DO $$
DECLARE ok boolean := false;
BEGIN
  BEGIN PERFORM public.crm_trigger_apply_existing('f1200000-0000-0000-0000-000000000001', false);
  EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'TEST 6 FAILED (outsider)'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
  IF (SELECT due_at FROM public.crm_trigger_runs WHERE lead_id = 'b1200000-0000-0000-0000-000000000001') IS DISTINCT FROM now() AND
     (SELECT due_at FROM public.crm_trigger_runs WHERE lead_id = 'b1200000-0000-0000-0000-000000000001') > now()
  THEN RAISE EXCEPTION 'TEST 4 FAILED (overdue entry due now)'; END IF;
  IF (SELECT due_at FROM public.crm_trigger_runs WHERE lead_id = 'b1200000-0000-0000-0000-000000000002') <= now() + interval '1 day'
  THEN RAISE EXCEPTION 'TEST 4 FAILED (fresh entry keeps its delay)'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'crm_triggers')
  THEN RAISE EXCEPTION 'TEST 7 FAILED (not live)'; END IF;
END $$;

-- a bitim from before 118 has no entry row: it counts too (its clock = when it entered the stage)
INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id, created_at) VALUES
  ('b1200000-0000-0000-0000-000000000004', 'Entrysiz', 'c1200000-0000-0000-0000-000000000001', 'd1200000-0000-0000-0000-00000000000b', now() - interval '30 days');
DELETE FROM public.crm_lead_stage_entries WHERE lead_id = 'b1200000-0000-0000-0000-000000000004';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1200000-0000-0000-0000-000000000001', false);
DO $$
DECLARE x jsonb;
BEGIN
  x := public.crm_trigger_apply_existing('f1200000-0000-0000-0000-000000000001', false);
  IF x IS DISTINCT FROM '{"leads": 1, "sms": 1}'::jsonb THEN RAISE EXCEPTION 'TEST 8 FAILED (entry-less bitim counted): %', x; END IF;
  x := public.crm_trigger_apply_existing('f1200000-0000-0000-0000-000000000001', true);
  IF x IS DISTINCT FROM '{"leads": 1, "sms": 1}'::jsonb THEN RAISE EXCEPTION 'TEST 8 FAILED (entry-less bitim queued): %', x; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
  IF (SELECT count(*) FROM public.crm_trigger_runs r JOIN public.crm_lead_stage_entries e ON e.id = r.entry_id
      WHERE r.lead_id = 'b1200000-0000-0000-0000-000000000004' AND e.via = 'bulk') IS DISTINCT FROM 1::bigint THEN RAISE EXCEPTION 'TEST 8 FAILED (entry made)'; END IF;
END $$;

-- review I-1: an edit cancels the queued runs; applying again brings them back (a done or skipped one stays)
INSERT INTO public.crm_triggers (id, pipeline_id, stage_id, name, event, action, action_cfg, enabled, delay_amount, delay_unit) VALUES
  ('f1200000-0000-0000-0000-000000000005', 'c1200000-0000-0000-0000-000000000001', 'd1200000-0000-0000-0000-00000000000a', 'Tahrir', 'stage_enter', 'task_open', '{"text":"a","kind":"other"}', true, 2, 'day');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1200000-0000-0000-0000-000000000001', false);
SELECT public.crm_trigger_apply_existing('f1200000-0000-0000-0000-000000000005', true);
UPDATE public.crm_triggers SET delay_amount = 3 WHERE id = 'f1200000-0000-0000-0000-000000000005';
DO $$
DECLARE x jsonb; r public.crm_trigger_runs;
BEGIN
  IF (SELECT status FROM public.crm_trigger_runs WHERE trigger_id = 'f1200000-0000-0000-0000-000000000005') IS DISTINCT FROM 'cancelled' THEN RAISE EXCEPTION 'TEST 9 FAILED (setup)'; END IF;
  x := public.crm_trigger_apply_existing('f1200000-0000-0000-0000-000000000005', false);
  IF x->>'leads' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'TEST 9 FAILED (a cancelled run hides the bitim): %', x; END IF;
  x := public.crm_trigger_apply_existing('f1200000-0000-0000-0000-000000000005', true);
  SELECT * INTO r FROM public.crm_trigger_runs WHERE trigger_id = 'f1200000-0000-0000-0000-000000000005';
  IF x->>'leads' IS DISTINCT FROM '1' OR r.status IS DISTINCT FROM 'pending' OR r.reason IS NOT NULL OR r.due_at < now() + interval '2 days 23 hours'
  THEN RAISE EXCEPTION 'TEST 9 FAILED (revived with the new delay): % %', x, to_jsonb(r); END IF;
END $$;
-- review I-4: the voronka switch off says so, not "switch the trigger on"
SELECT public.set_pipeline_triggers('c1200000-0000-0000-0000-000000000001', false);
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM public.crm_trigger_apply_existing('f1200000-0000-0000-0000-000000000005', true);
  EXCEPTION WHEN OTHERS THEN ok := SQLERRM LIKE '%umumiy tugmasi%'; END;
  IF NOT ok THEN RAISE EXCEPTION 'TEST 10 FAILED (voronka switch message)'; END IF;
END $$;
RESET ROLE;
