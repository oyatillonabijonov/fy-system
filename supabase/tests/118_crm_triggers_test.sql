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
INSERT INTO public.user_permissions (user_id, module, can_view, can_edit)
VALUES ('a1180000-0000-0000-0000-000000000002', 'sotuv-crmn', true, true);   -- can_edit: sees every bitim (126)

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
  IF e.via IS DISTINCT FROM 'user' OR e.stage_id IS DISTINCT FROM 'd1180000-0000-0000-0000-00000000000b' THEN RAISE EXCEPTION 'TEST 2.2 FAILED (entry): %', to_jsonb(e); END IF;
  SELECT * INTO r FROM public.crm_trigger_runs WHERE trigger_id = 'f1180000-0000-0000-0000-000000000011' AND lead_id = 'b1180000-0000-0000-0000-000000000001';
  IF r.status IS DISTINCT FROM 'pending' OR r.due_at IS DISTINCT FROM e.entered_at + interval '5 min' OR r.event_key IS DISTINCT FROM 'entry:' || e.id OR r.entry_id IS DISTINCT FROM e.id THEN
    RAISE EXCEPTION 'TEST 2.2 FAILED (run): %', to_jsonb(r); END IF;
  IF pg_temp.runs('12', '01') <> 0 OR pg_temp.runs('15', '01') <> 1 OR pg_temp.runs('16', '01') <> 1 THEN
    RAISE EXCEPTION 'TEST 2.2 FAILED (only enter events on a move)'; END IF;
  IF (SELECT due_at FROM public.crm_trigger_runs WHERE trigger_id = 'f1180000-0000-0000-0000-000000000015' AND lead_id = 'b1180000-0000-0000-0000-000000000001')
     IS DISTINCT FROM e.entered_at + interval '2 days' THEN RAISE EXCEPTION 'TEST 2.2 FAILED (2 day delay)'; END IF;
  IF pg_temp.runs('13', '01') <> 0 OR pg_temp.runs('14', '01') <> 0 THEN RAISE EXCEPTION 'TEST 2.3 FAILED (disabled/archived queued)'; END IF;
END $$;

-- L2 created straight in B: the create events, not the enter one
INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id)
VALUES ('b1180000-0000-0000-0000-000000000002', 'L2', 'c1180000-0000-0000-0000-000000000001', 'd1180000-0000-0000-0000-00000000000b');
DO $$ BEGIN
  IF pg_temp.runs('12', '02') <> 1 OR pg_temp.runs('15', '02') <> 1 OR pg_temp.runs('11', '02') <> 0 THEN
    RAISE EXCEPTION 'TEST 2.2 FAILED (create events)'; END IF;
  IF (SELECT via FROM public.crm_lead_stage_entries WHERE lead_id = 'b1180000-0000-0000-0000-000000000002') IS DISTINCT FROM 'create' THEN
    RAISE EXCEPTION 'TEST 2.2 FAILED (create entry)'; END IF;
END $$;

-- bulk: nothing queued
DO $$ BEGIN
  PERFORM set_config('fy.bulk', 'on', true);
  UPDATE public.crm_leads SET stage_id = 'd1180000-0000-0000-0000-00000000000b' WHERE id = 'b1180000-0000-0000-0000-000000000003';
END $$;
DO $$ BEGIN
  IF (SELECT via FROM public.crm_lead_stage_entries WHERE lead_id = 'b1180000-0000-0000-0000-000000000003' ORDER BY id DESC LIMIT 1) IS DISTINCT FROM 'bulk'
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
       AND lead_id = 'b1180000-0000-0000-0000-000000000001') IS DISTINCT FROM 'Bosqichdan chiqdi' THEN RAISE EXCEPTION 'TEST 2.5 FAILED (run not cancelled)'; END IF;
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
       AND lead_id = 'b1180000-0000-0000-0000-000000000002') IS DISTINCT FROM 'Voronka triggerlari o''chirildi' THEN RAISE EXCEPTION 'TEST 2.7 FAILED (reason)'; END IF;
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
  IF (SELECT via FROM public.crm_lead_stage_entries WHERE lead_id = 'b1180000-0000-0000-0000-000000000005' ORDER BY id DESC LIMIT 1) IS DISTINCT FROM 'trigger' THEN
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
  IF v IS NULL OR (SELECT via FROM public.crm_lead_stage_entries WHERE lead_id = v) IS DISTINCT FROM 'bulk'
     OR (SELECT count(*) FROM public.crm_trigger_runs WHERE lead_id = v) <> 0 THEN RAISE EXCEPTION 'TEST 2.10 FAILED (copy queued)'; END IF;
