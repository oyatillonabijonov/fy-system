-- Behavioural tests for migration 125 (the next step's date; the client's data in a trigger's SMS). THROWAWAY DB only.
\set ON_ERROR_STOP on
\ir _helpers.sql
DO $staff$ BEGIN
  PERFORM pg_temp.make_staff('a1250000-0000-0000-0000-000000000001', 'seller125@fy.uz', 'Seller125', 'xodim');
  PERFORM pg_temp.make_staff('a1250000-0000-0000-0000-000000000002', 'other125@fy.uz', 'Other125', 'xodim');
END $staff$;
INSERT INTO public.user_permissions (user_id, module, can_view, can_edit) VALUES ('a1250000-0000-0000-0000-000000000001', 'sotuv-crmn', true, true);   -- can_edit: sees every bitim (126)

INSERT INTO public.events (id, name, date, end_date) VALUES ('e1250000-0000-0000-0000-000000000001', 'Tog‘ safari 8.0 | Sherwood', now() + interval '30 days', now() + interval '30 days');
INSERT INTO public.crm_pipelines (id, name, event_id) VALUES ('d1250000-0000-0000-0000-000000000001', 'V125', 'e1250000-0000-0000-0000-000000000001'), ('d1250000-0000-0000-0000-000000000002', 'Tadbirsiz125', NULL);
INSERT INTO public.crm_stages (id, pipeline_id, name, sort_order, is_won, is_lost, ask_next_step, next_step_question, next_step_task) VALUES
  ('51250000-0000-0000-0000-000000000001', 'd1250000-0000-0000-0000-000000000001', 'Yangi', 0, false, false, false, 'x', 'x'),
  ('51250000-0000-0000-0000-000000000002', 'd1250000-0000-0000-0000-000000000001', 'Ma''lumot berildi', 1, false, false, true, 'Qachon qayta qo''ng''iroq qilamiz?', 'Qayta qo''ng''iroq'),
  ('51250000-0000-0000-0000-000000000003', 'd1250000-0000-0000-0000-000000000001', 'Bron qilindi', 2, false, false, true, 'Qolgan summani qachon to''laydi?', 'Qoldiq to''lov eslatmasi'),
  ('51250000-0000-0000-0000-000000000004', 'd1250000-0000-0000-0000-000000000001', 'To''lov qildi', 3, true, false, false, 'x', 'x');
INSERT INTO public.clients (id, full_name, phone) VALUES
  ('c1250000-0000-0000-0000-000000000001', 'Aziza Karimova', '+998901250001'), ('c1250000-0000-0000-0000-000000000002', '+998901250002', '+998901250002');
INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id, client_id, responsible_user_id) VALUES
  ('b1250000-0000-0000-0000-000000000001', 'L1', 'd1250000-0000-0000-0000-000000000001', '51250000-0000-0000-0000-000000000001', 'c1250000-0000-0000-0000-000000000001', 'a1250000-0000-0000-0000-000000000002'),
  ('b1250000-0000-0000-0000-000000000002', 'L2', 'd1250000-0000-0000-0000-000000000001', '51250000-0000-0000-0000-000000000001', 'c1250000-0000-0000-0000-000000000002', NULL);
-- "open tasks of the bitim": text|kind|due HH24:MI in Tashkent|owner
CREATE FUNCTION pg_temp.open(p uuid) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(text || '|' || kind || '|' || to_char(due_date AT TIME ZONE 'Asia/Tashkent', 'HH24:MI') || '|' || COALESCE((SELECT full_name FROM public.profiles WHERE id = assignee_id), '-'), ';' ORDER BY text), '')
  FROM public.crm_tasks WHERE lead_id = p AND NOT is_done $$;

