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
END $$;

-- ── Task 2: stage entries, enqueue, cancel (as the service role: no JWT)
INSERT INTO public.crm_triggers (id, pipeline_id, stage_id, name, event, action, enabled, delay_amount, delay_unit, archived_at) VALUES
  ('f1180000-0000-0000-0000-000000000011', 'c1180000-0000-0000-0000-000000000001', 'd1180000-0000-0000-0000-00000000000b', 'enter5', 'stage_enter', 'task_open', true, 5, 'min', NULL),
  ('f1180000-0000-0000-0000-000000000012', 'c1180000-0000-0000-0000-000000000001', 'd1180000-0000-0000-0000-00000000000b', 'create', 'stage_create', 'task_open', true, 0, 'min', NULL),
  ('f1180000-0000-0000-0000-000000000013', 'c1180000-0000-0000-0000-000000000001', 'd1180000-0000-0000-0000-00000000000b', 'off', 'stage_enter', 'task_open', false, 0, 'min', NULL),
  ('f1180000-0000-0000-0000-000000000014', 'c1180000-0000-0000-0000-000000000001', 'd1180000-0000-0000-0000-00000000000b', 'archived', 'stage_enter', 'task_open', true, 0, 'min', now()),
  ('f1180000-0000-0000-0000-000000000015', 'c1180000-0000-0000-0000-000000000001', 'd1180000-0000-0000-0000-00000000000b', 'both', 'stage_enter_or_create', 'tasks_close', true, 2, 'day', NULL),
  ('f1180000-0000-0000-0000-000000000016', 'c1180000-0000-0000-0000-000000000001', 'd1180000-0000-0000-0000-00000000000b', 'move', 'stage_enter', 'stage_set', true, 0, 'min', NULL),
  ('f1180000-0000-0000-0000-000000000017', 'c1180000-0000-0000-0000-000000000002', 'd1180000-0000-0000-0000-0000000000b2', 'legacy', 'stage_enter', 'task_open', true, 0, 'min', NULL);
INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id) VALUES
  ('b1180000-0000-0000-0000-000000000001', 'L1', 'c1180000-0000-0000-0000-000000000001', 'd1180000-0000-0000-0000-00000000000a'),
  ('b1180000-0000-0000-0000-000000000003', 'L3', 'c1180000-0000-0000-0000-000000000001', 'd1180000-0000-0000-0000-00000000000a'),
  ('b1180000-0000-0000-0000-000000000004', 'L4', 'c1180000-0000-0000-0000-000000000001', 'd1180000-0000-0000-0000-00000000000a'),
  ('b1180000-0000-0000-0000-000000000005', 'L5', 'c1180000-0000-0000-0000-000000000001', 'd1180000-0000-0000-0000-00000000000a'),
  ('b1180000-0000-0000-0000-000000000006', 'L6', 'c1180000-0000-0000-0000-000000000002', 'd1180000-0000-0000-0000-0000000000a2');

CREATE FUNCTION pg_temp.runs(p_trigger text, p_lead text, p_status text DEFAULT NULL) RETURNS int LANGUAGE sql AS $f$
  SELECT count(*)::int FROM public.crm_trigger_runs
  WHERE trigger_id = ('f1180000-0000-0000-0000-0000000000' || p_trigger)::uuid
    AND lead_id = ('b1180000-0000-0000-0000-0000000000' || p_lead)::uuid AND (p_status IS NULL OR status = p_status) $f$;

