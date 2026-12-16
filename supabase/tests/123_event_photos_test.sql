-- Behavioural tests for migration 123 (event photos link). THROWAWAY DB only.
\set ON_ERROR_STOP on
\ir _helpers.sql
DO $staff$ BEGIN
  PERFORM pg_temp.make_staff('a1230000-0000-0000-0000-000000000001', 'tadbir123@fy.uz', 'Tadbirchi', 'xodim');
  PERFORM pg_temp.make_staff('a1230000-0000-0000-0000-000000000002', 'admin123@fy.uz', 'Admin123', 'admin');
  PERFORM pg_temp.make_staff('a1230000-0000-0000-0000-000000000003', 'nobody123@fy.uz', 'Nobody123', 'xodim');
END $staff$;
UPDATE public.profiles SET telegram_chat_id = 1231 WHERE id = 'a1230000-0000-0000-0000-000000000001';
UPDATE public.profiles SET telegram_chat_id = 1232 WHERE id = 'a1230000-0000-0000-0000-000000000002';
INSERT INTO public.user_permissions (user_id, module, can_view) VALUES ('a1230000-0000-0000-0000-000000000001', 'tadbirlar', true);

-- 1. codes: initials + number; taken → -2; nothing usable → ev
INSERT INTO public.events (id, name, date, end_date, manager_id) VALUES
  ('e1230000-0000-0000-0000-000000000001', 'Biznes nonushta 913', now() - interval '6 days', ((now() AT TIME ZONE 'Asia/Tashkent')::date - 4) AT TIME ZONE 'Asia/Tashkent', 'a1230000-0000-0000-0000-000000000001'),
  ('e1230000-0000-0000-0000-000000000002', 'Biznes Nonushta #913', now(), NULL, NULL), ('e1230000-0000-0000-0000-000000000003', 'Кайдзен', now(), NULL, NULL);
DO $$ BEGIN
  IF (SELECT string_agg(code, ',' ORDER BY event_id) FROM public.event_photos WHERE event_id::text LIKE 'e1230000%') IS DISTINCT FROM 'bn913,bn913-2,ev' THEN
    RAISE EXCEPTION 'TEST 1 FAILED (codes): %', (SELECT string_agg(code, ',' ORDER BY event_id) FROM public.event_photos WHERE event_id::text LIKE 'e1230000%'); END IF;
END $$;

INSERT INTO public.crm_pipelines (id, name, event_id) VALUES ('c1230000-0000-0000-0000-000000000001', 'P123', 'e1230000-0000-0000-0000-000000000001');
INSERT INTO public.sms_templates (id, title, text, pattern, status, kind) VALUES
  ('71230000-0000-0000-0000-000000000001', 'ok', 'x', 'Rasmlar: https://api.fikryetakchilari.uz/r/bn913', 'approved', 'reminder'),
  ('71230000-0000-0000-0000-000000000002', 'boshqa', 'x', 'Rasmlar: https://api.fikryetakchilari.uz/r/bn9134', 'approved', 'reminder');
INSERT INTO public.clients (id, full_name, phone) VALUES ('0c123000-0000-0000-0000-000000000001', 'Bir', '+998901230001'), ('0c123000-0000-0000-0000-000000000002', 'Ikki', '+998901230002');
INSERT INTO public.event_participants (event_id, contact_id, full_name, phone, price, paid) VALUES
  ('e1230000-0000-0000-0000-000000000001', '0c123000-0000-0000-0000-000000000001', 'Bir', '+998901230001', 100, 0), ('e1230000-0000-0000-0000-000000000001', NULL, 'Bir mehmoni', '+998901230001', 100, 0),
  ('e1230000-0000-0000-0000-000000000001', '0c123000-0000-0000-0000-000000000002', 'Ikki', '+998901230002', 100, 0);
UPDATE public.event_participants SET paid = 40 WHERE event_id = 'e1230000-0000-0000-0000-000000000001' AND phone = '+998901230001';