-- 1. a stage: one question per move, never where the bitim ends
DO $$ BEGIN
  BEGIN UPDATE public.crm_stages SET ask_call_result = true WHERE id = '51250000-0000-0000-0000-000000000002'; RAISE EXCEPTION 'TEST 1.1 FAILED (two questions)'; EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN UPDATE public.crm_stages SET ask_next_step = true WHERE id = '51250000-0000-0000-0000-000000000004'; RAISE EXCEPTION 'TEST 1.2 FAILED (won)'; EXCEPTION WHEN check_violation THEN NULL; END;
  UPDATE public.crm_stages SET name = 'Qayta aloqa' WHERE id = '51250000-0000-0000-0000-000000000002';   -- 121's default must not collide
  UPDATE public.crm_stages SET name = 'Ma''lumot berildi' WHERE id = '51250000-0000-0000-0000-000000000002';
END $$;

-- 2. the seller's move with the dialog
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1250000-0000-0000-0000-000000000001', false);
DO $$ BEGIN
  BEGIN PERFORM public.set_next_step('b1250000-0000-0000-0000-000000000001', now() - interval '1 min', '51250000-0000-0000-0000-000000000002'); RAISE EXCEPTION 'TEST 2.1 FAILED (past)'; EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN PERFORM public.set_next_step('b1250000-0000-0000-0000-000000000001', NULL, '51250000-0000-0000-0000-000000000002'); RAISE EXCEPTION 'TEST 2.2 FAILED (no time)'; EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN PERFORM public.set_next_step('b1250000-0000-0000-0000-000000000001', now() + interval '1 day', '51250000-0000-0000-0000-000000000001'); RAISE EXCEPTION 'TEST 2.3 FAILED (stage does not ask)'; EXCEPTION WHEN check_violation THEN NULL; END;
  IF (SELECT stage_id FROM public.crm_leads WHERE id = 'b1250000-0000-0000-0000-000000000001') <> '51250000-0000-0000-0000-000000000001' THEN RAISE EXCEPTION 'TEST 2.4 FAILED (moved without a time)'; END IF;
END $$;
SELECT public.set_next_step('b1250000-0000-0000-0000-000000000001', ((now() AT TIME ZONE 'Asia/Tashkent')::date + 1 + time '11:00') AT TIME ZONE 'Asia/Tashkent', '51250000-0000-0000-0000-000000000002');
RESET ROLE;
DO $$ BEGIN
  IF (SELECT stage_id FROM public.crm_leads WHERE id = 'b1250000-0000-0000-0000-000000000001') <> '51250000-0000-0000-0000-000000000002' THEN RAISE EXCEPTION 'TEST 2.5 FAILED (not moved)'; END IF;
  IF pg_temp.open('b1250000-0000-0000-0000-000000000001') <> 'Qayta qo''ng''iroq|call|11:00|Other125' THEN RAISE EXCEPTION 'TEST 2.6 FAILED: %', pg_temp.open('b1250000-0000-0000-0000-000000000001'); END IF;
  IF (SELECT count(*) FROM public.crm_notes WHERE lead_id = 'b1250000-0000-0000-0000-000000000001' AND kind = 'next_step' AND text LIKE 'Qachon qayta qo''ng''iroq qilamiz? — % 11:00') <> 1 THEN RAISE EXCEPTION 'TEST 2.7 FAILED (feed)'; END IF;
END $$;

-- 3. a trigger moves it on: the old date's task ends, the owner gets "set the date" due today
DO $$ BEGIN
  PERFORM set_config('fy.by_trigger', 'on', true);
  UPDATE public.crm_leads SET stage_id = '51250000-0000-0000-0000-000000000003' WHERE id = 'b1250000-0000-0000-0000-000000000001';
END $$;
DO $$ BEGIN
  IF pg_temp.open('b1250000-0000-0000-0000-000000000001') <> 'Keyingi qadam sanasini belgilash: Qolgan summani qachon to''laydi?|other|23:59|Other125' THEN RAISE EXCEPTION 'TEST 3.1 FAILED: %', pg_temp.open('b1250000-0000-0000-0000-000000000001'); END IF;
  IF (SELECT (due_date AT TIME ZONE 'Asia/Tashkent')::date FROM public.crm_tasks WHERE lead_id = 'b1250000-0000-0000-0000-000000000001' AND NOT is_done) <> (now() AT TIME ZONE 'Asia/Tashkent')::date THEN RAISE EXCEPTION 'TEST 3.2 FAILED (today)'; END IF;