DO $$
DECLARE r public.crm_trigger_runs; e public.crm_lead_stage_entries;
BEGIN
  IF public.crm_trigger_delay(5, 'min') <> interval '5 min' OR public.crm_trigger_delay(20, 'hour') <> interval '20 hours'
     OR public.crm_trigger_delay(2, 'day') <> interval '2 days' THEN RAISE EXCEPTION 'TEST 2.1 FAILED (delay)'; END IF;

  -- L1: A -> B
  UPDATE public.crm_leads SET stage_id = 'd1180000-0000-0000-0000-00000000000b' WHERE id = 'b1180000-0000-0000-0000-000000000001';
  SELECT * INTO e FROM public.crm_lead_stage_entries WHERE lead_id = 'b1180000-0000-0000-0000-000000000001' ORDER BY id DESC LIMIT 1;
  IF e.via <> 'user' OR e.stage_id <> 'd1180000-0000-0000-0000-00000000000b' THEN RAISE EXCEPTION 'TEST 2.2 FAILED (entry): %', to_jsonb(e); END IF;
  SELECT * INTO r FROM public.crm_trigger_runs WHERE trigger_id = 'f1180000-0000-0000-0000-000000000011' AND lead_id = 'b1180000-0000-0000-0000-000000000001';
  IF r.status <> 'pending' OR r.due_at <> e.entered_at + interval '5 min' OR r.event_key <> 'entry:' || e.id OR r.entry_id <> e.id THEN
    RAISE EXCEPTION 'TEST 2.2 FAILED (run): %', to_jsonb(r); END IF;
  IF pg_temp.runs('12', '01') <> 0 OR pg_temp.runs('15', '01') <> 1 OR pg_temp.runs('16', '01') <> 1 THEN
    RAISE EXCEPTION 'TEST 2.2 FAILED (only enter events on a move)'; END IF;
  IF (SELECT due_at FROM public.crm_trigger_runs WHERE trigger_id = 'f1180000-0000-0000-0000-000000000015' AND lead_id = 'b1180000-0000-0000-0000-000000000001')
     <> e.entered_at + interval '2 days' THEN RAISE EXCEPTION 'TEST 2.2 FAILED (2 day delay)'; END IF;
  IF pg_temp.runs('13', '01') <> 0 OR pg_temp.runs('14', '01') <> 0 THEN RAISE EXCEPTION 'TEST 2.3 FAILED (disabled/archived queued)'; END IF;
END $$;

-- L2 created straight in B: the create events, not the enter one
INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id)
VALUES ('b1180000-0000-0000-0000-000000000002', 'L2', 'c1180000-0000-0000-0000-000000000001', 'd1180000-0000-0000-0000-00000000000b');
DO $$ BEGIN
  IF pg_temp.runs('12', '02') <> 1 OR pg_temp.runs('15', '02') <> 1 OR pg_temp.runs('11', '02') <> 0 THEN
    RAISE EXCEPTION 'TEST 2.2 FAILED (create events)'; END IF;
  IF (SELECT via FROM public.crm_lead_stage_entries WHERE lead_id = 'b1180000-0000-0000-0000-000000000002') <> 'create' THEN
    RAISE EXCEPTION 'TEST 2.2 FAILED (create entry)'; END IF;
END $$;

-- bulk: nothing queued
DO $$ BEGIN
  PERFORM set_config('fy.bulk', 'on', true);
  UPDATE public.crm_leads SET stage_id = 'd1180000-0000-0000-0000-00000000000b' WHERE id = 'b1180000-0000-0000-0000-000000000003';
END $$;
DO $$ BEGIN
  IF (SELECT via FROM public.crm_lead_stage_entries WHERE lead_id = 'b1180000-0000-0000-0000-000000000003' ORDER BY id DESC LIMIT 1) <> 'bulk'
     OR (SELECT count(*) FROM public.crm_trigger_runs WHERE lead_id = 'b1180000-0000-0000-0000-000000000003') <> 0 THEN
    RAISE EXCEPTION 'TEST 2.4 FAILED (bulk queued something)'; END IF;
END $$;

