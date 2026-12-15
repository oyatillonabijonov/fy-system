-- Behavioural tests for migration 121 (the call-result dialog). THROWAWAY DB only.
\set ON_ERROR_STOP on
\ir _helpers.sql
DO $staff$ BEGIN
  PERFORM pg_temp.make_staff('a1210000-0000-0000-0000-000000000001', 'seller121@fy.uz', 'Seller121', 'xodim');
  PERFORM pg_temp.make_staff('a1210000-0000-0000-0000-000000000002', 'nobody121@fy.uz', 'Nobody121', 'xodim');
END $staff$;
INSERT INTO public.user_permissions (user_id, module, can_view) VALUES ('a1210000-0000-0000-0000-000000000001', 'sotuv-crmn', true);
INSERT INTO public.crm_pipelines (id, name) VALUES ('c1210000-0000-0000-0000-000000000001', 'P121'), ('c1210000-0000-0000-0000-000000000002', 'Eski121');
UPDATE public.crm_pipelines SET triggers_legacy = true, triggers_enabled = false WHERE id = 'c1210000-0000-0000-0000-000000000002';
INSERT INTO public.crm_stages (id, pipeline_id, name, sort_order) VALUES
  ('d1210000-0000-0000-0000-00000000000a', 'c1210000-0000-0000-0000-000000000001', 'Yangi lid', 0),
  ('d1210000-0000-0000-0000-00000000000b', 'c1210000-0000-0000-0000-000000000001', ' Qayta aloqa ', 1),
  ('d1210000-0000-0000-0000-0000000000b2', 'c1210000-0000-0000-0000-000000000002', 'Qayta aloqa', 1);
INSERT INTO public.crm_triggers (id, pipeline_id, stage_id, name, event, action, action_cfg, enabled, delay_amount, delay_unit) VALUES
  ('f1210000-0000-0000-0000-000000000001', 'c1210000-0000-0000-0000-000000000001', 'd1210000-0000-0000-0000-00000000000b', 'SMS', 'stage_enter', 'sms', '{}', true, 5, 'min'),
  ('f1210000-0000-0000-0000-000000000002', 'c1210000-0000-0000-0000-000000000001', 'd1210000-0000-0000-0000-00000000000b', 'Qayta qo''ng''iroq', 'stage_enter', 'task_open', '{"text":"Qayta qo''ng''iroq","kind":"call"}', true, 0, 'min'),
  ('f1210000-0000-0000-0000-000000000003', 'c1210000-0000-0000-0000-000000000001', 'd1210000-0000-0000-0000-00000000000b', 'Yaratilganda', 'stage_create', 'task_open', '{"text":"x","kind":"other"}', true, 0, 'min');
INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id, responsible_user_id)
SELECT ('b1210000-0000-0000-0000-00000000000' || i)::uuid, 'L' || i, 'c1210000-0000-0000-0000-000000000001', 'd1210000-0000-0000-0000-00000000000a', 'a1210000-0000-0000-0000-000000000001'
FROM generate_series(1, 6) i;
CREATE FUNCTION pg_temp.runs(p_lead int, p_status text) RETURNS int LANGUAGE sql AS $f$
  SELECT count(*)::int FROM public.crm_trigger_runs WHERE lead_id = ('b1210000-0000-0000-0000-00000000000' || p_lead)::uuid AND status = p_status $f$;
CREATE FUNCTION pg_temp.lead(i int) RETURNS uuid LANGUAGE sql AS $f$ SELECT ('b1210000-0000-0000-0000-00000000000' || i)::uuid $f$;
CREATE FUNCTION pg_temp.open_calls(p_lead int) RETURNS text LANGUAGE sql AS $f$
  SELECT string_agg(text || CASE WHEN trigger_run_id IS NULL THEN '' ELSE '*' END, ',' ORDER BY text) FROM public.crm_tasks
  WHERE lead_id = pg_temp.lead(p_lead) AND kind = 'call' AND NOT is_done $f$;