END $$;

-- ── Task 3: due maths, claim, execute (a fresh voronka Q; P's leftovers out of the way)
UPDATE public.crm_trigger_runs SET status = 'cancelled' WHERE status = 'pending';
DO $$ BEGIN
  IF public.crm_task_due('2026-12-19 17:00+05', '{"type":"next_workday","at":"11:00"}') IS DISTINCT FROM '2026-12-21 11:00+05'
  THEN RAISE EXCEPTION 'TEST 3.1 FAILED (next workday from Saturday): %', public.crm_task_due('2026-12-19 17:00+05', '{"type":"next_workday","at":"11:00"}'); END IF;
  IF public.crm_task_due('2026-12-15 17:30+05', '{"type":"work_hours","amount":1}') IS DISTINCT FROM '2026-12-16 09:30+05'
  THEN RAISE EXCEPTION 'TEST 3.1 FAILED (work hours over the evening)'; END IF;
  IF public.crm_task_due('2026-12-15 20:00+05', '{"type":"work_hours","amount":1}') IS DISTINCT FROM '2026-12-16 10:00+05'
  THEN RAISE EXCEPTION 'TEST 3.1 FAILED (work hours from the night)'; END IF;
  IF public.crm_task_due('2026-12-19 17:30+05', '{"type":"work_hours","amount":1}') IS DISTINCT FROM '2026-12-21 09:30+05'
  THEN RAISE EXCEPTION 'TEST 3.1 FAILED (work hours over Sunday)'; END IF;
  IF public.crm_task_due('2026-12-15 17:30+05', '{"type":"after","amount":2,"unit":"day"}') IS DISTINCT FROM '2026-12-17 17:30+05'
  THEN RAISE EXCEPTION 'TEST 3.1 FAILED (after 2 days)'; END IF;
END $$;

INSERT INTO public.crm_pipelines (id, name) VALUES ('c1180000-0000-0000-0000-000000000003', 'Q118');
INSERT INTO public.crm_stages (id, pipeline_id, name, sort_order, is_lost) VALUES
  ('d1180000-0000-0000-0000-0000000000a3', 'c1180000-0000-0000-0000-000000000003', 'QA', 0, false),
  ('d1180000-0000-0000-0000-0000000000b3', 'c1180000-0000-0000-0000-000000000003', 'QB task', 1, false),
  ('d1180000-0000-0000-0000-0000000000c3', 'c1180000-0000-0000-0000-000000000003', 'QC close all', 2, false),
  ('d1180000-0000-0000-0000-0000000000d3', 'c1180000-0000-0000-0000-000000000003', 'QD close trigger', 3, false),
  ('d1180000-0000-0000-0000-0000000000e3', 'c1180000-0000-0000-0000-000000000003', 'QE lost no reason', 4, false),
  ('d1180000-0000-0000-0000-0000000000f3', 'c1180000-0000-0000-0000-000000000003', 'QF lost reason', 5, false),
  ('d1180000-0000-0000-0000-000000000013', 'c1180000-0000-0000-0000-000000000003', 'QG owner', 6, false),
  ('d1180000-0000-0000-0000-000000000023', 'c1180000-0000-0000-0000-000000000003', 'QH future', 7, false),
  ('d1180000-0000-0000-0000-0000000000ff', 'c1180000-0000-0000-0000-000000000003', 'QLOST', 8, true);
INSERT INTO public.crm_triggers (id, pipeline_id, stage_id, name, event, action, action_cfg, enabled, delay_amount, delay_unit) VALUES
  ('f1180000-0000-0000-0000-000000000031', 'c1180000-0000-0000-0000-000000000003', 'd1180000-0000-0000-0000-0000000000b3', 'Qo''ng''iroq', 'stage_enter', 'task_open',
   '{"text":"Qo''ng''iroq qiling","kind":"call","due":{"type":"after","amount":30,"unit":"min"},"assignee":"owner"}', true, 0, 'min'),
  ('f1180000-0000-0000-0000-000000000032', 'c1180000-0000-0000-0000-000000000003', 'd1180000-0000-0000-0000-0000000000c3', 'Yop hammasi', 'stage_enter', 'tasks_close', '{"scope":"all"}', true, 0, 'min'),
  ('f1180000-0000-0000-0000-000000000033', 'c1180000-0000-0000-0000-000000000003', 'd1180000-0000-0000-0000-0000000000d3', 'Yop trigger', 'stage_enter', 'tasks_close', '{"scope":"trigger"}', true, 0, 'min'),
  ('f1180000-0000-0000-0000-000000000034', 'c1180000-0000-0000-0000-000000000003', 'd1180000-0000-0000-0000-0000000000e3', 'Yutqaz', 'stage_enter', 'stage_set', '{"stage_id":"d1180000-0000-0000-0000-0000000000ff"}', true, 0, 'min'),
  ('f1180000-0000-0000-0000-000000000035', 'c1180000-0000-0000-0000-000000000003', 'd1180000-0000-0000-0000-0000000000f3', 'Yutqaz sabab', 'stage_enter', 'stage_set',
   '{"stage_id":"d1180000-0000-0000-0000-0000000000ff","loss_reason":"Javob bermadi"}', true, 0, 'min'),
  ('f1180000-0000-0000-0000-000000000036', 'c1180000-0000-0000-0000-000000000003', 'd1180000-0000-0000-0000-000000000013', 'Navbat', 'stage_enter', 'owner_set',
   '{"mode":"round_robin","users":["a1180000-0000-0000-0000-000000000002","a1180000-0000-0000-0000-000000000004","a1180000-0000-0000-0000-000000000003"]}', true, 0, 'min'),
  ('f1180000-0000-0000-0000-000000000037', 'c1180000-0000-0000-0000-000000000003', 'd1180000-0000-0000-0000-000000000023', 'Ertaga', 'stage_enter', 'task_open', '{"text":"x"}', true, 1, 'day'),
  ('f1180000-0000-0000-0000-000000000038', 'c1180000-0000-0000-0000-000000000003', 'd1180000-0000-0000-0000-0000000000ff', 'Qaytar', 'stage_enter', 'stage_set', '{"stage_id":"d1180000-0000-0000-0000-0000000000a3"}', true, 0, 'min'),
  ('f1180000-0000-0000-0000-000000000039', 'c1180000-0000-0000-0000-000000000003', 'd1180000-0000-0000-0000-0000000000ff', 'Yopilganda', 'stage_enter', 'task_open', '{"text":"Keyin qo''ng''iroq","kind":"other"}', true, 0, 'min');
INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id, responsible_user_id)
SELECT ('b1180000-0000-0000-0000-0000000001' || lpad(i::text, 2, '0'))::uuid, 'Q' || i, 'c1180000-0000-0000-0000-000000000003',
       'd1180000-0000-0000-0000-0000000000a3', 'a1180000-0000-0000-0000-000000000002'