-- leaving B cancels the runs and closes the trigger's task, not the manual one
INSERT INTO public.crm_tasks (lead_id, kind, text, due_date, trigger_run_id)
SELECT 'b1180000-0000-0000-0000-000000000001', 'call', 'trigger task', now(), id FROM public.crm_trigger_runs
WHERE trigger_id = 'f1180000-0000-0000-0000-000000000011' AND lead_id = 'b1180000-0000-0000-0000-000000000001';
INSERT INTO public.crm_tasks (lead_id, kind, text, due_date) VALUES ('b1180000-0000-0000-0000-000000000001', 'call', 'manual task', now());
UPDATE public.crm_leads SET stage_id = 'd1180000-0000-0000-0000-00000000000a' WHERE id = 'b1180000-0000-0000-0000-000000000001';
DO $$ BEGIN
  IF pg_temp.runs('11', '01', 'cancelled') <> 1 OR (SELECT reason FROM public.crm_trigger_runs WHERE trigger_id = 'f1180000-0000-0000-0000-000000000011'
       AND lead_id = 'b1180000-0000-0000-0000-000000000001') <> 'Bosqichdan chiqdi' THEN RAISE EXCEPTION 'TEST 2.5 FAILED (run not cancelled)'; END IF;
  IF NOT (SELECT is_done FROM public.crm_tasks WHERE text = 'trigger task') OR (SELECT is_done FROM public.crm_tasks WHERE text = 'manual task') THEN
    RAISE EXCEPTION 'TEST 2.5 FAILED (tasks)'; END IF;
END $$;

-- back into B: fresh runs; switching the trigger off / archiving cancels them
UPDATE public.crm_leads SET stage_id = 'd1180000-0000-0000-0000-00000000000b' WHERE id = 'b1180000-0000-0000-0000-000000000001';
UPDATE public.crm_triggers SET enabled = false WHERE id = 'f1180000-0000-0000-0000-000000000011';
UPDATE public.crm_triggers SET archived_at = now() WHERE id = 'f1180000-0000-0000-0000-000000000016';
DO $$ BEGIN
  IF pg_temp.runs('11', '01') <> 2 OR pg_temp.runs('11', '01', 'pending') <> 0
     OR (SELECT count(*) FROM public.crm_trigger_runs WHERE trigger_id = 'f1180000-0000-0000-0000-000000000011' AND reason = 'Trigger o''chirildi') <> 1 THEN
    RAISE EXCEPTION 'TEST 2.6 FAILED (switch off)'; END IF;
  IF pg_temp.runs('16', '01', 'pending') <> 0 THEN RAISE EXCEPTION 'TEST 2.6 FAILED (archive)'; END IF;
  IF pg_temp.runs('15', '01', 'pending') <> 1 THEN RAISE EXCEPTION 'TEST 2.6 FAILED (other trigger untouched)'; END IF;
END $$;

-- the voronka switch off cancels everything pending; nothing is queued while off; back on = only new moves
UPDATE public.crm_triggers SET enabled = true WHERE id = 'f1180000-0000-0000-0000-000000000011';
UPDATE public.crm_pipelines SET triggers_enabled = false WHERE id = 'c1180000-0000-0000-0000-000000000001';
UPDATE public.crm_leads SET stage_id = 'd1180000-0000-0000-0000-00000000000b' WHERE id = 'b1180000-0000-0000-0000-000000000004';
DO $$ BEGIN
  IF (SELECT count(*) FROM public.crm_trigger_runs r JOIN public.crm_triggers t ON t.id = r.trigger_id
      WHERE t.pipeline_id = 'c1180000-0000-0000-0000-000000000001' AND r.status = 'pending') <> 0 THEN
    RAISE EXCEPTION 'TEST 2.7 FAILED (pending left after switch off)'; END IF;
  IF pg_temp.runs('12', '02') <> 1 OR (SELECT reason FROM public.crm_trigger_runs WHERE trigger_id = 'f1180000-0000-0000-0000-000000000012'
       AND lead_id = 'b1180000-0000-0000-0000-000000000002') <> 'Voronka triggerlari o''chirildi' THEN RAISE EXCEPTION 'TEST 2.7 FAILED (reason)'; END IF;
  IF (SELECT count(*) FROM public.crm_trigger_runs WHERE lead_id = 'b1180000-0000-0000-0000-000000000004') <> 0 THEN
    RAISE EXCEPTION 'TEST 2.7 FAILED (queued while off)'; END IF;