DO $$ BEGIN
  IF NOT (SELECT ask_call_result FROM public.crm_stages WHERE id = 'd1210000-0000-0000-0000-00000000000b')
     OR (SELECT ask_call_result FROM public.crm_stages WHERE id = 'd1210000-0000-0000-0000-00000000000a')
     OR (SELECT ask_call_result FROM public.crm_stages WHERE id = 'd1210000-0000-0000-0000-0000000000b2')
  THEN RAISE EXCEPTION 'TEST 1 FAILED (which stages ask by default)'; END IF;
END $$;

GRANT USAGE ON SCHEMA public TO authenticated;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1210000-0000-0000-0000-000000000001', false);

-- 2. a plain move (connector, API, trigger) into an asking stage queues nothing; an answer given later does
UPDATE public.crm_leads SET stage_id = 'd1210000-0000-0000-0000-00000000000b' WHERE id = 'b1210000-0000-0000-0000-000000000001';
DO $$ BEGIN
  IF pg_temp.runs(1, 'pending') <> 0 THEN RAISE EXCEPTION 'TEST 2 FAILED (queued without an answer)'; END IF;
  PERFORM public.record_call_result(pg_temp.lead(1), 'no_answer');
  IF pg_temp.runs(1, 'pending') <> 2 THEN RAISE EXCEPTION 'TEST 2 FAILED (answer queues the stage): %', pg_temp.runs(1, 'pending'); END IF;
END $$;

-- 3. dialog, no answer: one transaction — moved, via dialog, runs queued from now, feed row
SELECT public.move_lead_with_call_result(pg_temp.lead(2), 'd1210000-0000-0000-0000-00000000000b', 'no_answer');
DO $$
DECLARE e public.crm_lead_stage_entries;
BEGIN
  SELECT * INTO e FROM public.crm_lead_stage_entries WHERE lead_id = pg_temp.lead(2) ORDER BY id DESC LIMIT 1;
  IF e.via IS DISTINCT FROM 'dialog' OR (SELECT stage_id FROM public.crm_leads WHERE id = pg_temp.lead(2)) IS DISTINCT FROM 'd1210000-0000-0000-0000-00000000000b'
  THEN RAISE EXCEPTION 'TEST 3 FAILED (moved)'; END IF;
  IF pg_temp.runs(2, 'pending') <> 2 OR (SELECT max(due_at) FROM public.crm_trigger_runs WHERE lead_id = pg_temp.lead(2)) IS DISTINCT FROM e.entered_at + interval '5 min'
  THEN RAISE EXCEPTION 'TEST 3 FAILED (runs)'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.crm_notes WHERE lead_id = pg_temp.lead(2) AND kind = 'call_result' AND text = 'Telefonni ko''tarmadi' AND created_by = 'a1210000-0000-0000-0000-000000000001')
  THEN RAISE EXCEPTION 'TEST 3 FAILED (feed)'; END IF;
END $$;

-- 4. dialog, later: moved, no runs, a call task at the chosen time for the owner, the note in the feed; a past time refused and nothing moves
DO $$
DECLARE ok boolean := false;
BEGIN
  BEGIN PERFORM public.move_lead_with_call_result(pg_temp.lead(3), 'd1210000-0000-0000-0000-00000000000b', 'later', now() - interval '1 minute');
  EXCEPTION WHEN OTHERS THEN ok := SQLERRM LIKE '%Kelajakdagi vaqt%'; END;
  IF NOT ok OR (SELECT stage_id FROM public.crm_leads WHERE id = pg_temp.lead(3)) IS DISTINCT FROM 'd1210000-0000-0000-0000-00000000000a'
  THEN RAISE EXCEPTION 'TEST 4 FAILED (past time)'; END IF;