END $$;
-- the date set afterwards, on the bitim's page, replaces it
SET ROLE authenticated;
SELECT public.set_next_step('b1250000-0000-0000-0000-000000000001', ((now() AT TIME ZONE 'Asia/Tashkent')::date + 2 + time '15:30') AT TIME ZONE 'Asia/Tashkent');
RESET ROLE;
DO $$ BEGIN
  IF pg_temp.open('b1250000-0000-0000-0000-000000000001') <> 'Qoldiq to''lov eslatmasi|other|15:30|Other125' THEN RAISE EXCEPTION 'TEST 3.3 FAILED: %', pg_temp.open('b1250000-0000-0000-0000-000000000001'); END IF;
  -- the seller's own task stays; the bitim closing ends only the next step's
  INSERT INTO public.crm_tasks (lead_id, kind, text, due_date) VALUES ('b1250000-0000-0000-0000-000000000001', 'other', 'O''zim qo''shgan', now() + interval '1 day');
  UPDATE public.crm_leads SET stage_id = '51250000-0000-0000-0000-000000000004' WHERE id = 'b1250000-0000-0000-0000-000000000001';
  IF pg_temp.open('b1250000-0000-0000-0000-000000000001') NOT LIKE 'O''zim qo''shgan|%' OR pg_temp.open('b1250000-0000-0000-0000-000000000001') LIKE '%;%' THEN RAISE EXCEPTION 'TEST 3.4 FAILED: %', pg_temp.open('b1250000-0000-0000-0000-000000000001'); END IF;
END $$;
-- a new bitim made in the stage isn't a move; a copy isn't either
DO $$ BEGIN
  INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id) VALUES ('b1250000-0000-0000-0000-000000000003', 'L3', 'd1250000-0000-0000-0000-000000000001', '51250000-0000-0000-0000-000000000003');
  IF pg_temp.open('b1250000-0000-0000-0000-000000000003') <> '' THEN RAISE EXCEPTION 'TEST 3.5 FAILED (created)'; END IF;
END $$;
DO $$ BEGIN
  IF has_function_privilege('anon', 'public.set_next_step(uuid, timestamptz, uuid)', 'execute') THEN RAISE EXCEPTION 'TEST 3.6 FAILED (anon)'; END IF;
END $$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1250000-0000-0000-0000-000000000002', false);
DO $$ BEGIN
  BEGIN PERFORM public.set_next_step('b1250000-0000-0000-0000-000000000002', now() + interval '1 day', '51250000-0000-0000-0000-000000000002'); RAISE EXCEPTION 'TEST 3.7 FAILED (no Sotuv module)'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM public.trigger_sms_preview('d1250000-0000-0000-0000-000000000001', gen_random_uuid()); RAISE EXCEPTION 'TEST 3.8 FAILED (no Sotuv module)'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;

