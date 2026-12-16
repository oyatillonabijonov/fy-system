-- Behavioural tests for migration 124 (advertising hours, kinds, the re-check before sending). THROWAWAY DB only.
\set ON_ERROR_STOP on
\ir _helpers.sql
DO $staff$ BEGIN
  PERFORM pg_temp.make_staff('a1240000-0000-0000-0000-000000000001', 'admin124@fy.uz', 'Admin124', 'admin');
  PERFORM pg_temp.make_staff('a1240000-0000-0000-0000-000000000002', 'sms124@fy.uz', 'Sms124', 'xodim');
END $staff$;
INSERT INTO public.user_permissions (user_id, module, can_view) VALUES
  ('a1240000-0000-0000-0000-000000000002', 'sms', true), ('a1240000-0000-0000-0000-000000000002', 'sotuv-crmn', true);

-- "14:05 on day N from today", Tashkent
CREATE FUNCTION pg_temp.at(p_day int, p_time text) RETURNS timestamptz LANGUAGE sql AS
  $$ SELECT ((now() AT TIME ZONE 'Asia/Tashkent')::date + p_day + p_time::time) AT TIME ZONE 'Asia/Tashkent' $$;
CREATE FUNCTION pg_temp.eq(p_name text, a timestamptz, b timestamptz) RETURNS void LANGUAGE plpgsql AS
  $$ BEGIN IF a IS DISTINCT FROM b THEN RAISE EXCEPTION '% FAILED: % o''rniga %', p_name, b, a; END IF; END $$;

-- 1. the hours: 08:59, 09:00, 17:59, 18:00, 20:00; a reminder at any of them
DO $$ DECLARE v text; BEGIN
  PERFORM pg_temp.eq('1 08:59', public.sms_next_send('promo', pg_temp.at(5, '08:59')), pg_temp.at(5, '09:00'));
  PERFORM pg_temp.eq('1 09:00', public.sms_next_send('promo', pg_temp.at(5, '09:00')), pg_temp.at(5, '09:00'));
  PERFORM pg_temp.eq('1 17:59', public.sms_next_send('promo', pg_temp.at(5, '17:59:59')), pg_temp.at(5, '17:59:59'));
  PERFORM pg_temp.eq('1 18:00', public.sms_next_send('promo', pg_temp.at(5, '18:00')), pg_temp.at(6, '09:00'));
  PERFORM pg_temp.eq('1 20:00', public.sms_next_send('promo', pg_temp.at(5, '20:00')), pg_temp.at(6, '09:00'));
  FOREACH v IN ARRAY ARRAY['08:59', '09:00', '17:59', '18:00', '20:00', '03:00'] LOOP
    PERFORM pg_temp.eq('1 eslatma ' || v, public.sms_next_send('reminder', pg_temp.at(5, v)), pg_temp.at(5, v));
  END LOOP;
END $$;

-- 2. kinds: a new text is advertising, a twin takes its twin's kind; only an admin changes it, Eskiz's state stays
INSERT INTO public.sms_templates (id, title, text, pattern, status, eskiz_id) VALUES
  ('71240000-0000-0000-0000-000000000001', 'a', 'Reklama bir', 'Reklama bir', 'approved', 912401),
  ('71240000-0000-0000-0000-000000000002', 'b', 'Reklama ikki', 'Reklama ikki', 'approved', 912402),
  ('71240000-0000-0000-0000-000000000003', 'c', 'To''lovingiz qabul qilindi', 'To''lovingiz qabul qilindi', 'approved', 912403);
GRANT USAGE ON SCHEMA public TO authenticated;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1240000-0000-0000-0000-000000000002', false);
DO $$ BEGIN
  IF (SELECT string_agg(DISTINCT kind, ',') FROM public.sms_templates WHERE id::text LIKE '7124%') IS DISTINCT FROM 'promo' THEN RAISE EXCEPTION 'TEST 2.1 FAILED (new text = Reklama)'; END IF;
  BEGIN PERFORM public.set_sms_template_kind('71240000-0000-0000-0000-000000000003', 'reminder'); RAISE EXCEPTION 'TEST 2.2 FAILED (not an admin)';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN UPDATE public.sms_templates SET kind = 'reminder' WHERE id = '71240000-0000-0000-0000-000000000003'; RAISE EXCEPTION 'TEST 2.2 FAILED (direct write)';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  IF has_function_privilege('authenticated', 'public.send_sms(text, text, uuid[])', 'execute') THEN RAISE EXCEPTION 'TEST 2.2 FAILED (083''s send_sms names its own kind)'; END IF;