END $$;
SELECT public.move_lead_with_call_result(pg_temp.lead(3), 'd1210000-0000-0000-0000-00000000000b', 'later', now() + interval '3 hours', 'Sherigi bilan gaplashadi');
DO $$
DECLARE t public.crm_tasks;
BEGIN
  SELECT * INTO t FROM public.crm_tasks WHERE lead_id = pg_temp.lead(3) AND kind = 'call' AND NOT is_done;
  IF pg_temp.runs(3, 'pending') <> 0 OR t.due_date IS NULL OR abs(extract(epoch FROM t.due_date - now() - interval '3 hours')) > 60 OR t.assignee_id IS DISTINCT FROM 'a1210000-0000-0000-0000-000000000001' OR t.trigger_run_id IS NOT NULL
  THEN RAISE EXCEPTION 'TEST 4 FAILED (later): %', to_jsonb(t); END IF;
  IF NOT EXISTS (SELECT 1 FROM public.crm_notes WHERE lead_id = pg_temp.lead(3) AND kind = 'call_result' AND text LIKE 'Keyinroq dedi%Sherigi bilan gaplashadi') THEN RAISE EXCEPTION 'TEST 4 FAILED (note)'; END IF;
END $$;

-- 5. repeats: later → later moves the same task's time
SELECT public.record_call_result(pg_temp.lead(3), 'later', now() + interval '1 day');
DO $$ BEGIN
  IF (SELECT count(*) FROM public.crm_tasks WHERE lead_id = pg_temp.lead(3)) <> 1 OR abs(extract(epoch FROM (SELECT due_date FROM public.crm_tasks WHERE lead_id = pg_temp.lead(3)) - now() - interval '1 day')) > 60
  THEN RAISE EXCEPTION 'TEST 5 FAILED (later → later)'; END IF;
END $$;
-- later → no_answer: the stage's triggers start now; the "keyinroq" call was just made, its task closes
SELECT public.record_call_result(pg_temp.lead(3), 'no_answer');
DO $$ BEGIN
  IF pg_temp.runs(3, 'pending') <> 2 OR pg_temp.open_calls(3) IS NOT NULL THEN RAISE EXCEPTION 'TEST 5 FAILED (later → no_answer): % %', pg_temp.runs(3, 'pending'), pg_temp.open_calls(3); END IF;
END $$;
-- no_answer → no_answer: the queue goes on, nothing starts again
SELECT public.record_call_result(pg_temp.lead(3), 'no_answer');
DO $$ BEGIN IF pg_temp.runs(3, 'pending') <> 2 OR pg_temp.runs(3, 'cancelled') <> 0 THEN RAISE EXCEPTION 'TEST 5 FAILED (no_answer twice)'; END IF; END $$;
RESET ROLE;
-- the trigger's call task opens; then no_answer → later cancels the SMS and that task, opens a new one
DO $$ DECLARE v bigint; BEGIN
  SELECT id INTO v FROM public.crm_trigger_runs WHERE lead_id = pg_temp.lead(3) AND trigger_id = 'f1210000-0000-0000-0000-000000000002' AND status = 'pending';
  UPDATE public.crm_trigger_runs SET status = 'running', attempts = 1, started_at = now() WHERE id = v;
  IF public.crm_trigger_execute(v)->>'status' IS DISTINCT FROM 'done' OR pg_temp.open_calls(3) IS DISTINCT FROM 'Qayta qo''ng''iroq*' THEN RAISE EXCEPTION 'TEST 5 FAILED (trigger task): %', pg_temp.open_calls(3); END IF;
END $$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1210000-0000-0000-0000-000000000001', false);
SELECT public.record_call_result(pg_temp.lead(3), 'later', now() + interval '2 hours');
DO $$ BEGIN
  IF pg_temp.runs(3, 'pending') <> 0 OR pg_temp.open_calls(3) LIKE '%*%' OR pg_temp.open_calls(3) IS NULL THEN RAISE EXCEPTION 'TEST 5 FAILED (no_answer → later): % %', pg_temp.runs(3, 'pending'), pg_temp.open_calls(3); END IF;
END $$;
-- …and back to no_answer queues once more (same entry, a new answer)
SELECT public.record_call_result(pg_temp.lead(3), 'no_answer');
DO $$ BEGIN IF pg_temp.runs(3, 'pending') <> 2 THEN RAISE EXCEPTION 'TEST 5 FAILED (third round)'; END IF; END $$;