FROM generate_series(1, 12) i;

-- run a run the way the worker does (claimed → executed), without the claim's ordering
CREATE FUNCTION pg_temp.exec(p_run bigint) RETURNS jsonb LANGUAGE plpgsql AS $f$
BEGIN
  UPDATE public.crm_trigger_runs SET status = 'running', attempts = attempts + 1, started_at = now() WHERE id = p_run;
  RETURN public.crm_trigger_execute(p_run);
END $f$;
CREATE FUNCTION pg_temp.run_of(p_trigger text, p_lead text) RETURNS bigint LANGUAGE sql AS $f$
  SELECT max(id) FROM public.crm_trigger_runs WHERE trigger_id = ('f1180000-0000-0000-0000-0000000000' || p_trigger)::uuid
    AND lead_id = ('b1180000-0000-0000-0000-0000000001' || p_lead)::uuid $f$;
CREATE FUNCTION pg_temp.move(p_lead text, p_stage text) RETURNS void LANGUAGE sql AS $f$
  UPDATE public.crm_leads SET stage_id = ('d1180000-0000-0000-0000-0000000000' || p_stage)::uuid
  WHERE id = ('b1180000-0000-0000-0000-0000000001' || p_lead)::uuid $f$;

-- claim: only due pending runs, once
SELECT pg_temp.move('01', 'b3'), pg_temp.move('02', '23');
DO $$
DECLARE ids bigint[];
BEGIN
  SELECT array_agg(c) INTO ids FROM public.crm_trigger_claim(20) c;
  IF ids IS DISTINCT FROM ARRAY[pg_temp.run_of('31', '01')] THEN RAISE EXCEPTION 'TEST 3.2 FAILED (claim): %', ids; END IF;
  IF (SELECT status || attempts FROM public.crm_trigger_runs WHERE id = ids[1]) IS DISTINCT FROM 'running1' THEN RAISE EXCEPTION 'TEST 3.2 FAILED (marked)'; END IF;
  IF EXISTS (SELECT 1 FROM public.crm_trigger_claim(20)) THEN RAISE EXCEPTION 'TEST 3.2 FAILED (claimed twice)'; END IF;
  -- task_open: owner, due, mark, feed
  IF public.crm_trigger_execute(ids[1])->>'status' IS DISTINCT FROM 'done' THEN RAISE EXCEPTION 'TEST 3.4 FAILED (task_open status)'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.crm_tasks WHERE lead_id = 'b1180000-0000-0000-0000-000000000101' AND trigger_run_id = ids[1]
                 AND assignee_id = 'a1180000-0000-0000-0000-000000000002' AND kind = 'call' AND text = 'Qo''ng''iroq qiling'
                 AND due_date = now() + interval '30 min' AND NOT is_done) THEN RAISE EXCEPTION 'TEST 3.4 FAILED (task)'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.crm_notes WHERE lead_id = 'b1180000-0000-0000-0000-000000000101' AND kind = 'trigger'
                 AND text = 'Trigger «Qo''ng''iroq»: vazifa ochildi' AND meta->>'run_id' = ids[1]::text) THEN RAISE EXCEPTION 'TEST 3.4 FAILED (feed)'; END IF;
  IF public.crm_trigger_execute(ids[1])->>'status' IS DISTINCT FROM 'noop' THEN RAISE EXCEPTION 'TEST 3.2 FAILED (executed twice)'; END IF;