END $$;
SELECT set_config('request.jwt.claim.sub', 'a1240000-0000-0000-0000-000000000001', false);
DO $$ DECLARE t public.sms_templates; BEGIN
  PERFORM public.set_sms_template_kind('71240000-0000-0000-0000-000000000003', 'reminder');
  SELECT * INTO t FROM public.sms_templates WHERE id = '71240000-0000-0000-0000-000000000003';
  IF t.kind <> 'reminder' OR t.status <> 'approved' OR t.eskiz_id IS DISTINCT FROM 912403 OR t.pattern IS NULL THEN RAISE EXCEPTION 'TEST 2.3 FAILED (kind only): %', to_jsonb(t); END IF;
END $$;
RESET ROLE;
INSERT INTO public.sms_templates (id, title, text, pattern, status, eskiz_id) VALUES ('71240000-0000-0000-0000-000000000004', 'c2', E'To''lovingiz  qabul\nqilindi', E'To''lovingiz  qabul\nqilindi', 'approved', 912404);
DO $$ BEGIN
  IF (SELECT kind FROM public.sms_templates WHERE id = '71240000-0000-0000-0000-000000000004') <> 'reminder' THEN RAISE EXCEPTION 'TEST 2.4 FAILED (twin)'; END IF;
END $$;
-- a draft an admin called a reminder, then rewritten by someone else, is advertising again
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1240000-0000-0000-0000-000000000001', false);
INSERT INTO public.sms_templates (id, title, text) VALUES ('71240000-0000-0000-0000-000000000005', 'd', 'Qoralama matn');
SELECT public.set_sms_template_kind('71240000-0000-0000-0000-000000000005', 'reminder');
SELECT set_config('request.jwt.claim.sub', 'a1240000-0000-0000-0000-000000000002', false);
UPDATE public.sms_templates SET title = 'd2' WHERE id = '71240000-0000-0000-0000-000000000005';
DO $$ BEGIN IF (SELECT kind FROM public.sms_templates WHERE id = '71240000-0000-0000-0000-000000000005') <> 'reminder' THEN RAISE EXCEPTION 'TEST 2.5 FAILED (a renamed one keeps it)'; END IF; END $$;
UPDATE public.sms_templates SET text = 'Katta chegirma' WHERE id = '71240000-0000-0000-0000-000000000005';
DO $$ BEGIN IF (SELECT kind FROM public.sms_templates WHERE id = '71240000-0000-0000-0000-000000000005') <> 'promo' THEN RAISE EXCEPTION 'TEST 2.5 FAILED (rewritten)'; END IF; END $$;

-- 3. a send by hand, "Keyinroq" at 20:00: advertising moves to the next 09:00, a reminder keeps its time
RESET ROLE;
INSERT INTO public.clients (id, full_name, phone) SELECT ('0c124000-0000-0000-0000-00000000000' || i)::uuid, 'M' || i, '+99890124000' || i FROM generate_series(1, 9) i;
SET ROLE authenticated;
DO $$ DECLARE x jsonb; BEGIN
  x := public.send_sms_template('71240000-0000-0000-0000-000000000001', '{}', ARRAY['0c124000-0000-0000-0000-000000000009']::uuid[], pg_temp.at(5, '20:00'));
  PERFORM pg_temp.eq('3 reklama', (SELECT send_at FROM public.sms_campaigns WHERE id = (x->>'campaign_id')::uuid), pg_temp.at(6, '09:00'));
  x := public.send_sms_template('71240000-0000-0000-0000-000000000003', '{}', ARRAY['0c124000-0000-0000-0000-000000000009']::uuid[], pg_temp.at(5, '20:00'));
  PERFORM pg_temp.eq('3 eslatma', (SELECT send_at FROM public.sms_campaigns WHERE id = (x->>'campaign_id')::uuid), pg_temp.at(5, '20:00'));