-- 6. created straight in the asking stage: its create trigger runs without an answer
INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id) VALUES ('b1210000-0000-0000-0000-000000000007', 'L7', 'c1210000-0000-0000-0000-000000000001', 'd1210000-0000-0000-0000-00000000000b');
DO $$ BEGIN IF pg_temp.runs(7, 'pending') <> 1 THEN RAISE EXCEPTION 'TEST 6 FAILED (create trigger)'; END IF; END $$;
RESET ROLE;

-- 7. the worker's re-check: a run already handed out when "keyinroq" was saved doesn't act
DO $$ DECLARE v bigint; x jsonb; BEGIN
  SELECT id INTO v FROM public.crm_trigger_runs WHERE lead_id = pg_temp.lead(1) AND trigger_id = 'f1210000-0000-0000-0000-000000000002' AND status = 'pending';
  UPDATE public.crm_trigger_runs SET status = 'running', attempts = 1, started_at = now() WHERE id = v;
  PERFORM set_config('request.jwt.claim.sub', 'a1210000-0000-0000-0000-000000000001', true);
  PERFORM public.record_call_result(pg_temp.lead(1), 'later', now() + interval '1 hour');
  x := public.crm_trigger_execute(v);
  IF x->>'reason' IS DISTINCT FROM 'Mijoz keyinroq dedi' THEN RAISE EXCEPTION 'TEST 7 FAILED (re-check): %', x; END IF;
END $$;

-- 8. apply to current bitimlar: only those whose latest answer is no_answer (L2 already has its runs; L4 no answer; L5 no_answer before the trigger)
UPDATE public.crm_leads SET stage_id = 'd1210000-0000-0000-0000-00000000000b' WHERE id IN (pg_temp.lead(4), pg_temp.lead(5));
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1210000-0000-0000-0000-000000000001', false);
SELECT public.record_call_result(pg_temp.lead(5), 'no_answer');
INSERT INTO public.crm_triggers (id, pipeline_id, stage_id, name, event, action, action_cfg, enabled) VALUES
  ('f1210000-0000-0000-0000-000000000009', 'c1210000-0000-0000-0000-000000000001', 'd1210000-0000-0000-0000-00000000000b', 'Yangi', 'stage_enter', 'task_open', '{"text":"y","kind":"other"}', true);
DO $$ DECLARE x jsonb; BEGIN
  x := public.crm_trigger_apply_existing('f1210000-0000-0000-0000-000000000009', true);
  -- L2, L3, L5 answered no_answer last; L1 later; L4, L7 no answer
  IF x->>'leads' IS DISTINCT FROM '3' THEN RAISE EXCEPTION 'TEST 8 FAILED (apply): %', x; END IF;
  x := public.crm_trigger_apply_existing('f1210000-0000-0000-0000-000000000009', true);
  IF x->>'leads' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'TEST 8 FAILED (apply twice): %', x; END IF;
END $$;

-- 9. outsiders and stages that don't ask
SELECT set_config('request.jwt.claim.sub', 'a1210000-0000-0000-0000-000000000002', false);
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM public.move_lead_with_call_result(pg_temp.lead(6), 'd1210000-0000-0000-0000-00000000000b', 'no_answer'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'TEST 9 FAILED (outsider)'; END IF;
END $$;
SELECT set_config('request.jwt.claim.sub', 'a1210000-0000-0000-0000-000000000001', false);
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM public.record_call_result(pg_temp.lead(6), 'no_answer'); EXCEPTION WHEN check_violation THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'TEST 9 FAILED (a stage that does not ask)'; END IF;
END $$;
RESET ROLE;

-- ── Review fixes
-- I-1: a bitim created in the stage already got its "o'tganda yoki yaratilganda" trigger: the first answer doesn't repeat it
INSERT INTO public.crm_triggers (id, pipeline_id, stage_id, name, event, action, action_cfg, enabled) VALUES
  ('f1210000-0000-0000-0000-000000000011', 'c1210000-0000-0000-0000-000000000001', 'd1210000-0000-0000-0000-00000000000b', 'Ikkalasida', 'stage_enter_or_create', 'task_open', '{"text":"uchrashuv","kind":"meeting"}', true);
INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id) VALUES ('b1210000-0000-0000-0000-000000000008', 'L8', 'c1210000-0000-0000-0000-000000000001', 'd1210000-0000-0000-0000-00000000000b');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1210000-0000-0000-0000-000000000001', false);
SELECT public.record_call_result(pg_temp.lead(8), 'no_answer');
DO $$ BEGIN
  IF (SELECT count(*) FROM public.crm_trigger_runs WHERE lead_id = pg_temp.lead(8) AND trigger_id = 'f1210000-0000-0000-0000-000000000011') <> 1 THEN RAISE EXCEPTION 'TEST R.1 FAILED (queued twice for one entry)'; END IF;
  IF (SELECT count(*) FROM public.crm_trigger_runs WHERE lead_id = pg_temp.lead(8) AND trigger_id = 'f1210000-0000-0000-0000-000000000001') <> 1 THEN RAISE EXCEPTION 'TEST R.1 FAILED (the enter trigger must still start)'; END IF;