-- 4. filling a text
DO $$ DECLARE v jsonb := '{"ism": "Ali", "tolangan_summa": "5 000 000", "tadbir": "Tog'' safari 8.0"}'; BEGIN
  IF public.crm_sms_sum(5000000) <> '5 000 000' OR public.crm_sms_sum(950000) <> '950 000' OR public.crm_sms_sum(12500000.4) <> '12 500 000' THEN RAISE EXCEPTION 'TEST 4.1 FAILED (sums)'; END IF;
  IF public.crm_sms_fill('{ism}, {tolangan_summa} so''m keldi', '%w, %w{1,10} so''m  keldi', v) IS DISTINCT FROM 'Ali, 5 000 000 so''m  keldi' THEN RAISE EXCEPTION 'TEST 4.2 FAILED (the approved wording, our names)'; END IF;
  IF public.crm_sms_fill('{tolangan_summa} so''m', '%w so''m', v) IS NOT NULL THEN RAISE EXCEPTION 'TEST 4.3 FAILED (three words in a one-word hole)'; END IF;
  IF public.crm_sms_fill('{tolangan_summa} so''m', '%d{1,3} so''m', v) IS DISTINCT FROM '5 000 000 so''m' OR public.crm_sms_fill('{ism}', '%d', v) IS NOT NULL THEN RAISE EXCEPTION 'TEST 4.4 FAILED (numbers)'; END IF;
  IF public.crm_sms_fill('{ism} {sana}', '%w %w{1,10}', v) IS NOT NULL OR public.crm_sms_fill('{ism}', '%w %w', v) IS NOT NULL OR public.crm_sms_fill('bizniki', 'Eskizniki', v) IS DISTINCT FROM 'Eskizniki' THEN RAISE EXCEPTION 'TEST 4.5 FAILED'; END IF;
  IF public.crm_sms_usable('{matn1} kod', '%w kod') OR NOT public.crm_sms_usable('{ism} {qoldiq_summa}', '%w %w{1,10}') OR public.crm_sms_usable('x', NULL) THEN RAISE EXCEPTION 'TEST 4.6 FAILED (usable)'; END IF;
  IF public.crm_sms_days('2026-12-24 00:00+00', NULL) <> '24-dekabr' OR public.crm_sms_days('2027-01-22 00:00+00', '2027-01-24 00:00+00') <> '22-24-yanvar'
     OR public.crm_sms_days('2027-01-30 00:00+00', '2027-02-02 00:00+00') <> '30-yanvardan 2-fevralgacha' THEN RAISE EXCEPTION 'TEST 4.7 FAILED (days)'; END IF;
END $$;

DO $$ BEGIN
  IF public.crm_sms_lack('{tolangan_summa}', '{"ism": "Ali"}') <> 'Voronka tadbirga bog''lanmagan' OR public.crm_sms_lack('{tolangan_summa}', '{"tadbir": "T"}') <> 'Mijoz hali to''lamagan' THEN RAISE EXCEPTION 'TEST 4.8 FAILED (the reason)'; END IF;
END $$;

-- 5. an SMS trigger with sums, run as the worker does (live: dry_run false)
INSERT INTO public.sms_templates (id, title, text, pattern, status, kind, eskiz_id) VALUES
  ('71250000-0000-0000-0000-000000000001', 'bron', E'{ism}, broningiz tasdiqlandi!\n{tadbir}, {tadbir_sana}. {tolangan_summa} so''m qabul qilindi, qoldiq: {qoldiq_summa} so''m', E'%w, broningiz tasdiqlandi!\n%w{1,10}, %w{1,10}. %w{1,10} so''m qabul qilindi, qoldiq: %w{1,10} so''m', 'approved', 'reminder', 912501),
  ('71250000-0000-0000-0000-000000000002', 'kod', 'Kod: {matn1}', 'Kod: %w', 'approved', 'reminder', 912502),
  ('71250000-0000-0000-0000-000000000003', 'tolangan', 'Summa {tolangan_summa}', 'Summa %w{1,10}', 'approved', 'reminder', 912503),
  ('71250000-0000-0000-0000-000000000004', 'qoldiq', 'Summa {qoldiq_summa}', 'Summa %w{1,10}', 'approved', 'reminder', 912504);
INSERT INTO public.crm_triggers (id, pipeline_id, stage_id, name, event, action, action_cfg, enabled) VALUES
  ('f1250000-0000-0000-0000-000000000001', 'd1250000-0000-0000-0000-000000000001', NULL, 'Bron SMS', 'pay_partial', 'sms', '{"template_id": "71250000-0000-0000-0000-000000000001", "important": true}', true);