END $$;
RESET ROLE;

-- ── Triggers
INSERT INTO public.events (id, name, date) VALUES ('e1240000-0000-0000-0000-000000000001', 'T124', now() + interval '30 days');
INSERT INTO public.crm_pipelines (id, name, event_id) VALUES ('c1240000-0000-0000-0000-000000000001', 'P124', 'e1240000-0000-0000-0000-000000000001');
INSERT INTO public.crm_stages (id, pipeline_id, name, sort_order) VALUES
  ('d1240000-0000-0000-0000-0000000000a0', 'c1240000-0000-0000-0000-000000000001', 'A', 0),
  ('d1240000-0000-0000-0000-0000000000a1', 'c1240000-0000-0000-0000-000000000001', 'Reklama bir', 1),
  ('d1240000-0000-0000-0000-0000000000a2', 'c1240000-0000-0000-0000-000000000001', 'Reklama ikki', 2),
  ('d1240000-0000-0000-0000-0000000000a3', 'c1240000-0000-0000-0000-000000000001', 'Tolov', 3),
  ('d1240000-0000-0000-0000-0000000000a4', 'c1240000-0000-0000-0000-000000000001', 'Reklama muhim', 4);
INSERT INTO public.crm_triggers (id, pipeline_id, stage_id, name, event, action, action_cfg, enabled)
SELECT ('f1240000-0000-0000-0000-0000000000a' || n)::uuid, 'c1240000-0000-0000-0000-000000000001', ('d1240000-0000-0000-0000-0000000000a' || n)::uuid, 'T' || n, 'stage_enter', 'sms', cfg::jsonb, true
FROM (VALUES (1, '{"template_id":"71240000-0000-0000-0000-000000000001"}'), (2, '{"template_id":"71240000-0000-0000-0000-000000000002"}'),
             (3, '{"template_id":"71240000-0000-0000-0000-000000000003","important":true}'), (4, '{"template_id":"71240000-0000-0000-0000-000000000002","important":true}')) v(n, cfg);
INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id, client_id)
SELECT ('b1240000-0000-0000-0000-00000000000' || i)::uuid, 'L' || i, 'c1240000-0000-0000-0000-000000000001', 'd1240000-0000-0000-0000-0000000000a0', ('0c124000-0000-0000-0000-00000000000' || i)::uuid FROM generate_series(1, 8) i;

-- the bitim enters the stage, its run runs at p_at; returns the message (NULL = none)
CREATE FUNCTION pg_temp.go(p_lead int, p_stage int, p_at timestamptz) RETURNS bigint LANGUAGE plpgsql AS $f$
DECLARE v bigint; x jsonb;
BEGIN
  UPDATE public.crm_leads SET stage_id = ('d1240000-0000-0000-0000-0000000000a' || p_stage)::uuid WHERE id = ('b1240000-0000-0000-0000-00000000000' || p_lead)::uuid;
  IF p_stage = 0 THEN RETURN NULL; END IF;
  SELECT max(id) INTO v FROM public.crm_trigger_runs WHERE lead_id = ('b1240000-0000-0000-0000-00000000000' || p_lead)::uuid;
  UPDATE public.crm_trigger_runs SET status = 'running', attempts = 1, started_at = now() WHERE id = v;
  x := public.crm_trigger_execute(v, false, '{}', p_at);
  IF x->>'status' <> 'done' THEN RAISE NOTICE '%', x; END IF;
  RETURN (SELECT m.id FROM public.sms_messages m WHERE m.campaign_id = (x->'result'->>'campaign_id')::uuid);
END $f$;
CREATE FUNCTION pg_temp.due(p_msg bigint) RETURNS timestamptz LANGUAGE sql AS
  $f$ SELECT c.send_at FROM public.sms_messages m JOIN public.sms_campaigns c ON c.id = m.campaign_id WHERE m.id = p_msg $f$;