END $$;
-- I-3: applying later counts the delay from the first unanswered call, not from entering the stage
RESET ROLE;
UPDATE public.crm_lead_stage_entries SET entered_at = now() - interval '3 days' WHERE lead_id = pg_temp.lead(8);
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1210000-0000-0000-0000-000000000001', false);
INSERT INTO public.crm_triggers (id, pipeline_id, stage_id, name, event, action, action_cfg, enabled, delay_amount, delay_unit) VALUES
  ('f1210000-0000-0000-0000-000000000012', 'c1210000-0000-0000-0000-000000000001', 'd1210000-0000-0000-0000-00000000000b', '2 kun', 'stage_enter', 'task_open', '{"text":"z","kind":"other"}', true, 2, 'day');
SELECT public.crm_trigger_apply_existing('f1210000-0000-0000-0000-000000000012', true);
DO $$ DECLARE v timestamptz; BEGIN
  SELECT due_at INTO v FROM public.crm_trigger_runs WHERE lead_id = pg_temp.lead(8) AND trigger_id = 'f1210000-0000-0000-0000-000000000012';
  IF v IS NULL OR v < now() + interval '1 day 23 hours' THEN RAISE EXCEPTION 'TEST R.3 FAILED (due from the entry, not the answer): %', v; END IF;
END $$;
RESET ROLE;
-- I-2: renaming a stage to "Qayta aloqa" in a new voronka turns the question on once; switched off by hand it stays off
UPDATE public.crm_stages SET name = 'qayta aloqa' WHERE id = 'd1210000-0000-0000-0000-00000000000a';
DO $$ BEGIN IF NOT (SELECT ask_call_result FROM public.crm_stages WHERE id = 'd1210000-0000-0000-0000-00000000000a') THEN RAISE EXCEPTION 'TEST R.2 FAILED (renamed)'; END IF; END $$;
UPDATE public.crm_stages SET ask_call_result = false WHERE id = 'd1210000-0000-0000-0000-00000000000a';
UPDATE public.crm_stages SET name = 'Qayta aloqa', color = '#fff' WHERE id = 'd1210000-0000-0000-0000-00000000000a';
UPDATE public.crm_stages SET name = 'Qayta  aloqa2' WHERE id = 'd1210000-0000-0000-0000-0000000000b2';
UPDATE public.crm_stages SET name = 'Qayta aloqa' WHERE id = 'd1210000-0000-0000-0000-0000000000b2';
DO $$ BEGIN
  IF (SELECT ask_call_result FROM public.crm_stages WHERE id = 'd1210000-0000-0000-0000-00000000000a') THEN RAISE EXCEPTION 'TEST R.2 FAILED (switched off by hand came back)'; END IF;
  IF (SELECT ask_call_result FROM public.crm_stages WHERE id = 'd1210000-0000-0000-0000-0000000000b2') THEN RAISE EXCEPTION 'TEST R.2 FAILED (legacy voronka)'; END IF;
END $$;