CREATE FUNCTION pg_temp.work() RETURNS text LANGUAGE plpgsql AS $$ DECLARE r bigint; o text := ''; j jsonb; BEGIN
  FOR r IN SELECT public.crm_trigger_claim(20) LOOP j := public.crm_trigger_execute(r, false); o := o || (j->>'status') || ':' || COALESCE(j->>'reason', '') || ';'; END LOOP; RETURN o; END $$;
UPDATE public.crm_leads SET stage_id = '51250000-0000-0000-0000-000000000001' WHERE id = 'b1250000-0000-0000-0000-000000000001';
INSERT INTO public.event_participants (id, event_id, contact_id, full_name, price, paid) VALUES ('91250000-0000-0000-0000-000000000001', 'e1250000-0000-0000-0000-000000000001', 'c1250000-0000-0000-0000-000000000001', 'Aziza Karimova', 7000000, 0);
UPDATE public.event_participants SET paid = 5000000 WHERE id = '91250000-0000-0000-0000-000000000001';
DO $$ DECLARE v text := pg_temp.work(); m text; BEGIN
  IF v <> 'done:;' THEN RAISE EXCEPTION 'TEST 5.1 FAILED: %', v; END IF;
  SELECT text INTO m FROM public.sms_messages ORDER BY id DESC LIMIT 1;
  IF m IS DISTINCT FROM E'Aziza, broningiz tasdiqlandi!\nTog'' safari 8.0, ' || public.crm_sms_days(now() + interval '30 days', NULL) || '. 5 000 000 so''m qabul qilindi, qoldiq: 2 000 000 so''m' THEN RAISE EXCEPTION 'TEST 5.2 FAILED: %', m; END IF;
END $$;
-- the next part of the payment is another SMS with its own sums
UPDATE public.event_participants SET paid = 6000000 WHERE id = '91250000-0000-0000-0000-000000000001';
DO $$ DECLARE v text := pg_temp.work(); BEGIN
  IF v <> 'done:;' OR (SELECT text FROM public.sms_messages ORDER BY id DESC LIMIT 1) NOT LIKE '%6 000 000%1 000 000%' THEN RAISE EXCEPTION 'TEST 5.3 FAILED: % %', v, (SELECT text FROM public.sms_messages ORDER BY id DESC LIMIT 1); END IF;
END $$;
-- nothing to say (no payment, no name): the SMS doesn't go, the history says why
UPDATE public.crm_triggers SET event = 'stage_enter', stage_id = '51250000-0000-0000-0000-000000000003' WHERE id = 'f1250000-0000-0000-0000-000000000001';
UPDATE public.crm_leads SET stage_id = '51250000-0000-0000-0000-000000000003' WHERE id = 'b1250000-0000-0000-0000-000000000002';
DO $$ DECLARE v text := pg_temp.work(); BEGIN
  IF v <> 'skipped:Mijozning ismi yozilmagan;' THEN RAISE EXCEPTION 'TEST 5.4 FAILED: %', v; END IF;
  UPDATE public.clients SET full_name = 'Vali' WHERE id = 'c1250000-0000-0000-0000-000000000002';
  UPDATE public.crm_leads SET stage_id = '51250000-0000-0000-0000-000000000001' WHERE id = 'b1250000-0000-0000-0000-000000000002';
  UPDATE public.crm_leads SET stage_id = '51250000-0000-0000-0000-000000000003' WHERE id = 'b1250000-0000-0000-0000-000000000002';
  v := pg_temp.work();
  IF v <> 'skipped:Mijoz hali to''lamagan;' THEN RAISE EXCEPTION 'TEST 5.5 FAILED: %', v; END IF;
END $$;