END $$;
UPDATE public.crm_pipelines SET triggers_enabled = true WHERE id = 'c1180000-0000-0000-0000-000000000001';
UPDATE public.crm_leads SET stage_id = 'd1180000-0000-0000-0000-00000000000a' WHERE id = 'b1180000-0000-0000-0000-000000000004';
UPDATE public.crm_leads SET stage_id = 'd1180000-0000-0000-0000-00000000000b' WHERE id = 'b1180000-0000-0000-0000-000000000004';
DO $$ BEGIN
  IF pg_temp.runs('11', '04', 'pending') <> 1 THEN RAISE EXCEPTION 'TEST 2.7 FAILED (back on: new move queued)'; END IF;
END $$;

-- legacy voronka (switch off): nothing
UPDATE public.crm_leads SET stage_id = 'd1180000-0000-0000-0000-0000000000b2' WHERE id = 'b1180000-0000-0000-0000-000000000006';
DO $$ BEGIN
  IF (SELECT count(*) FROM public.crm_trigger_runs WHERE lead_id = 'b1180000-0000-0000-0000-000000000006') <> 0 THEN
    RAISE EXCEPTION 'TEST 2.8 FAILED (legacy voronka queued)'; END IF;
END $$;

-- a move made by a trigger: no stage_set runs, the rest yes
INSERT INTO public.crm_triggers (id, pipeline_id, stage_id, name, event, action, enabled) VALUES
  ('f1180000-0000-0000-0000-000000000018', 'c1180000-0000-0000-0000-000000000001', 'd1180000-0000-0000-0000-00000000000b', 'move2', 'stage_enter', 'stage_set', true);
DO $$ BEGIN
  PERFORM set_config('fy.by_trigger', 'on', true);
  UPDATE public.crm_leads SET stage_id = 'd1180000-0000-0000-0000-00000000000b' WHERE id = 'b1180000-0000-0000-0000-000000000005';
END $$;
DO $$ BEGIN
  IF pg_temp.runs('18', '05') <> 0 OR pg_temp.runs('11', '05') <> 1 THEN RAISE EXCEPTION 'TEST 2.9 FAILED (loop guard)'; END IF;
  IF (SELECT via FROM public.crm_lead_stage_entries WHERE lead_id = 'b1180000-0000-0000-0000-000000000005' ORDER BY id DESC LIMIT 1) <> 'trigger' THEN
    RAISE EXCEPTION 'TEST 2.9 FAILED (via trigger)'; END IF;
END $$;

-- copy_crm_lead (the connector's copy_leads) fires nothing
INSERT INTO public.clients (id, full_name) VALUES ('0c118000-0000-0000-0000-000000000001', 'Mijoz118');
INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id, client_id)
VALUES ('b1180000-0000-0000-0000-000000000007', 'L7', 'c1180000-0000-0000-0000-000000000002', 'd1180000-0000-0000-0000-0000000000a2', '0c118000-0000-0000-0000-000000000001');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1180000-0000-0000-0000-000000000002', false);
SELECT public.copy_crm_lead('b1180000-0000-0000-0000-000000000007', 'c1180000-0000-0000-0000-000000000001', 'd1180000-0000-0000-0000-00000000000b');
RESET ROLE;
DO $$
DECLARE v uuid;
BEGIN
  SELECT id INTO v FROM public.crm_leads WHERE pipeline_id = 'c1180000-0000-0000-0000-000000000001' AND client_id = '0c118000-0000-0000-0000-000000000001';
  IF v IS NULL OR (SELECT via FROM public.crm_lead_stage_entries WHERE lead_id = v) <> 'bulk'
     OR (SELECT count(*) FROM public.crm_trigger_runs WHERE lead_id = v) <> 0 THEN RAISE EXCEPTION 'TEST 2.10 FAILED (copy queued)'; END IF;
END $$;
