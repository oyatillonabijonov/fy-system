-- Behavioural tests for migration 122 (payment / task / owner / repeat / time events, staff message). THROWAWAY DB only.
\set ON_ERROR_STOP on
\ir _helpers.sql
DO $staff$ BEGIN
  PERFORM pg_temp.make_staff('a1220000-0000-0000-0000-000000000001', 'bir122@fy.uz', 'Bir122', 'xodim');
  PERFORM pg_temp.make_staff('a1220000-0000-0000-0000-000000000002', 'ikki122@fy.uz', 'Ikki122', 'xodim');
END $staff$;
UPDATE public.profiles SET telegram_chat_id = 1221 WHERE id = 'a1220000-0000-0000-0000-000000000001';
INSERT INTO public.events (id, name, date, end_date) VALUES ('e1220000-0000-0000-0000-000000000001', 'E122', now() + interval '1 day', now() + interval '3 days');
INSERT INTO public.crm_pipelines (id, name, event_id) VALUES
  ('c1220000-0000-0000-0000-000000000001', 'P122', 'e1220000-0000-0000-0000-000000000001'), ('c1220000-0000-0000-0000-000000000002', 'Eski122', 'e1220000-0000-0000-0000-000000000001');
UPDATE public.crm_pipelines SET triggers_legacy = true, triggers_enabled = false WHERE id = 'c1220000-0000-0000-0000-000000000002';
INSERT INTO public.crm_stages (id, pipeline_id, name, sort_order, is_won) VALUES
  ('d1220000-0000-0000-0000-00000000000a', 'c1220000-0000-0000-0000-000000000001', 'A', 0, false), ('d1220000-0000-0000-0000-00000000000b', 'c1220000-0000-0000-0000-000000000001', 'B', 1, false),
  ('d1220000-0000-0000-0000-0000000000f0', 'c1220000-0000-0000-0000-000000000001', 'To''lov', 2, true), ('d1220000-0000-0000-0000-0000000000a2', 'c1220000-0000-0000-0000-000000000002', 'A', 0, false);
INSERT INTO public.clients (id, full_name, phone) VALUES
  ('0c122000-0000-0000-0000-000000000001', 'Bir', '+998901220001'), ('0c122000-0000-0000-0000-000000000002', 'Ikki', '+998901220002'), ('0c122000-0000-0000-0000-000000000003', 'Uch', '+998901220003');
INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id, client_id, responsible_user_id) VALUES
  ('b1220000-0000-0000-0000-000000000001', 'L1', 'c1220000-0000-0000-0000-000000000001', 'd1220000-0000-0000-0000-00000000000a', '0c122000-0000-0000-0000-000000000001', 'a1220000-0000-0000-0000-000000000001'),
  ('b1220000-0000-0000-0000-000000000002', 'L2', 'c1220000-0000-0000-0000-000000000001', 'd1220000-0000-0000-0000-00000000000b', '0c122000-0000-0000-0000-000000000002', NULL),
  ('b1220000-0000-0000-0000-000000000009', 'Eski', 'c1220000-0000-0000-0000-000000000002', 'd1220000-0000-0000-0000-0000000000a2', '0c122000-0000-0000-0000-000000000001', NULL);
INSERT INTO public.event_participants (id, event_id, contact_id, full_name, phone, price) VALUES
  ('9a122000-0000-0000-0000-000000000001', 'e1220000-0000-0000-0000-000000000001', '0c122000-0000-0000-0000-000000000001', 'Bir', '+998901220001', 100),
  ('9a122000-0000-0000-0000-000000000002', 'e1220000-0000-0000-0000-000000000001', '0c122000-0000-0000-0000-000000000002', 'Ikki', '+998901220002', 100),
  ('9a122000-0000-0000-0000-000000000003', 'e1220000-0000-0000-0000-000000000001', '0c122000-0000-0000-0000-000000000003', 'Uch', '+998901220003', 100);