-- 6. an SMS that waited for the morning is filled again (tomorrow evening: today's 20:00 may already be behind us)
UPDATE public.sms_templates SET kind = 'promo' WHERE id = '71250000-0000-0000-0000-000000000001';
UPDATE public.crm_leads SET stage_id = '51250000-0000-0000-0000-000000000003' WHERE id = 'b1250000-0000-0000-0000-000000000001';
DO $$ DECLARE r bigint; mid bigint; v_eve timestamptz := ((now() AT TIME ZONE 'Asia/Tashkent')::date + 1 + time '20:00') AT TIME ZONE 'Asia/Tashkent'; j jsonb; BEGIN
  UPDATE public.event_participants SET paid = 6100000 WHERE id = '91250000-0000-0000-0000-000000000001';
  SELECT public.crm_trigger_claim(20) INTO r;
  j := public.crm_trigger_execute(r, false, '{}', v_eve);
  IF j->>'status' <> 'done' THEN RAISE EXCEPTION 'TEST 6.1 FAILED: %', j; END IF;
  SELECT max(id) INTO mid FROM public.sms_messages;
  UPDATE public.event_participants SET paid = 6500000 WHERE id = '91250000-0000-0000-0000-000000000001';
  IF NOT public.sms_take(mid, v_eve + interval '13 hours') THEN RAISE EXCEPTION 'TEST 6.2 FAILED (not sent)'; END IF;
  IF (SELECT text FROM public.sms_messages WHERE id = mid) NOT LIKE '%6 500 000%500 000%' THEN RAISE EXCEPTION 'TEST 6.3 FAILED (old sums): %', (SELECT text FROM public.sms_messages WHERE id = mid); END IF;
  UPDATE public.event_participants SET paid = 7000000 WHERE id = '91250000-0000-0000-0000-000000000001';
  IF public.sms_take(mid, v_eve + interval '13 hours') OR (SELECT error FROM public.sms_messages WHERE id = mid) <> 'Mijozning qarzi yo''q' THEN RAISE EXCEPTION 'TEST 6.4 FAILED (debt is gone)'; END IF;
END $$;

-- 7. the form: the list shows our names (one pattern, two texts), leaves out blanks we can't fill; the sample is a real bitim
UPDATE public.event_participants SET paid = 5000000 WHERE id = '91250000-0000-0000-0000-000000000001';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1250000-0000-0000-0000-000000000001', false);
DO $$ DECLARE j jsonb; BEGIN
  IF (SELECT string_agg(eskiz_id::text, ',' ORDER BY eskiz_id) FROM public.trigger_sms_templates('d1250000-0000-0000-0000-000000000001') WHERE eskiz_id > 912500) <> '912501,912503,912504' THEN RAISE EXCEPTION 'TEST 7.1 FAILED (list)'; END IF;
  IF (SELECT text FROM public.trigger_sms_templates('d1250000-0000-0000-0000-000000000001') WHERE eskiz_id = 912504) <> 'Summa {qoldiq_summa}' THEN RAISE EXCEPTION 'TEST 7.2 FAILED (names)'; END IF;
  j := public.trigger_sms_preview('d1250000-0000-0000-0000-000000000001', '71250000-0000-0000-0000-000000000001');
  IF j->>'lead' <> 'Aziza Karimova' OR j->>'text' NOT LIKE 'Aziza,%5 000 000%2 000 000%' OR j->'examples' <> '[]' THEN RAISE EXCEPTION 'TEST 7.3 FAILED: %', j; END IF;
  j := public.trigger_sms_preview('d1250000-0000-0000-0000-000000000002', '71250000-0000-0000-0000-000000000003');   -- an empty voronka: an example, and it says so
  IF j->>'lead' IS NOT NULL OR j->>'text' <> 'Summa 5 000 000' OR j->'examples' <> '["tolangan_summa"]' THEN RAISE EXCEPTION 'TEST 7.4 FAILED: %', j; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
  IF has_function_privilege('authenticated', 'public.crm_sms_vals(uuid, public.clients, public.event_participants)', 'execute') THEN RAISE EXCEPTION 'TEST 7.5 FAILED (vals)'; END IF;
  IF has_function_privilege('authenticated', 'public.crm_trigger_execute(bigint, boolean, text[], timestamptz)', 'execute') THEN RAISE EXCEPTION 'TEST 7.6 FAILED (execute)'; END IF;
END $$;