-- 2. a photo trigger is switched on only with a text that holds THIS event's link
INSERT INTO public.crm_triggers (id, pipeline_id, name, event, event_cfg, action, action_cfg) VALUES
  ('f1230000-0000-0000-0000-000000000001', 'c1230000-0000-0000-0000-000000000001', 'Suratlar', 'event_after',
   jsonb_build_object('days', 4, 'at', to_char((now() - interval '5 min') AT TIME ZONE 'Asia/Tashkent', 'HH24:MI'), 'audience', 'participants', 'photos', true), 'sms', '{"template_id":"71230000-0000-0000-0000-000000000002","important":true}');
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN UPDATE public.crm_triggers SET enabled = true WHERE id = 'f1230000-0000-0000-0000-000000000001'; EXCEPTION WHEN check_violation THEN ok := SQLERRM LIKE '%/r/bn913%'; END;
  IF NOT ok THEN RAISE EXCEPTION 'TEST 2 FAILED (another event''s link accepted)'; END IF;
END $$;
UPDATE public.crm_triggers SET action_cfg = '{"template_id":"71230000-0000-0000-0000-000000000001","important":true}' WHERE id = 'f1230000-0000-0000-0000-000000000001';
UPDATE public.crm_triggers SET enabled = true WHERE id = 'f1230000-0000-0000-0000-000000000001';
-- keep the slot on the same Tashkent day whatever the clock (the slot is 5 minutes ago)
DO $$ BEGIN IF ((now() - interval '5 min') AT TIME ZONE 'Asia/Tashkent')::date <> (now() AT TIME ZONE 'Asia/Tashkent')::date THEN
  UPDATE public.events SET end_date = end_date - interval '1 day' WHERE id = 'e1230000-0000-0000-0000-000000000001'; END IF; END $$;

-- 3. switched on just now: today's slot is in the past, nothing yet
DO $$ BEGIN IF public.crm_photos_scan() <> '[]'::jsonb OR (SELECT count(*) FROM public.crm_trigger_runs) <> 0 THEN RAISE EXCEPTION 'TEST 3 FAILED (fired for a slot before it was on)'; END IF; END $$;
UPDATE public.crm_triggers SET enabled_at = now() - interval '20 days' WHERE id = 'f1230000-0000-0000-0000-000000000001';
UPDATE public.crm_pipelines SET triggers_on_at = now() - interval '20 days' WHERE id = 'c1230000-0000-0000-0000-000000000001';

-- 4. no link: one task for the responsible person, one message (them + admins), a history line; nothing sent
DO $$ DECLARE x jsonb; BEGIN
  x := public.crm_photos_scan();
  IF jsonb_array_length(x) <> 1 OR NOT (x->0->'chats') @> '["1231","1232"]'::jsonb OR x->0->>'text' NOT LIKE '%Biznes nonushta 913%' THEN RAISE EXCEPTION 'TEST 4 FAILED (notice): %', x; END IF;
  IF public.crm_photos_scan() <> '[]'::jsonb THEN RAISE EXCEPTION 'TEST 4 FAILED (notice twice)'; END IF;
  IF (SELECT count(*) FROM public.tasks WHERE external_id = 'photos:e1230000-0000-0000-0000-000000000001' AND assignee_id = 'a1230000-0000-0000-0000-000000000001') <> 1 THEN RAISE EXCEPTION 'TEST 4 FAILED (task)'; END IF;
  IF (SELECT string_agg(status || ':' || reason, ',') FROM public.crm_trigger_runs) IS DISTINCT FROM 'skipped:Rasmlar havolasi hali qo''yilmagan — kutilmoqda' THEN RAISE EXCEPTION 'TEST 4 FAILED (history)'; END IF;
END $$;