-- one trigger per event, named after it
INSERT INTO public.crm_triggers (pipeline_id, stage_id, name, event, event_cfg, action, action_cfg, enabled) VALUES
  ('c1220000-0000-0000-0000-000000000001', NULL, 'partial', 'pay_partial', '{}', 'task_open', '{"text":"qolgani","kind":"other"}', true),
  ('c1220000-0000-0000-0000-000000000001', NULL, 'full', 'pay_full', '{}', 'stage_set', '{"stage_id":"d1220000-0000-0000-0000-0000000000f0"}', true),
  ('c1220000-0000-0000-0000-000000000001', 'd1220000-0000-0000-0000-00000000000b', 'fullB', 'pay_full', '{}', 'task_open', '{"text":"x","kind":"other"}', true),
  ('c1220000-0000-0000-0000-000000000001', NULL, 'overdue', 'task_overdue', '{}', 'notify_staff', '{"to":"owner","text":"Vazifa muddati o''tdi"}', true),
  ('c1220000-0000-0000-0000-000000000001', NULL, 'notasks', 'no_open_tasks', '{}', 'task_open', '{"text":"keyingi qadam","kind":"other"}', true),
  ('c1220000-0000-0000-0000-000000000001', 'd1220000-0000-0000-0000-00000000000a', 'owner', 'owner_changed', '{}', 'notify_staff', '{"to":"owner","text":"Sizga bitim"}', true),
  ('c1220000-0000-0000-0000-000000000001', 'd1220000-0000-0000-0000-00000000000a', 'ownerloop', 'owner_changed', '{}', 'owner_set', '{"mode":"user","users":["a1220000-0000-0000-0000-000000000001"]}', true),
  ('c1220000-0000-0000-0000-000000000001', 'd1220000-0000-0000-0000-00000000000a', 'repeat', 'repeat_request', '{}', 'notify_staff', '{"to":"users","users":["a1220000-0000-0000-0000-000000000002"],"text":"Qayta ariza"}', true);
UPDATE public.crm_triggers SET enabled_at = now() - interval '2 days' WHERE pipeline_id = 'c1220000-0000-0000-0000-000000000001';
UPDATE public.crm_pipelines SET triggers_on_at = now() - interval '2 days' WHERE id = 'c1220000-0000-0000-0000-000000000001';

CREATE FUNCTION pg_temp.n(p_name text, p_lead int DEFAULT NULL, p_status text DEFAULT NULL) RETURNS int LANGUAGE sql AS $f$
  SELECT count(*)::int FROM public.crm_trigger_runs r JOIN public.crm_triggers t ON t.id = r.trigger_id
  WHERE t.name = p_name AND (p_lead IS NULL OR r.lead_id = ('b1220000-0000-0000-0000-00000000000' || p_lead)::uuid) AND (p_status IS NULL OR r.status = p_status) $f$;
CREATE FUNCTION pg_temp.go(p_name text, p_lead int) RETURNS jsonb LANGUAGE plpgsql AS $f$
DECLARE v bigint;
BEGIN
  SELECT max(r.id) INTO v FROM public.crm_trigger_runs r JOIN public.crm_triggers t ON t.id = r.trigger_id WHERE t.name = p_name AND (p_lead IS NULL OR r.lead_id = ('b1220000-0000-0000-0000-00000000000' || p_lead)::uuid);
  UPDATE public.crm_trigger_runs SET status = 'running', attempts = 1, started_at = now() WHERE id = v;
  RETURN public.crm_trigger_execute(v);
END $f$;