END $$;

-- an open call task already there: no second one
INSERT INTO public.crm_tasks (lead_id, kind, text, due_date) VALUES ('b1180000-0000-0000-0000-000000000103', 'call', 'qo''lda', now());
SELECT pg_temp.move('03', 'b3');
DO $$
DECLARE x jsonb;
BEGIN
  x := pg_temp.exec(pg_temp.run_of('31', '03'));   -- a separate statement: a query's subselects see its start snapshot
  IF x->>'status' IS DISTINCT FROM 'skipped' OR x->>'reason' IS DISTINCT FROM 'Ochiq qo''ng''iroq vazifasi bor'
     OR (SELECT count(*) FROM public.crm_tasks WHERE lead_id = 'b1180000-0000-0000-0000-000000000103') <> 1
  THEN RAISE EXCEPTION 'TEST 3.4 FAILED (duplicate call task): %', x; END IF;
END $$;

-- left and came back: the old run no longer fires, the new one does
SELECT pg_temp.move('04', 'b3');
CREATE TEMP TABLE old_run AS SELECT pg_temp.run_of('31', '04') AS id;
SELECT pg_temp.move('04', 'a3');
SELECT pg_temp.move('04', 'b3');
DO $$
DECLARE o bigint := (SELECT id FROM old_run); x jsonb;
BEGIN
  IF (SELECT status FROM public.crm_trigger_runs WHERE id = o) IS DISTINCT FROM 'cancelled' THEN RAISE EXCEPTION 'TEST 3.3 FAILED (old run not cancelled)'; END IF;
  x := pg_temp.exec(o);
  IF x->>'status' IS DISTINCT FROM 'skipped' OR x->>'reason' IS DISTINCT FROM 'Bitim bosqichdan chiqqan' THEN RAISE EXCEPTION 'TEST 3.3 FAILED (stale run executed): %', x; END IF;
  IF pg_temp.exec(pg_temp.run_of('31', '04'))->>'status' IS DISTINCT FROM 'done' THEN RAISE EXCEPTION 'TEST 3.3 FAILED (new run)'; END IF;