-- 4. a trigger's advertising SMS at each hour, "Muhim" included; the payment text at once; the worker's question agrees
DO $$ DECLARE m bigint; BEGIN
  m := pg_temp.go(1, 1, pg_temp.at(5, '08:59')); PERFORM pg_temp.eq('4 08:59', pg_temp.due(m), pg_temp.at(5, '09:00'));
  IF public.sms_take(m, pg_temp.at(5, '08:59:59')) OR NOT public.sms_take(m, pg_temp.at(5, '09:00')) THEN RAISE EXCEPTION 'TEST 4 FAILED (08:59 waits, 09:00 goes)'; END IF;
  m := pg_temp.go(2, 1, pg_temp.at(5, '09:00')); PERFORM pg_temp.eq('4 09:00', pg_temp.due(m), pg_temp.at(5, '09:00'));
  m := pg_temp.go(3, 1, pg_temp.at(5, '17:59')); PERFORM pg_temp.eq('4 17:59', pg_temp.due(m), pg_temp.at(5, '17:59'));
  -- queued at 17:59 but its turn came at 18:00: not tonight
  IF NOT public.sms_take(m, pg_temp.at(5, '17:59:30')) OR public.sms_take(m, pg_temp.at(5, '18:00')) OR NOT public.sms_take(m, pg_temp.at(6, '09:00')) THEN RAISE EXCEPTION 'TEST 4 FAILED (the batch ran past 18:00)'; END IF;
  m := pg_temp.go(4, 1, pg_temp.at(5, '18:00')); PERFORM pg_temp.eq('4 18:00', pg_temp.due(m), pg_temp.at(6, '09:00'));
  m := pg_temp.go(5, 4, pg_temp.at(5, '20:00')); PERFORM pg_temp.eq('4 20:00 muhim', pg_temp.due(m), pg_temp.at(6, '09:00'));
  IF NOT EXISTS (SELECT 1 FROM public.crm_notes WHERE lead_id = 'b1240000-0000-0000-0000-000000000005' AND kind = 'trigger'
                 AND text = 'Trigger «T4»: SMS navbatda, ' || to_char(pg_temp.at(6, '09:00') AT TIME ZONE 'Asia/Tashkent', 'DD.MM') || ' 09:00 da ketadi') THEN RAISE EXCEPTION 'TEST 4 FAILED (feed)'; END IF;
  m := pg_temp.go(6, 3, pg_temp.at(5, '20:00')); PERFORM pg_temp.eq('4 20:00 to''lov', pg_temp.due(m), pg_temp.at(5, '20:00'));
  IF NOT public.sms_take(m, pg_temp.at(5, '20:00')) THEN RAISE EXCEPTION 'TEST 4 FAILED (the payment text at night)'; END IF;
END $$;

-- 5. it waited for the morning: the bitim moved on → cancelled with the reason, the run and the feed say so
DO $$ DECLARE m bigint; r public.crm_trigger_runs; BEGIN
  SELECT id INTO m FROM public.sms_messages WHERE phone = '+998901240004';
  PERFORM pg_temp.go(4, 0, NULL);
  IF public.sms_take(m, pg_temp.at(6, '09:00')) THEN RAISE EXCEPTION 'TEST 5 FAILED (sent to a bitim that left)'; END IF;
  SELECT x.* INTO r FROM public.crm_trigger_runs x JOIN public.sms_campaigns c ON c.trigger_run_id = x.id JOIN public.sms_messages q ON q.campaign_id = c.id WHERE q.id = m;
  IF (SELECT status || ':' || error FROM public.sms_messages WHERE id = m) IS DISTINCT FROM 'cancelled:Bitim bosqichdan chiqqan' OR r.status <> 'skipped'
     OR NOT EXISTS (SELECT 1 FROM public.crm_notes WHERE lead_id = r.lead_id AND text = 'Trigger «T1»: SMS yuborilmadi — Bitim bosqichdan chiqqan') THEN RAISE EXCEPTION 'TEST 5 FAILED (traces): %', to_jsonb(r); END IF;
  -- one that went at once isn't asked again: the same tick's next trigger moves the bitim by design
  m := pg_temp.go(7, 1, pg_temp.at(5, '12:00'));
  PERFORM pg_temp.go(7, 0, NULL);
  IF NOT public.sms_take(m, pg_temp.at(5, '12:00:10')) THEN RAISE EXCEPTION 'TEST 5 FAILED (sent at once)'; END IF;
  -- …unless it is late (the worker was down, a retry)
  IF public.sms_take(m, pg_temp.at(5, '12:10')) THEN RAISE EXCEPTION 'TEST 5 FAILED (late)'; END IF;