-- 1. shape: only these events may live in "all open stages"; a broken time is refused
DO $$ DECLARE a boolean := false; b boolean := false; c boolean := false; BEGIN
  BEGIN INSERT INTO public.crm_triggers (pipeline_id, name, event, action) VALUES ('c1220000-0000-0000-0000-000000000001', 'x', 'stage_enter', 'sms'); EXCEPTION WHEN check_violation THEN a := true; END;
  BEGIN INSERT INTO public.crm_triggers (pipeline_id, name, event, event_cfg, action) VALUES ('c1220000-0000-0000-0000-000000000001', 'x', 'event_before', '{"days":"bir","at":"11:00"}', 'sms'); EXCEPTION WHEN check_violation THEN b := true; END;
  BEGIN INSERT INTO public.crm_triggers (pipeline_id, name, event, action) VALUES ('c1220000-0000-0000-0000-000000000001', 'x', 'owner_changed', 'sms'); EXCEPTION WHEN check_violation THEN c := true; END;
  IF NOT (a AND b AND c) THEN RAISE EXCEPTION 'TEST 1 FAILED (shape): % % %', a, b, c; END IF;
END $$;

-- 2. a partial payment: once per transaction, not for the legacy voronka; the re-check sees it was paid in full since
UPDATE public.event_participants SET paid = 40 WHERE id = '9a122000-0000-0000-0000-000000000001';
DO $$ BEGIN
  IF pg_temp.n('partial', 1) <> 1 OR pg_temp.n('partial', 9) <> 0 OR pg_temp.n('full') <> 0 THEN RAISE EXCEPTION 'TEST 2 FAILED (partial): % % %', pg_temp.n('partial', 1), pg_temp.n('partial', 9), pg_temp.n('full'); END IF;
END $$;
-- cashback then cash in one transaction: partial on the way, full at commit → only "full"
BEGIN;
UPDATE public.event_participants SET paid = 60 WHERE id = '9a122000-0000-0000-0000-000000000002';
UPDATE public.event_participants SET paid = 100 WHERE id = '9a122000-0000-0000-0000-000000000002';
COMMIT;
DO $$ BEGIN
  IF pg_temp.n('partial', 2) <> 0 OR pg_temp.n('full', 2) <> 1 OR pg_temp.n('fullB', 2) <> 1 THEN RAISE EXCEPTION 'TEST 2 FAILED (one transaction): % % %', pg_temp.n('partial', 2), pg_temp.n('full', 2), pg_temp.n('fullB', 2); END IF;
END $$;
UPDATE public.event_participants SET paid = 100 WHERE id = '9a122000-0000-0000-0000-000000000001';
DO $$ DECLARE x jsonb; BEGIN
  x := pg_temp.go('partial', 1);
  IF x->>'reason' IS DISTINCT FROM 'To''lov to''liq bo''lgan' THEN RAISE EXCEPTION 'TEST 2 FAILED (partial re-check): %', x; END IF;
END $$;
-- full → the bitim moves to "To'lov" from whatever stage; the all-stages run survived no cancel
DO $$ DECLARE x jsonb; BEGIN
  x := pg_temp.go('full', 1);
  IF x->>'status' IS DISTINCT FROM 'done' OR (SELECT stage_id FROM public.crm_leads WHERE id = 'b1220000-0000-0000-0000-000000000001') IS DISTINCT FROM 'd1220000-0000-0000-0000-0000000000f0'
  THEN RAISE EXCEPTION 'TEST 2 FAILED (full moves): %', x; END IF;
END $$;
-- a no-show (price drops to what was kept) is not "paid in full"
UPDATE public.event_participants SET paid = 50 WHERE id = '9a122000-0000-0000-0000-000000000003';
INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id, client_id) VALUES ('b1220000-0000-0000-0000-000000000003', 'L3', 'c1220000-0000-0000-0000-000000000001', 'd1220000-0000-0000-0000-00000000000a', '0c122000-0000-0000-0000-000000000003');
BEGIN;
UPDATE public.event_participants SET no_show_at = now() WHERE id = '9a122000-0000-0000-0000-000000000003';
UPDATE public.event_participants SET price = 50 WHERE id = '9a122000-0000-0000-0000-000000000003';
COMMIT;
DO $$ BEGIN IF pg_temp.n('full', 3) <> 0 THEN RAISE EXCEPTION 'TEST 2 FAILED (no-show)'; END IF; END $$;