-- 5. rights and the link
GRANT USAGE ON SCHEMA public TO authenticated;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1230000-0000-0000-0000-000000000003', false);
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM public.set_event_photos('e1230000-0000-0000-0000-000000000001', 'bn913', 'https://x.uz'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'TEST 5 FAILED (outsider)'; END IF;
END $$;
SELECT set_config('request.jwt.claim.sub', 'a1230000-0000-0000-0000-000000000001', false);
DO $$ DECLARE a boolean := false; b boolean := false; BEGIN
  BEGIN PERFORM public.set_event_photos('e1230000-0000-0000-0000-000000000001', 'bn913', 'javascript:alert(1)'); EXCEPTION WHEN check_violation THEN a := true; END;
  BEGIN PERFORM public.set_event_photos('e1230000-0000-0000-0000-000000000001', 'bn913-2', 'https://x.uz'); EXCEPTION WHEN unique_violation OR check_violation THEN b := true; END;
  IF NOT (a AND b) THEN RAISE EXCEPTION 'TEST 5 FAILED (bad url / taken code): % %', a, b; END IF;
END $$;
SELECT public.set_event_photos('e1230000-0000-0000-0000-000000000001', 'bn913', 'https://drive.google.com/x');
RESET ROLE;
-- put after today's slot: waits for the next one; the reminder task closes by itself
DO $$ BEGIN
  IF (SELECT status FROM public.tasks WHERE external_id LIKE 'photos:%') IS DISTINCT FROM 'done' THEN RAISE EXCEPTION 'TEST 6 FAILED (task left open)'; END IF;
  IF public.crm_photos_scan() <> '[]'::jsonb OR (SELECT count(*) FROM public.crm_trigger_runs WHERE status = 'pending') <> 0 THEN RAISE EXCEPTION 'TEST 6 FAILED (sent before the next slot)'; END IF;
  UPDATE public.event_photos SET url_at = now() - interval '1 hour' WHERE event_id = 'e1230000-0000-0000-0000-000000000001';   -- = it was there before this slot
  PERFORM public.crm_photos_scan(); PERFORM public.crm_photos_scan();
  -- the one who paid, once for two seats; not the unpaid one
  IF (SELECT string_agg(phone, ',') FROM public.crm_trigger_runs WHERE status = 'pending') IS DISTINCT FROM '+998901230001' THEN RAISE EXCEPTION 'TEST 6 FAILED (recipients)'; END IF;
END $$;
DO $$ DECLARE v bigint; x jsonb; BEGIN
  SELECT id INTO v FROM public.crm_trigger_runs WHERE status = 'pending';
  UPDATE public.crm_trigger_runs SET status = 'running', attempts = 1, started_at = now() WHERE id = v;
  x := public.crm_trigger_execute(v, false);
  IF x->>'status' IS DISTINCT FROM 'done' OR (SELECT text FROM public.sms_messages WHERE phone = '+998901230001') IS DISTINCT FROM 'Rasmlar: https://api.fikryetakchilari.uz/r/bn913' THEN RAISE EXCEPTION 'TEST 6 FAILED (sent): %', x; END IF;
  -- still in the SMS queue: waiting, not sent (124)
  IF (public.event_photos_status('e1230000-0000-0000-0000-000000000001')->>'waiting') IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'TEST 7 FAILED (queued = waiting)'; END IF;
  UPDATE public.sms_messages SET status = 'sent' WHERE phone = '+998901230001';
  -- sent: the code is in a client's phone, it can't change any more
  x := public.event_photos_status('e1230000-0000-0000-0000-000000000001');
  IF (x->>'locked')::boolean IS DISTINCT FROM true OR (x->>'sent')::int IS DISTINCT FROM 1 OR (x->>'recipients')::int IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'TEST 7 FAILED (status): %', x; END IF;
END $$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1230000-0000-0000-0000-000000000001', false);
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM public.set_event_photos('e1230000-0000-0000-0000-000000000001', 'yangi', 'https://drive.google.com/x'); EXCEPTION WHEN check_violation THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'TEST 7 FAILED (sent code changed)'; END IF;
  PERFORM public.set_event_photos('e1230000-0000-0000-0000-000000000001', 'bn913', 'https://drive.google.com/y');   -- the address behind it may change
END $$;
RESET ROLE;

-- 8. the redirect counts only when there is somewhere to go
DO $$ DECLARE x jsonb; BEGIN
  x := public.event_photos_open('bn913', true);
  IF x IS DISTINCT FROM '{"url": "https://drive.google.com/y"}'::jsonb OR (SELECT opens FROM public.event_photos WHERE code = 'bn913') <> 1 THEN RAISE EXCEPTION 'TEST 8 FAILED: %', x; END IF;
  IF public.event_photos_open('bn913-2', true) IS DISTINCT FROM '{"url": null}'::jsonb OR (SELECT opens FROM public.event_photos WHERE code = 'bn913-2') <> 0 OR public.event_photos_open('yoq', true) IS NOT NULL THEN RAISE EXCEPTION 'TEST 8 FAILED (empty / unknown)'; END IF;
  IF has_function_privilege('anon', 'public.event_photos_open(text, boolean)', 'execute') OR has_function_privilege('authenticated', 'public.crm_photos_scan()', 'execute') THEN RAISE EXCEPTION 'TEST 8 FAILED (grants)'; END IF;
END $$;

-- 9. never put: after 14 days one cancelled line, no SMS, no more notices
UPDATE public.events SET date = now() - interval '20 days', end_date = ((now() AT TIME ZONE 'Asia/Tashkent')::date - 16) AT TIME ZONE 'Asia/Tashkent' WHERE id = 'e1230000-0000-0000-0000-000000000001';
UPDATE public.event_photos SET url = NULL, url_at = NULL WHERE code = 'bn913';
DO $$ BEGIN
  PERFORM public.crm_photos_scan(); PERFORM public.crm_photos_scan();
  IF (SELECT count(*) FROM public.crm_trigger_runs WHERE status = 'cancelled' AND reason LIKE '%14 kun%') <> 1 OR (SELECT count(*) FROM public.crm_trigger_runs WHERE status = 'pending') <> 0 THEN RAISE EXCEPTION 'TEST 9 FAILED (expiry)'; END IF;
END $$;

-- ── Review fixes: a second event, its own voronka, one payer
INSERT INTO public.events (id, name, date, manager_id) VALUES ('e1230000-0000-0000-0000-000000000009', 'Qayta 914', ((now() AT TIME ZONE 'Asia/Tashkent')::date - 5) AT TIME ZONE 'Asia/Tashkent', 'a1230000-0000-0000-0000-000000000001');
INSERT INTO public.crm_pipelines (id, name, event_id, triggers_on_at) VALUES ('c1230000-0000-0000-0000-000000000009', 'P9', 'e1230000-0000-0000-0000-000000000009', now() - interval '30 days');
INSERT INTO public.sms_templates (id, title, text, pattern, status, kind) VALUES
  ('71230000-0000-0000-0000-000000000009', 'q', 'x', 'Rasmlar: api.fikryetakchilari.uz/r/q914', 'approved', 'reminder'), ('71230000-0000-0000-0000-00000000000a', 'q2', 'x', 'Suratlar tayyor https://api.fikryetakchilari.uz/r/q914 !', 'approved', 'reminder'),
  ('71230000-0000-0000-0000-00000000000b', 'begona', 'x', 'https://notogri.uz/r/q914', 'approved', 'reminder');
INSERT INTO public.event_participants (id, event_id, full_name, phone, price) VALUES ('9a123000-0000-0000-0000-000000000009', 'e1230000-0000-0000-0000-000000000009', 'Besh', '+998901230005', 100);
UPDATE public.event_participants SET paid = 100 WHERE id = '9a123000-0000-0000-0000-000000000009';
UPDATE public.event_photos SET url = 'https://x.uz/a', url_at = now() - interval '9 days' WHERE event_id = 'e1230000-0000-0000-0000-000000000009';
CREATE FUNCTION pg_temp.photo(p_id text, p_tpl text, p_ago interval) RETURNS void LANGUAGE sql AS $f$
  INSERT INTO public.crm_triggers (id, pipeline_id, name, event, event_cfg, action, action_cfg, enabled, enabled_at)
  VALUES (('f1230000-0000-0000-0000-0000000000' || p_id)::uuid, 'c1230000-0000-0000-0000-000000000009', 'S' || p_id, 'event_after',
    jsonb_build_object('days', 4, 'at', to_char((now() - p_ago) AT TIME ZONE 'Asia/Tashkent', 'HH24:MI'), 'audience', 'participants', 'photos', true), 'sms', jsonb_build_object('template_id', '71230000-0000-0000-0000-0000000000' || p_tpl, 'important', true), true, now() - interval '30 days') $f$;
CREATE FUNCTION pg_temp.run_all() RETURNS text LANGUAGE plpgsql AS $f$ DECLARE r text; BEGIN
  PERFORM public.crm_photos_scan();
  SELECT string_agg(COALESCE(x->>'reason', x->>'status'), ',') INTO r FROM (SELECT public.crm_trigger_execute(c, false) AS x FROM public.crm_trigger_claim(50) c) q; RETURN r; END $f$;
-- a link on someone else's domain is not this event's link
DO $$ DECLARE ok boolean := false; BEGIN BEGIN PERFORM pg_temp.photo('09', '0b', interval '3 min'); EXCEPTION WHEN check_violation THEN ok := true; END; IF NOT ok THEN RAISE EXCEPTION 'TEST R.2 FAILED (another domain)'; END IF; END $$;
SELECT pg_temp.photo('09', '09', interval '3 min');
-- C1: one photo SMS per number per event, whatever is edited afterwards
DO $$ DECLARE a text; b text; BEGIN
  a := pg_temp.run_all();
  IF a IS DISTINCT FROM 'done' THEN RAISE EXCEPTION 'TEST R.C1 FAILED (first): %', a; END IF;
  UPDATE public.crm_triggers SET event_cfg = event_cfg || jsonb_build_object('at', to_char((now() - interval '1 min') AT TIME ZONE 'Asia/Tashkent', 'HH24:MI')) WHERE id = 'f1230000-0000-0000-0000-000000000009';
  UPDATE public.crm_triggers SET enabled_at = now() - interval '30 days' WHERE id = 'f1230000-0000-0000-0000-000000000009';
  b := pg_temp.run_all();
  IF b IS DISTINCT FROM 'Bu tadbir suratlari shu raqamga yuborilgan' THEN RAISE EXCEPTION 'TEST R.C1 FAILED (time edited): %', b; END IF;
  UPDATE public.crm_triggers SET archived_at = now() WHERE id = 'f1230000-0000-0000-0000-000000000009';
  PERFORM pg_temp.photo('08', '0a', interval '2 min');   -- made again, another text
  b := pg_temp.run_all();
  IF b IS DISTINCT FROM 'Bu tadbir suratlari shu raqamga yuborilgan' OR (SELECT count(*) FROM public.sms_messages WHERE phone = '+998901230005') <> 1 THEN RAISE EXCEPTION 'TEST R.C1 FAILED (made again): %', b; END IF;
END $$;
-- I4: counted on the event it was for, even after the voronka takes another event
UPDATE public.crm_pipelines SET event_id = 'e1230000-0000-0000-0000-000000000002' WHERE id = 'c1230000-0000-0000-0000-000000000009';
UPDATE public.sms_messages SET status = 'sent' WHERE phone = '+998901230005';
DO $$ BEGIN
  IF (public.event_photos_status('e1230000-0000-0000-0000-000000000009')->>'sent') IS DISTINCT FROM '1' OR (public.event_photos_status('e1230000-0000-0000-0000-000000000002')->>'sent') IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'TEST R.I4 FAILED'; END IF;
END $$;
-- I1: the voronka's event now has another code: it waits and tells, nothing is burnt
UPDATE public.events SET date = ((now() AT TIME ZONE 'Asia/Tashkent')::date - 5) AT TIME ZONE 'Asia/Tashkent' WHERE id = 'e1230000-0000-0000-0000-000000000002';
UPDATE public.event_photos SET url = 'https://x.uz/b', url_at = now() - interval '9 days' WHERE event_id = 'e1230000-0000-0000-0000-000000000002';
INSERT INTO public.event_participants (id, event_id, full_name, phone, price) VALUES ('9a123000-0000-0000-0000-00000000000a', 'e1230000-0000-0000-0000-000000000002', 'Olti', '+998901230006', 100);
UPDATE public.event_participants SET paid = 100 WHERE id = '9a123000-0000-0000-0000-00000000000a';
DO $$ DECLARE x jsonb; BEGIN
  x := public.crm_photos_scan();
  IF jsonb_array_length(x) <> 1 OR EXISTS (SELECT 1 FROM public.crm_trigger_runs WHERE phone = '+998901230006') OR public.event_photos_status('e1230000-0000-0000-0000-000000000002')->>'state' IS DISTINCT FROM 'held' THEN RAISE EXCEPTION 'TEST R.I1 FAILED: % %', x, public.event_photos_status('e1230000-0000-0000-0000-000000000002'); END IF;
END $$;
-- …and a code standing in a switched-on trigger's text can't be changed under it
UPDATE public.crm_pipelines SET event_id = 'e1230000-0000-0000-0000-000000000003' WHERE id = 'c1230000-0000-0000-0000-000000000009';
INSERT INTO public.sms_templates (id, title, text, pattern, status, kind) VALUES ('71230000-0000-0000-0000-00000000000c', 'ev', 'x', 'https://api.fikryetakchilari.uz/r/ev', 'approved', 'reminder');
UPDATE public.crm_triggers SET action_cfg = '{"template_id":"71230000-0000-0000-0000-00000000000c"}' WHERE id = 'f1230000-0000-0000-0000-000000000008';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1230000-0000-0000-0000-000000000001', false);
DO $$ DECLARE ok boolean := false; BEGIN BEGIN PERFORM public.set_event_photos('e1230000-0000-0000-0000-000000000003', 'kayzen', NULL); EXCEPTION WHEN check_violation THEN ok := SQLERRM LIKE '%triggeri%'; END; IF NOT ok THEN RAISE EXCEPTION 'TEST R.I1 FAILED (code changed under a trigger)'; END IF; END $$;
RESET ROLE;
-- I2: the link put on day 14 after the slot goes on day 15; put after day 14 — expired; a trigger switched on after that writes no false reason
INSERT INTO public.event_participants (id, event_id, full_name, phone, price) VALUES ('9a123000-0000-0000-0000-00000000000b', 'e1230000-0000-0000-0000-000000000003', 'Yetti', '+998901230007', 100);
UPDATE public.event_participants SET paid = 100 WHERE id = '9a123000-0000-0000-0000-00000000000b';
UPDATE public.events SET date = ((now() AT TIME ZONE 'Asia/Tashkent')::date - 15) AT TIME ZONE 'Asia/Tashkent' WHERE id = 'e1230000-0000-0000-0000-000000000003';
UPDATE public.event_photos SET url = 'https://x.uz/c', url_at = ((now() AT TIME ZONE 'Asia/Tashkent')::date::timestamp AT TIME ZONE 'Asia/Tashkent') - interval '1 minute' WHERE event_id = 'e1230000-0000-0000-0000-000000000003';
UPDATE public.crm_triggers SET enabled_at = now() - interval '30 days' WHERE id = 'f1230000-0000-0000-0000-000000000008';
DO $$ DECLARE a text; BEGIN a := pg_temp.run_all(); IF a IS DISTINCT FROM 'done' THEN RAISE EXCEPTION 'TEST R.I2 FAILED (day 15): %', a; END IF; END $$;
UPDATE public.events SET date = ((now() AT TIME ZONE 'Asia/Tashkent')::date - 18) AT TIME ZONE 'Asia/Tashkent' WHERE id = 'e1230000-0000-0000-0000-000000000003';
UPDATE public.crm_triggers SET enabled_at = now() - interval '1 hour' WHERE id = 'f1230000-0000-0000-0000-000000000008';
DO $$ DECLARE n int := (SELECT count(*) FROM public.crm_trigger_runs); BEGIN PERFORM public.crm_photos_scan(); IF (SELECT count(*) FROM public.crm_trigger_runs) <> n THEN RAISE EXCEPTION 'TEST R.I2 FAILED (a false reason)'; END IF; END $$;