END $$;

-- 6. left the stage in the evening and came back: the first one gives way, the second goes in the morning, once
DO $$ DECLARE a bigint; b bigint; BEGIN
  a := pg_temp.go(8, 1, pg_temp.at(5, '20:00'));
  PERFORM pg_temp.go(8, 0, NULL);
  b := pg_temp.go(8, 1, pg_temp.at(5, '20:30'));
  IF b IS NULL OR (SELECT status FROM public.sms_messages WHERE id = a) <> 'cancelled' THEN RAISE EXCEPTION 'TEST 6 FAILED: % %', a, b; END IF;
  PERFORM pg_temp.eq('6', pg_temp.due(b), pg_temp.at(6, '09:00'));
  IF NOT public.sms_take(b, pg_temp.at(6, '09:00')) THEN RAISE EXCEPTION 'TEST 6 FAILED (morning)'; END IF;
END $$;

-- 7. the daily limit: the second one that day isn't dropped — tomorrow 09:00, the third the day after; also the same text
-- from another bitim. A queued evening SMS takes tomorrow's place.
INSERT INTO public.clients (id, full_name, phone) VALUES ('0c124000-0000-0000-0000-000000000010', 'Kunlik', '+998901240010');
INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id, client_id)
SELECT ('b1240000-0000-0000-0000-00000000000' || i)::uuid, 'K' || i, 'c1240000-0000-0000-0000-000000000001', 'd1240000-0000-0000-0000-0000000000a0', '0c124000-0000-0000-0000-000000000010' FROM unnest(ARRAY['a', 'b', 'c', 'd']) i;
CREATE FUNCTION pg_temp.gok(p_lead text, p_stage int, p_at timestamptz) RETURNS bigint LANGUAGE plpgsql AS $f$
DECLARE v bigint; x jsonb;
BEGIN
  UPDATE public.crm_leads SET stage_id = ('d1240000-0000-0000-0000-0000000000a' || p_stage)::uuid WHERE id = ('b1240000-0000-0000-0000-00000000000' || p_lead)::uuid;
  SELECT max(id) INTO v FROM public.crm_trigger_runs WHERE lead_id = ('b1240000-0000-0000-0000-00000000000' || p_lead)::uuid;
  UPDATE public.crm_trigger_runs SET status = 'running', attempts = 1, started_at = now() WHERE id = v;
  x := public.crm_trigger_execute(v, false, '{}', p_at);
  IF x->>'status' <> 'done' THEN RAISE EXCEPTION 'TEST 7 FAILED (dropped): %', x; END IF;
  RETURN (SELECT m.id FROM public.sms_messages m WHERE m.campaign_id = (x->'result'->>'campaign_id')::uuid);
END $f$;
DO $$ DECLARE a bigint; b bigint; c bigint; d bigint; BEGIN
  a := pg_temp.gok('a', 1, pg_temp.at(5, '10:00')); PERFORM pg_temp.eq('7 birinchi', pg_temp.due(a), pg_temp.at(5, '10:00'));
  b := pg_temp.gok('b', 1, pg_temp.at(5, '14:00')); PERFORM pg_temp.eq('7 shu matn, boshqa bitim', pg_temp.due(b), pg_temp.at(6, '09:00'));
  c := pg_temp.gok('c', 2, pg_temp.at(5, '20:00')); PERFORM pg_temp.eq('7 uchinchi', pg_temp.due(c), pg_temp.at(7, '09:00'));
  -- the payment text is "muhim": no limit, at once
  d := pg_temp.gok('d', 3, pg_temp.at(5, '20:00')); PERFORM pg_temp.eq('7 to''lov', pg_temp.due(d), pg_temp.at(5, '20:00'));
  IF NOT public.sms_take(b, pg_temp.at(6, '09:00')) OR public.sms_take(c, pg_temp.at(6, '09:00')) OR NOT public.sms_take(c, pg_temp.at(7, '09:00')) THEN RAISE EXCEPTION 'TEST 7 FAILED (each on its own day)'; END IF;