-- 3. all-stages runs aren't cancelled by a move, but a closed bitim stops them
UPDATE public.crm_leads SET stage_id = 'd1220000-0000-0000-0000-00000000000a' WHERE id = 'b1220000-0000-0000-0000-000000000002';
DO $$ DECLARE x jsonb; BEGIN
  IF pg_temp.n('full', 2, 'pending') <> 1 OR pg_temp.n('fullB', 2, 'cancelled') <> 1 THEN RAISE EXCEPTION 'TEST 3 FAILED (move): % %', pg_temp.n('full', 2, 'pending'), pg_temp.n('fullB', 2, 'cancelled'); END IF;
  UPDATE public.crm_leads SET stage_id = 'd1220000-0000-0000-0000-0000000000f0' WHERE id = 'b1220000-0000-0000-0000-000000000002';
  x := pg_temp.go('full', 2);
  IF x->>'reason' IS DISTINCT FROM 'Bitim yopilgan' THEN RAISE EXCEPTION 'TEST 3 FAILED (closed): %', x; END IF;
  UPDATE public.crm_leads SET stage_id = 'd1220000-0000-0000-0000-00000000000a' WHERE id = 'b1220000-0000-0000-0000-000000000002';
END $$;

-- 4. the last open task closed → once; not when another is opened in the same transaction
INSERT INTO public.crm_tasks (id, lead_id, kind, text, due_date) VALUES ('7a122000-0000-0000-0000-000000000001', 'b1220000-0000-0000-0000-000000000003', 'call', 'a', now() - interval '1 hour');
BEGIN;
UPDATE public.crm_tasks SET is_done = true WHERE id = '7a122000-0000-0000-0000-000000000001';
INSERT INTO public.crm_tasks (id, lead_id, kind, text, due_date) VALUES ('7a122000-0000-0000-0000-000000000002', 'b1220000-0000-0000-0000-000000000003', 'call', 'b', now() - interval '1 hour');
COMMIT;
DO $$ BEGIN IF pg_temp.n('notasks', 3) <> 0 THEN RAISE EXCEPTION 'TEST 4 FAILED (a next task is there)'; END IF; END $$;

-- 5. overdue by the scan: once per task and deadline; the staff message goes to the owner's chat
SELECT public.crm_trigger_scan();
SELECT public.crm_trigger_scan();
DO $$ DECLARE x jsonb; BEGIN
  IF pg_temp.n('overdue', 3) <> 1 THEN RAISE EXCEPTION 'TEST 5 FAILED (overdue once): %', pg_temp.n('overdue', 3); END IF;
  x := pg_temp.go('overdue', 3);
  IF x->>'reason' IS DISTINCT FROM 'Bitimda mas''ul yo''q' THEN RAISE EXCEPTION 'TEST 5 FAILED (no owner): %', x; END IF;
END $$;
UPDATE public.crm_tasks SET due_date = now() - interval '30 minutes' WHERE id = '7a122000-0000-0000-0000-000000000002';
UPDATE public.crm_leads SET responsible_user_id = 'a1220000-0000-0000-0000-000000000001' WHERE id = 'b1220000-0000-0000-0000-000000000003';
SELECT public.crm_trigger_scan();
DO $$ DECLARE x jsonb; BEGIN
  IF pg_temp.n('overdue', 3) <> 2 THEN RAISE EXCEPTION 'TEST 5 FAILED (a moved deadline counts again)'; END IF;
  x := pg_temp.go('overdue', 3);
  IF x->>'status' IS DISTINCT FROM 'done' OR x->'result'->'chats' IS DISTINCT FROM '["1221"]'::jsonb OR x->'result'->>'text' IS DISTINCT FROM 'Vazifa muddati o''tdi' OR x->'result'->>'lead' IS DISTINCT FROM 'Uch'
  THEN RAISE EXCEPTION 'TEST 5 FAILED (staff message): %', x; END IF;
