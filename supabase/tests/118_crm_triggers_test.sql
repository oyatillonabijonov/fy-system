-- Behavioural tests for migration 118 (CRM triggers, part 1). THROWAWAY DB only.
\set ON_ERROR_STOP on
\ir _helpers.sql
DO $staff$ BEGIN
  PERFORM pg_temp.make_staff('a1180000-0000-0000-0000-000000000001', 'admin118@fy.uz', 'Admin118', 'admin');
  PERFORM pg_temp.make_staff('a1180000-0000-0000-0000-000000000002', 'seller118@fy.uz', 'Seller118', 'xodim');
  PERFORM pg_temp.make_staff('a1180000-0000-0000-0000-000000000003', 'other118@fy.uz', 'Other118', 'xodim');
  PERFORM pg_temp.make_staff('a1180000-0000-0000-0000-000000000004', 'off118@fy.uz', 'Off118', 'xodim');
END $staff$;
UPDATE public.profiles SET is_active = false WHERE id = 'a1180000-0000-0000-0000-000000000004';
INSERT INTO public.user_permissions (user_id, module, can_view)
VALUES ('a1180000-0000-0000-0000-000000000002', 'sotuv-crmn', true);

-- P = a new voronka (stages A, B, LOST); OLD = a legacy one
INSERT INTO public.crm_pipelines (id, name) VALUES
  ('c1180000-0000-0000-0000-000000000001', 'Sinov118'), ('c1180000-0000-0000-0000-000000000002', 'Eski118');
UPDATE public.crm_pipelines SET triggers_legacy = true, triggers_enabled = false WHERE id = 'c1180000-0000-0000-0000-000000000002';
INSERT INTO public.crm_stages (id, pipeline_id, name, sort_order, is_lost) VALUES
  ('d1180000-0000-0000-0000-00000000000a', 'c1180000-0000-0000-0000-000000000001', 'A', 0, false),
  ('d1180000-0000-0000-0000-00000000000b', 'c1180000-0000-0000-0000-000000000001', 'B', 1, false),
  ('d1180000-0000-0000-0000-00000000000f', 'c1180000-0000-0000-0000-000000000001', 'LOST', 2, true),
  ('d1180000-0000-0000-0000-0000000000a2', 'c1180000-0000-0000-0000-000000000002', 'A', 0, false),
  ('d1180000-0000-0000-0000-0000000000b2', 'c1180000-0000-0000-0000-000000000002', 'B', 1, false);

GRANT USAGE ON SCHEMA public TO authenticated;

-- ── Task 1: schema, legacy switch, rights, audit
DO $$
DECLARE p public.crm_pipelines;
BEGIN
  SELECT * INTO p FROM public.crm_pipelines WHERE id = 'c1180000-0000-0000-0000-000000000001';
  IF NOT p.triggers_enabled OR p.triggers_legacy THEN RAISE EXCEPTION 'TEST 2 FAILED (new voronka defaults on, not legacy)'; END IF;
END $$;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1180000-0000-0000-0000-000000000002', false);
DO $$
DECLARE n int; ok boolean := false;
BEGIN
  -- the seller can't turn a legacy voronka on
  BEGIN
    PERFORM public.set_pipeline_triggers('c1180000-0000-0000-0000-000000000002', true);
  EXCEPTION WHEN OTHERS THEN ok := SQLERRM LIKE '%Faqat admin yoqa oladi%';
  END;
  IF NOT ok THEN RAISE EXCEPTION 'TEST 1 FAILED (seller turned a legacy voronka on)'; END IF;
  -- …but switches a new one off and on
  PERFORM public.set_pipeline_triggers('c1180000-0000-0000-0000-000000000001', false);
  PERFORM public.set_pipeline_triggers('c1180000-0000-0000-0000-000000000001', true);
  IF NOT (SELECT triggers_enabled FROM public.crm_pipelines WHERE id = 'c1180000-0000-0000-0000-000000000001') THEN
    RAISE EXCEPTION 'TEST 2 FAILED (seller switch on a new voronka)'; END IF;

  -- the seller makes a trigger; it starts off
  INSERT INTO public.crm_triggers (id, pipeline_id, stage_id, name, event, action, action_cfg)
  VALUES ('f1180000-0000-0000-0000-000000000001', 'c1180000-0000-0000-0000-000000000001', 'd1180000-0000-0000-0000-00000000000b',
          'Qo''ng''iroq', 'stage_enter', 'task_open', '{"text":"Qo''ng''iroq qiling","due":{"type":"after","amount":0,"unit":"min"}}');
  IF (SELECT enabled FROM public.crm_triggers WHERE id = 'f1180000-0000-0000-0000-000000000001') THEN
    RAISE EXCEPTION 'TEST 3 FAILED (a new trigger starts off)'; END IF;
  ok := false;
  BEGIN
    INSERT INTO public.crm_triggers (pipeline_id, stage_id, name, event, action)
    VALUES ('c1180000-0000-0000-0000-000000000001', 'd1180000-0000-0000-0000-00000000000b', 'x', 'sms_foo', 'task_open');
  EXCEPTION WHEN check_violation THEN ok := true;
  END;
  IF NOT ok THEN RAISE EXCEPTION 'TEST 3 FAILED (unknown event accepted)'; END IF;
  UPDATE public.crm_triggers SET name = 'Qo''ng''iroq qilish' WHERE id = 'f1180000-0000-0000-0000-000000000001';
  DELETE FROM public.crm_triggers WHERE id = 'f1180000-0000-0000-0000-000000000001';
  GET DIAGNOSTICS n = ROW_COUNT;
  IF n <> 0 THEN RAISE EXCEPTION 'TEST 3 FAILED (seller deleted a trigger)'; END IF;
END $$;

SELECT set_config('request.jwt.claim.sub', 'a1180000-0000-0000-0000-000000000001', false);
SELECT public.set_pipeline_triggers('c1180000-0000-0000-0000-000000000002', true);
SELECT public.set_pipeline_triggers('c1180000-0000-0000-0000-000000000002', false);
RESET ROLE;

DO $$
BEGIN
  IF (SELECT count(*) FROM public.activity_log WHERE entity_type = 'crm_trigger' AND entity_id = 'f1180000-0000-0000-0000-000000000001') <> 2 THEN
    RAISE EXCEPTION 'TEST 4 FAILED (trigger insert + update logged): %',
      (SELECT count(*) FROM public.activity_log WHERE entity_type = 'crm_trigger'); END IF;
  IF (SELECT count(*) FROM public.activity_log WHERE entity_type = 'crm_pipeline' AND entity_id = 'c1180000-0000-0000-0000-000000000002' AND actor_id = 'a1180000-0000-0000-0000-000000000001') <> 2 THEN
    RAISE EXCEPTION 'TEST 4 FAILED (switch logged)'; END IF;
  INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id)
  VALUES ('b1180000-0000-0000-0000-000000000099', 'Feed', 'c1180000-0000-0000-0000-000000000001', 'd1180000-0000-0000-0000-00000000000a');
  INSERT INTO public.crm_notes (lead_id, kind, text) VALUES ('b1180000-0000-0000-0000-000000000099', 'trigger', 'Trigger «x»: vazifa ochildi');
  RAISE NOTICE '118 task 1: OK';
END $$;