END $$;

-- tasks_close: all vs only the triggers' own
SELECT pg_temp.move('05', 'c3'), pg_temp.move('06', 'd3');
INSERT INTO public.crm_tasks (lead_id, kind, text, due_date, trigger_run_id) VALUES
  ('b1180000-0000-0000-0000-000000000105', 'call', 'tr', now(), pg_temp.run_of('32', '05')), ('b1180000-0000-0000-0000-000000000105', 'call', 'man', now(), NULL),
  ('b1180000-0000-0000-0000-000000000106', 'call', 'tr', now(), pg_temp.run_of('33', '06')), ('b1180000-0000-0000-0000-000000000106', 'call', 'man', now(), NULL);
DO $$
DECLARE x jsonb;
BEGIN
  x := pg_temp.exec(pg_temp.run_of('32', '05'));
  IF (x->'result'->>'closed')::int <> 2 OR EXISTS (SELECT 1 FROM public.crm_tasks WHERE lead_id = 'b1180000-0000-0000-0000-000000000105' AND NOT is_done)
  THEN RAISE EXCEPTION 'TEST 3.5 FAILED (close all)'; END IF;
  PERFORM pg_temp.exec(pg_temp.run_of('33', '06'));
  IF (SELECT string_agg(text, ',' ORDER BY text) FROM public.crm_tasks WHERE lead_id = 'b1180000-0000-0000-0000-000000000106' AND NOT is_done) IS DISTINCT FROM 'man'
  THEN RAISE EXCEPTION 'TEST 3.5 FAILED (close trigger only)'; END IF;
END $$;

-- stage_set: lost without a reason fails and changes nothing; with a reason it moves, and the lost stage's
-- stage_set trigger does not answer (no loop) while its task_open does
SELECT pg_temp.move('07', 'e3'), pg_temp.move('08', 'f3');
DO $$
DECLARE r jsonb;
BEGIN
  r := pg_temp.exec(pg_temp.run_of('34', '07'));
  IF r->>'status' IS DISTINCT FROM 'failed' OR r->>'reason' NOT LIKE '%Yutqazish sababini tanlang%' THEN RAISE EXCEPTION 'TEST 3.6 FAILED (no reason): %', r; END IF;
  IF (SELECT stage_id FROM public.crm_leads WHERE id = 'b1180000-0000-0000-0000-000000000107') IS DISTINCT FROM 'd1180000-0000-0000-0000-0000000000e3'
  THEN RAISE EXCEPTION 'TEST 3.6 FAILED (moved without a reason)'; END IF;
  IF pg_temp.exec(pg_temp.run_of('35', '08'))->>'status' IS DISTINCT FROM 'done' THEN RAISE EXCEPTION 'TEST 3.6 FAILED (with a reason)'; END IF;
  IF (SELECT stage_id::text || loss_reason FROM public.crm_leads WHERE id = 'b1180000-0000-0000-0000-000000000108') IS DISTINCT FROM 'd1180000-0000-0000-0000-0000000000ffJavob bermadi'
  THEN RAISE EXCEPTION 'TEST 3.6 FAILED (not moved)'; END IF;
  IF (SELECT via FROM public.crm_lead_stage_entries WHERE lead_id = 'b1180000-0000-0000-0000-000000000108' ORDER BY id DESC LIMIT 1) IS DISTINCT FROM 'trigger'
     OR pg_temp.run_of('38', '08') IS NOT NULL OR pg_temp.run_of('39', '08') IS NULL THEN RAISE EXCEPTION 'TEST 3.6 FAILED (loop guard)'; END IF;
  IF current_setting('fy.by_trigger', true) = 'on' THEN RAISE EXCEPTION 'TEST 3.6 FAILED (flag left on)'; END IF;
END $$;