END $$;
UPDATE public.crm_tasks SET is_done = true WHERE id = '7a122000-0000-0000-0000-000000000002';
DO $$ BEGIN IF pg_temp.n('notasks', 3) <> 1 THEN RAISE EXCEPTION 'TEST 4 FAILED (none left): %', pg_temp.n('notasks', 3); END IF; END $$;

-- 6. owner changed (stage A only): a run each; an owner_set trigger's own change doesn't start owner_set again
DO $$ DECLARE x jsonb; BEGIN
  IF pg_temp.n('owner', 3) <> 1 OR pg_temp.n('ownerloop', 3) <> 1 THEN RAISE EXCEPTION 'TEST 6 FAILED (owner): % %', pg_temp.n('owner', 3), pg_temp.n('ownerloop', 3); END IF;
END $$;
UPDATE public.crm_leads SET responsible_user_id = 'a1220000-0000-0000-0000-000000000002' WHERE id = 'b1220000-0000-0000-0000-000000000003';
DO $$ DECLARE x jsonb; BEGIN
  x := pg_temp.go('ownerloop', 3);   -- sets the owner back to Bir
  IF x->>'status' IS DISTINCT FROM 'done' OR pg_temp.n('ownerloop', 3) <> 2 OR pg_temp.n('owner', 3) <> 3 THEN RAISE EXCEPTION 'TEST 6 FAILED (loop): % % %', x, pg_temp.n('ownerloop', 3), pg_temp.n('owner', 3); END IF;
END $$;

-- 7. a repeat request, not a first one; a colleague who never pressed Start is named in the reason
INSERT INTO public.crm_notes (lead_id, kind, text) VALUES ('b1220000-0000-0000-0000-000000000003', 'lead', 'Murojaat · Sayt');
INSERT INTO public.crm_notes (lead_id, kind, text) VALUES ('b1220000-0000-0000-0000-000000000003', 'lead', E'Qayta murojaat · Sayt\nsalom');
DO $$ DECLARE x jsonb; BEGIN
  IF pg_temp.n('repeat', 3) <> 1 THEN RAISE EXCEPTION 'TEST 7 FAILED (repeat): %', pg_temp.n('repeat', 3); END IF;
  x := pg_temp.go('repeat', 3);
  IF x->>'reason' IS DISTINCT FROM 'Botda Start bosilmagan: Ikki122' THEN RAISE EXCEPTION 'TEST 7 FAILED (no Start): %', x; END IF;
END $$;

-- 8. time events: before counts from the first day, after from the LAST one (3-day event); once; not for a time before it was switched on
INSERT INTO public.sms_templates (id, title, text, pattern, status, kind) VALUES ('71220000-0000-0000-0000-000000000001', 't', 'Eslatma', 'Eslatma', 'approved', 'reminder');
UPDATE public.events SET date = ((now() AT TIME ZONE 'Asia/Tashkent')::date + 1) AT TIME ZONE 'Asia/Tashkent', end_date = ((now() AT TIME ZONE 'Asia/Tashkent')::date - 4) AT TIME ZONE 'Asia/Tashkent' WHERE id = 'e1220000-0000-0000-0000-000000000001';
CREATE FUNCTION pg_temp.ago(p interval) RETURNS text LANGUAGE sql AS $f$ SELECT to_char((now() - p) AT TIME ZONE 'Asia/Tashkent', 'HH24:MI') $f$;
CREATE FUNCTION pg_temp.day_ago(p interval) RETURNS int LANGUAGE sql AS $f$ SELECT (now() AT TIME ZONE 'Asia/Tashkent')::date - ((now() - p) AT TIME ZONE 'Asia/Tashkent')::date $f$;
INSERT INTO public.crm_triggers (pipeline_id, stage_id, name, event, event_cfg, action, action_cfg, enabled) VALUES
  ('c1220000-0000-0000-0000-000000000001', NULL, 'before', 'event_before', jsonb_build_object('days', 1 + pg_temp.day_ago('10 min'), 'at', pg_temp.ago('10 min')), 'sms', '{"template_id":"71220000-0000-0000-0000-000000000001"}', true),
  ('c1220000-0000-0000-0000-000000000001', NULL, 'after', 'event_after', jsonb_build_object('days', 4 - pg_temp.day_ago('10 min'), 'at', pg_temp.ago('10 min'), 'audience', 'participants'), 'sms', '{"template_id":"71220000-0000-0000-0000-000000000001","important":true}', true),
  ('c1220000-0000-0000-0000-000000000001', 'd1220000-0000-0000-0000-00000000000a', 'exact', 'at_datetime', jsonb_build_object('at', to_char((now() - interval '10 min') AT TIME ZONE 'Asia/Tashkent', 'YYYY-MM-DD"T"HH24:MI')), 'task_open', '{"text":"x","kind":"other"}', true),
  ('c1220000-0000-0000-0000-000000000001', NULL, 'late', 'at_datetime', jsonb_build_object('at', to_char((now() - interval '13 hours') AT TIME ZONE 'Asia/Tashkent', 'YYYY-MM-DD"T"HH24:MI')), 'task_open', '{"text":"x","kind":"other"}', true),
  ('c1220000-0000-0000-0000-000000000001', NULL, 'badday', 'at_datetime', '{"at":"2026-02-31T10:00"}', 'task_open', '{"text":"x"}', true);