END $$;

-- 8. switched off, or the bitim deleted, while the SMS waits: it doesn't go
DO $$ DECLARE b bigint; c bigint; BEGIN
  SELECT m.id INTO c FROM public.sms_messages m WHERE m.phone = '+998901240010' AND m.text = 'Reklama ikki';
  UPDATE public.crm_triggers SET enabled = false WHERE id = 'f1240000-0000-0000-0000-0000000000a2';
  IF public.sms_take(c, pg_temp.at(7, '09:00')) THEN RAISE EXCEPTION 'TEST 8 FAILED (sent, trigger off)'; END IF;
  IF (SELECT error FROM public.sms_messages WHERE id = c) IS DISTINCT FROM 'Trigger o''chiq' THEN RAISE EXCEPTION 'TEST 8 FAILED (trigger off)'; END IF;
  SELECT m.id INTO b FROM public.sms_messages m JOIN public.sms_campaigns s ON s.id = m.campaign_id WHERE m.phone = '+998901240010' AND s.send_at = pg_temp.at(6, '09:00');
  DELETE FROM public.crm_leads WHERE id = 'b1240000-0000-0000-0000-00000000000b';
  IF public.sms_take(b, pg_temp.at(6, '09:00')) THEN RAISE EXCEPTION 'TEST 8 FAILED (sent, bitim deleted)'; END IF;
  IF (SELECT status FROM public.sms_messages WHERE id = b) IS DISTINCT FROM 'cancelled' THEN RAISE EXCEPTION 'TEST 8 FAILED (bitim deleted)'; END IF;
END $$;

-- 9. the kind changed while an SMS waits: the rest follows the new kind
SELECT set_config('request.jwt.claim.sub', 'a1240000-0000-0000-0000-000000000001', false);
DO $$ DECLARE k text; v timestamptz; BEGIN
  PERFORM public.set_sms_template_kind('71240000-0000-0000-0000-000000000003', 'promo');
  SELECT kind, send_at INTO k, v FROM public.sms_campaigns WHERE template_id = '71240000-0000-0000-0000-000000000003' AND created_by IS NOT NULL;
  IF k <> 'promo' THEN RAISE EXCEPTION 'TEST 9 FAILED'; END IF;
  PERFORM pg_temp.eq('9', v, pg_temp.at(6, '09:00'));
  IF has_function_privilege('authenticated', 'public.sms_take(bigint, timestamptz)', 'execute') OR has_function_privilege('authenticated', 'public.crm_sms_recheck(bigint, timestamptz)', 'execute') THEN RAISE EXCEPTION 'TEST 9 FAILED (API roles)'; END IF;
END $$;

-- 10. a new voronka as the web makes it: "Qayta aloqa" asks for the call result by itself
INSERT INTO public.crm_pipelines (id, name) VALUES ('c1240000-0000-0000-0000-000000000002', 'Yangi124');
INSERT INTO public.crm_stages (pipeline_id, name, sort_order, is_won, is_lost) VALUES ('c1240000-0000-0000-0000-000000000002', 'Yangi lid', 0, false, false), ('c1240000-0000-0000-0000-000000000002', 'Qayta aloqa', 1, false, false);
DO $$ BEGIN
  IF (SELECT string_agg(name, ',') FROM public.crm_stages WHERE pipeline_id = 'c1240000-0000-0000-0000-000000000002' AND ask_call_result) IS DISTINCT FROM 'Qayta aloqa' THEN RAISE EXCEPTION 'TEST 10 FAILED'; END IF;
END $$;
SELECT '124: hamma testlar o''tdi ✓' AS natija;