-- a trigger switched off between claim and execution
SELECT pg_temp.move('09', 'b3');
UPDATE public.crm_trigger_runs SET status = 'running', attempts = 1, started_at = now() WHERE id = pg_temp.run_of('31', '09');
UPDATE public.crm_triggers SET enabled = false WHERE id = 'f1180000-0000-0000-0000-000000000031';
DO $$ BEGIN
  IF public.crm_trigger_execute(pg_temp.run_of('31', '09'))->>'reason' IS DISTINCT FROM 'Trigger o''chiq' THEN RAISE EXCEPTION 'TEST 3.7 FAILED (switched off)'; END IF;
END $$;

-- owner round robin, the inactive one skipped (each step its own transaction)
SELECT pg_temp.move('10', '13'), pg_temp.move('11', '13'), pg_temp.move('12', '13');
SELECT pg_temp.exec(pg_temp.run_of('36', '10'));
SELECT pg_temp.exec(pg_temp.run_of('36', '11'));
SELECT pg_temp.exec(pg_temp.run_of('36', '12'));
DO $$ BEGIN
  IF (SELECT string_agg(right(responsible_user_id::text, 1), '' ORDER BY name) FROM public.crm_leads
      WHERE id IN ('b1180000-0000-0000-0000-000000000110', 'b1180000-0000-0000-0000-000000000111', 'b1180000-0000-0000-0000-000000000112')) IS DISTINCT FROM '232'
  THEN RAISE EXCEPTION 'TEST 3.8 FAILED (round robin): %', (SELECT string_agg(right(responsible_user_id::text, 1), '' ORDER BY name) FROM public.crm_leads
      WHERE id IN ('b1180000-0000-0000-0000-000000000110', 'b1180000-0000-0000-0000-000000000111', 'b1180000-0000-0000-0000-000000000112')); END IF;
  IF has_function_privilege('authenticated', 'public.crm_trigger_execute(bigint, boolean, text[], timestamptz)', 'execute')   -- 124's signature
     OR has_function_privilege('authenticated', 'public.crm_trigger_claim(int)', 'execute') THEN RAISE EXCEPTION 'TEST 3.9 FAILED (API roles can run the worker functions)'; END IF;
  RAISE NOTICE '118: OK';
END $$;

-- ── Review fixes
-- editing a trigger (stage, action, cfg, delay) cancels its pending runs; a run already handed to a worker
-- whose trigger now points at another stage is skipped
UPDATE public.crm_triggers SET enabled = true WHERE id = 'f1180000-0000-0000-0000-000000000031';
SELECT pg_temp.move('01', 'a3'), pg_temp.move('01', 'b3');
UPDATE public.crm_triggers SET action_cfg = action_cfg || '{"text":"Yangi matn"}' WHERE id = 'f1180000-0000-0000-0000-000000000031';
DO $$ BEGIN
  IF (SELECT status || ':' || coalesce(reason, '') FROM public.crm_trigger_runs WHERE id = pg_temp.run_of('31', '01')) IS DISTINCT FROM 'cancelled:Trigger o''zgartirildi'
  THEN RAISE EXCEPTION 'TEST R.2 FAILED (edit cancels pending): %', (SELECT status || ':' || coalesce(reason, '') FROM public.crm_trigger_runs WHERE id = pg_temp.run_of('31', '01')); END IF;
END $$;
SELECT pg_temp.move('02', 'a3'), pg_temp.move('02', 'b3');
UPDATE public.crm_trigger_runs SET status = 'running', attempts = 1, started_at = now() WHERE id = pg_temp.run_of('31', '02');
UPDATE public.crm_triggers SET stage_id = 'd1180000-0000-0000-0000-0000000000c3' WHERE id = 'f1180000-0000-0000-0000-000000000031';
DO $$
DECLARE x jsonb;
BEGIN
  x := public.crm_trigger_execute(pg_temp.run_of('31', '02'));
  IF x->>'reason' IS DISTINCT FROM 'Trigger o''zgartirildi' THEN RAISE EXCEPTION 'TEST R.2 FAILED (moved trigger ran on the old stage): %', x; END IF;
END $$;
-- the migration sets the legacy flags without rewriting existing voronkalar (no UPDATE: updated_* untouched)
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.crm_pipelines WHERE name = 'Umumiy' AND (triggers_enabled OR NOT triggers_legacy))
  THEN RAISE EXCEPTION 'TEST R.3 FAILED (pre-existing voronka not legacy/off)'; END IF;
END $$;