SELECT public.crm_trigger_scan();
DO $$ BEGIN IF pg_temp.n('before') + pg_temp.n('after') + pg_temp.n('exact') <> 0 THEN RAISE EXCEPTION 'TEST 8 FAILED (fired for a time before it was switched on)'; END IF; END $$;
UPDATE public.crm_triggers SET enabled_at = now() - interval '2 days' WHERE name IN ('before', 'after', 'exact', 'late', 'badday');
SELECT public.crm_trigger_scan();
SELECT public.crm_trigger_scan();
DO $$ DECLARE x jsonb; BEGIN
  -- open bitimlar: L3 (A) and L2 (A); L1 is won
  IF pg_temp.n('before') <> 2 OR pg_temp.n('exact') <> 2 OR pg_temp.n('late') <> 0 THEN RAISE EXCEPTION 'TEST 8 FAILED (leads): % % %', pg_temp.n('before'), pg_temp.n('exact'), pg_temp.n('late'); END IF;
  -- participants who paid and came: Bir, Ikki (Uch is a no-show)
  IF (SELECT string_agg(phone, ',' ORDER BY phone) FROM public.crm_trigger_runs r JOIN public.crm_triggers t ON t.id = r.trigger_id WHERE t.name = 'after') IS DISTINCT FROM '+998901220001,+998901220002'
  THEN RAISE EXCEPTION 'TEST 8 FAILED (participants)'; END IF;
  x := pg_temp.go('after', NULL);
  IF x->>'status' IS DISTINCT FROM 'done' OR x->'result'->>'phone' IS DISTINCT FROM '+998901220002' THEN RAISE EXCEPTION 'TEST 8 FAILED (participant SMS after the event): %', x; END IF;
END $$;

-- 9. a hook's own error never breaks the payment
ALTER TABLE public.crm_trigger_runs ADD CONSTRAINT boom CHECK (event_key NOT LIKE 'part:%') NOT VALID;
UPDATE public.event_participants SET paid = 10 WHERE id = '9a122000-0000-0000-0000-000000000002';
UPDATE public.event_participants SET paid = 20 WHERE id = '9a122000-0000-0000-0000-000000000002';
DO $$ BEGIN
  IF (SELECT paid FROM public.event_participants WHERE id = '9a122000-0000-0000-0000-000000000002') IS DISTINCT FROM 20 THEN RAISE EXCEPTION 'TEST 9 FAILED'; END IF;
  IF has_function_privilege('authenticated', 'public.crm_trigger_scan()', 'execute') THEN RAISE EXCEPTION 'TEST 9 FAILED (API roles can scan)'; END IF;
END $$;
