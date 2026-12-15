-- Behavioural tests for migration 119 (CRM triggers, part 2: SMS). THROWAWAY DB only.
\set ON_ERROR_STOP on
\ir _helpers.sql
DO $staff$ BEGIN
  PERFORM pg_temp.make_staff('a1190000-0000-0000-0000-000000000001', 'seller119@fy.uz', 'Seller119', 'xodim');
  PERFORM pg_temp.make_staff('a1190000-0000-0000-0000-000000000002', 'nobody119@fy.uz', 'Nobody119', 'xodim');
END $staff$;
INSERT INTO public.user_permissions (user_id, module, can_view) VALUES ('a1190000-0000-0000-0000-000000000001', 'sotuv-crmn', true);

INSERT INTO public.events (id, name, date) VALUES
  ('e1190000-0000-0000-0000-000000000001', 'Nonushta119', now() + interval '1 day'),
  ('e1190000-0000-0000-0000-000000000002', 'Safari119', now() + interval '10 days');
INSERT INTO public.crm_pipelines (id, name, event_id) VALUES ('c1190000-0000-0000-0000-000000000001', 'P119', 'e1190000-0000-0000-0000-000000000001');
INSERT INTO public.sms_templates (id, title, text, status, kind, eskiz_id, hidden) VALUES
  ('71190000-0000-0000-0000-000000000001', 't1',  E'Afsus, sizga bog''lana olmadik :(\nQayta aloqaga chiqing', 'approved', 'reminder', 911901, false),
  ('71190000-0000-0000-0000-000000000011', 't1b', E'Afsus,  sizga bog''lana olmadik :( Qayta aloqaga chiqing ', 'approved', 'promo', 911902, false),
  ('71190000-0000-0000-0000-000000000002', 't2',  'Ikkinchi marta bog''lana olmadik', 'approved', 'promo', 911903, false),
  ('71190000-0000-0000-0000-000000000003', 't3',  '{ism}, sizni kutamiz', 'approved', 'reminder', 911904, false),
  ('71190000-0000-0000-0000-000000000004', 't4',  'Yashirin matn', 'approved', 'reminder', 911905, true),
  ('71190000-0000-0000-0000-000000000005', 't5',  'Qoralama', 'draft', NULL, NULL, false);
UPDATE public.sms_templates SET pattern = replace(text, '{ism}', '%w') WHERE status = 'approved' AND id::text LIKE '7119%';

GRANT USAGE ON SCHEMA public TO authenticated;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1190000-0000-0000-0000-000000000001', false);
DO $$
DECLARE n int; r record; ids text;
BEGIN
  n := public.set_sms_template_tag('71190000-0000-0000-0000-000000000001', 'e1190000-0000-0000-0000-000000000001', false);
  IF n IS DISTINCT FROM 2 THEN RAISE EXCEPTION 'TEST 1.1 FAILED (tag the whole text group): %', n; END IF;
  n := public.set_sms_template_tag('71190000-0000-0000-0000-000000000002', 'e1190000-0000-0000-0000-000000000002', true);
  IF n IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'TEST 1.2 FAILED (general): %', n; END IF;

  SELECT string_agg(id::text || ':' || scope, ',' ORDER BY scope DESC) INTO ids FROM public.trigger_sms_templates('c1190000-0000-0000-0000-000000000001');
  IF ids IS DISTINCT FROM '71190000-0000-0000-0000-000000000001:this,71190000-0000-0000-0000-000000000002:general' THEN
    RAISE EXCEPTION 'TEST 1.3 FAILED (picker): %', ids; END IF;
END $$;

SELECT set_config('request.jwt.claim.sub', 'a1190000-0000-0000-0000-000000000002', false);
DO $$
DECLARE ok boolean := false;
BEGIN
  BEGIN
    PERFORM public.set_sms_template_tag('71190000-0000-0000-0000-000000000001', NULL, true);
  EXCEPTION WHEN insufficient_privilege THEN ok := true;
  END;
  IF NOT ok THEN RAISE EXCEPTION 'TEST 1.4 FAILED (no module, still tagged)'; END IF;
END $$;
RESET ROLE;

DO $$ BEGIN
  IF (SELECT event_id::text || is_general::text FROM public.sms_templates WHERE id = '71190000-0000-0000-0000-000000000011')
     IS DISTINCT FROM 'e1190000-0000-0000-0000-000000000001false' THEN RAISE EXCEPTION 'TEST 1.1 FAILED (twin tagged)'; END IF;
  IF (SELECT coalesce(event_id::text, '-') || is_general::text FROM public.sms_templates WHERE id = '71190000-0000-0000-0000-000000000002')
     IS DISTINCT FROM '-true' THEN RAISE EXCEPTION 'TEST 1.2 FAILED (general clears the event)'; END IF;
  INSERT INTO public.crm_stages (id, pipeline_id, name, sort_order) VALUES ('d1190000-0000-0000-0000-000000000001', 'c1190000-0000-0000-0000-000000000001', 'Qayta aloqa', 0);
  INSERT INTO public.crm_triggers (pipeline_id, stage_id, name, event, action, action_cfg)
  VALUES ('c1190000-0000-0000-0000-000000000001', 'd1190000-0000-0000-0000-000000000001', 'SMS', 'stage_enter', 'sms', '{"template_id":"71190000-0000-0000-0000-000000000001"}');
  INSERT INTO public.sms_campaigns (id, kind, text) VALUES ('5c119000-0000-0000-0000-000000000001', 'reminder', 'x');
  INSERT INTO public.sms_messages (campaign_id, phone, text, status) VALUES ('5c119000-0000-0000-0000-000000000001', '+998900000000', 'x', 'check');
  DELETE FROM public.sms_campaigns WHERE id = '5c119000-0000-0000-0000-000000000001';
END $$;

-- ── Task 2: the sms action
INSERT INTO public.sms_templates (id, title, text, status, kind, eskiz_id) VALUES
  ('71190000-0000-0000-0000-000000000006', 't6', 'Yashiriladigan matn', 'approved', 'reminder', 911906);
UPDATE public.sms_templates SET pattern = text WHERE id = '71190000-0000-0000-0000-000000000006';
INSERT INTO public.crm_pipelines (id, name) VALUES ('c1190000-0000-0000-0000-000000000002', 'P119b');
INSERT INTO public.crm_stages (id, pipeline_id, name, sort_order, is_lost) VALUES
  ('d1190000-0000-0000-0000-0000000000a0', 'c1190000-0000-0000-0000-000000000001', 'A', 1, false),
  ('d1190000-0000-0000-0000-0000000000a1', 'c1190000-0000-0000-0000-000000000001', 'S1 T1', 2, false),
  ('d1190000-0000-0000-0000-0000000000a2', 'c1190000-0000-0000-0000-000000000001', 'S2 T1 muhim', 3, false),
  ('d1190000-0000-0000-0000-0000000000a3', 'c1190000-0000-0000-0000-000000000001', 'S3 T2', 4, false),
  ('d1190000-0000-0000-0000-0000000000a4', 'c1190000-0000-0000-0000-000000000001', 'S4 ism', 5, false),
  ('d1190000-0000-0000-0000-0000000000a5', 'c1190000-0000-0000-0000-000000000001', 'S5 T2 muhim', 6, false),
  ('d1190000-0000-0000-0000-0000000000a6', 'c1190000-0000-0000-0000-000000000001', 'S6 T6', 7, false),
  ('d1190000-0000-0000-0000-0000000000ff', 'c1190000-0000-0000-0000-000000000001', 'LOST', 8, true),
  ('d1190000-0000-0000-0000-0000000000b0', 'c1190000-0000-0000-0000-000000000002', 'A2', 0, false),
  ('d1190000-0000-0000-0000-0000000000b1', 'c1190000-0000-0000-0000-000000000002', 'S1b T1 muhim', 1, false);
INSERT INTO public.crm_triggers (id, pipeline_id, stage_id, name, event, action, action_cfg, enabled) VALUES
  ('f1190000-0000-0000-0000-0000000000a1', 'c1190000-0000-0000-0000-000000000001', 'd1190000-0000-0000-0000-0000000000a1', 'Bog''lana olmadik', 'stage_enter', 'sms', '{"template_id":"71190000-0000-0000-0000-000000000001"}', true),
  ('f1190000-0000-0000-0000-0000000000a2', 'c1190000-0000-0000-0000-000000000001', 'd1190000-0000-0000-0000-0000000000a2', 'T1 muhim', 'stage_enter', 'sms', '{"template_id":"71190000-0000-0000-0000-000000000001","important":true}', true),
  ('f1190000-0000-0000-0000-0000000000a3', 'c1190000-0000-0000-0000-000000000001', 'd1190000-0000-0000-0000-0000000000a3', 'T2', 'stage_enter', 'sms', '{"template_id":"71190000-0000-0000-0000-000000000002"}', true),
  ('f1190000-0000-0000-0000-0000000000a4', 'c1190000-0000-0000-0000-000000000001', 'd1190000-0000-0000-0000-0000000000a4', 'ism', 'stage_enter', 'sms', '{"template_id":"71190000-0000-0000-0000-000000000003"}', true),
  ('f1190000-0000-0000-0000-0000000000a5', 'c1190000-0000-0000-0000-000000000001', 'd1190000-0000-0000-0000-0000000000a5', 'T2 muhim', 'stage_enter', 'sms', '{"template_id":"71190000-0000-0000-0000-000000000002","important":true}', true),
  ('f1190000-0000-0000-0000-0000000000a6', 'c1190000-0000-0000-0000-000000000001', 'd1190000-0000-0000-0000-0000000000a6', 'T6', 'stage_enter', 'sms', '{"template_id":"71190000-0000-0000-0000-000000000006"}', true),
  ('f1190000-0000-0000-0000-0000000000ff', 'c1190000-0000-0000-0000-000000000001', 'd1190000-0000-0000-0000-0000000000ff', 'Yutqazganga', 'stage_enter', 'sms', '{"template_id":"71190000-0000-0000-0000-000000000002"}', true),
  ('f1190000-0000-0000-0000-0000000000b1', 'c1190000-0000-0000-0000-000000000002', 'd1190000-0000-0000-0000-0000000000b1', 'P2 T1 muhim', 'stage_enter', 'sms', '{"template_id":"71190000-0000-0000-0000-000000000001","important":true}', true);
INSERT INTO public.clients (id, full_name, phone, sms_opt_out) VALUES
  ('0c119000-0000-0000-0000-000000000001', 'Bir', '+998901112233', false),
  ('0c119000-0000-0000-0000-000000000002', 'Ikki', '+998901112244', false),
  ('0c119000-0000-0000-0000-000000000003', 'Uch', '+998901112255', false),
  ('0c119000-0000-0000-0000-000000000004', 'Tort', '+998901112256', false),
  ('0c119000-0000-0000-0000-000000000005', 'Besh', '+79161234567', false),
  ('0c119000-0000-0000-0000-000000000006', 'Olti', '+998901112266', true),
  ('0c119000-0000-0000-0000-000000000007', 'Yetti', '+998901112277', false),
  ('0c119000-0000-0000-0000-000000000008', 'Sakkiz', '+998901112288', false);
INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id, client_id)
SELECT ('b1190000-0000-0000-0000-00000000000' || i)::uuid, 'L' || i, 'c1190000-0000-0000-0000-000000000001', 'd1190000-0000-0000-0000-0000000000a0',
       ('0c119000-0000-0000-0000-00000000000' || i)::uuid
FROM generate_series(1, 8) i;
INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id, client_id) VALUES
  ('b1190000-0000-0000-0000-000000000022', 'L2b', 'c1190000-0000-0000-0000-000000000002', 'd1190000-0000-0000-0000-0000000000b0', '0c119000-0000-0000-0000-000000000002'),
  ('b1190000-0000-0000-0000-000000000044', 'L4b', 'c1190000-0000-0000-0000-000000000001', 'd1190000-0000-0000-0000-0000000000a0', '0c119000-0000-0000-0000-000000000004');

CREATE FUNCTION pg_temp.go(p_lead text, p_stage text, p_dry boolean DEFAULT true, p_phones text[] DEFAULT '{}') RETURNS jsonb LANGUAGE plpgsql AS $f$
DECLARE v bigint;
BEGIN
  UPDATE public.crm_leads SET stage_id = ('d1190000-0000-0000-0000-0000000000' || p_stage)::uuid,
         loss_reason = CASE WHEN p_stage = 'ff' THEN 'Javob bermadi' ELSE loss_reason END
  WHERE id = ('b1190000-0000-0000-0000-0000000000' || p_lead)::uuid;
  SELECT max(id) INTO v FROM public.crm_trigger_runs WHERE lead_id = ('b1190000-0000-0000-0000-0000000000' || p_lead)::uuid;
  UPDATE public.crm_trigger_runs SET status = 'running', attempts = 1, started_at = now() WHERE id = v;
  RETURN public.crm_trigger_execute(v, p_dry, p_phones);
END $f$;
CREATE FUNCTION pg_temp.back(p_lead text) RETURNS void LANGUAGE sql AS $f$
  UPDATE public.crm_leads SET stage_id = CASE WHEN p_lead = '22' THEN 'd1190000-0000-0000-0000-0000000000b0'::uuid ELSE 'd1190000-0000-0000-0000-0000000000a0'::uuid END
  WHERE id = ('b1190000-0000-0000-0000-0000000000' || p_lead)::uuid $f$;
CREATE FUNCTION pg_temp.campaigns(p_lead text) RETURNS int LANGUAGE sql AS $f$
  SELECT count(*)::int FROM public.sms_campaigns c JOIN public.crm_trigger_runs r ON r.id = c.trigger_run_id
  WHERE r.lead_id = ('b1190000-0000-0000-0000-0000000000' || p_lead)::uuid $f$;

DO $$
DECLARE x jsonb; m public.sms_messages; cp public.sms_campaigns;
BEGIN
  -- 1. dry run: done, nothing queued, the feed says so
  x := pg_temp.go('01', 'a1');
  IF x->>'status' IS DISTINCT FROM 'done' OR (x->'result'->>'dry_run')::boolean IS DISTINCT FROM true OR pg_temp.campaigns('01') <> 0
  THEN RAISE EXCEPTION 'TEST 2.1 FAILED (dry run): %', x; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.crm_notes WHERE lead_id = 'b1190000-0000-0000-0000-000000000001' AND kind = 'trigger'
                 AND text = 'Trigger «Bog''lana olmadik»: SMS — sinov rejimi, yuborilmadi') THEN RAISE EXCEPTION 'TEST 2.1 FAILED (feed)'; END IF;

  -- 2. real: one campaign + one message, the approved text byte for byte; a test phone goes even in dry run
  x := pg_temp.go('02', 'a1', false);
  IF x->>'status' IS DISTINCT FROM 'done' OR pg_temp.campaigns('02') <> 1 THEN RAISE EXCEPTION 'TEST 2.2 FAILED (real): %', x; END IF;
  SELECT c.* INTO cp FROM public.sms_campaigns c WHERE c.id = (x->'result'->>'campaign_id')::uuid;
  SELECT m2.* INTO m FROM public.sms_messages m2 WHERE m2.campaign_id = cp.id;
  IF NOT cp.any_hour OR cp.kind IS DISTINCT FROM 'reminder' OR cp.template_id IS DISTINCT FROM '71190000-0000-0000-0000-000000000001'
     OR m.phone IS DISTINCT FROM '+998901112244' OR m.status IS DISTINCT FROM 'queued' OR m.client_id IS DISTINCT FROM '0c119000-0000-0000-0000-000000000002'
     OR m.text IS DISTINCT FROM E'Afsus, sizga bog''lana olmadik :(\nQayta aloqaga chiqing' THEN RAISE EXCEPTION 'TEST 2.2 FAILED (queue rows): % %', to_jsonb(cp), to_jsonb(m); END IF;
  x := pg_temp.go('03', 'a1', true, ARRAY['+998901112255']);
  IF pg_temp.campaigns('03') <> 1 THEN RAISE EXCEPTION 'TEST 2.2 FAILED (test phone in dry run): %', x; END IF;

  -- 3. unusable templates
  UPDATE public.crm_leads SET stage_id = 'd1190000-0000-0000-0000-0000000000a6' WHERE id = 'b1190000-0000-0000-0000-000000000004';
  UPDATE public.sms_templates SET hidden = true WHERE id = '71190000-0000-0000-0000-000000000006';
  UPDATE public.crm_trigger_runs SET status = 'running', attempts = 1, started_at = now()
  WHERE id = (SELECT max(id) FROM public.crm_trigger_runs WHERE lead_id = 'b1190000-0000-0000-0000-000000000004');
  x := public.crm_trigger_execute((SELECT max(id) FROM public.crm_trigger_runs WHERE lead_id = 'b1190000-0000-0000-0000-000000000004'), false, '{}');
  IF x->>'reason' IS DISTINCT FROM 'Shablon yaroqsiz' THEN RAISE EXCEPTION 'TEST 2.3 FAILED (hidden): %', x; END IF;
  x := pg_temp.go('44', 'a4', false);
  IF x->>'reason' IS DISTINCT FROM 'Shablon yaroqsiz' THEN RAISE EXCEPTION 'TEST 2.3 FAILED ({ism}): %', x; END IF;

  -- 4. phone and opt-out
  x := pg_temp.go('05', 'a3', false);
  IF x->>'reason' IS DISTINCT FROM 'Raqam noto''g''ri' THEN RAISE EXCEPTION 'TEST 2.4 FAILED (foreign phone): %', x; END IF;
  x := pg_temp.go('06', 'a3', false);
  IF x->>'reason' IS DISTINCT FROM 'Mijoz SMS''dan voz kechgan' THEN RAISE EXCEPTION 'TEST 2.4 FAILED (opt-out): %', x; END IF;

  -- 5. the same text once per bitim; once per phone a day across voronkalar, important or not
  PERFORM pg_temp.back('02');
  x := pg_temp.go('02', 'a2', false);
  IF x->>'reason' IS DISTINCT FROM 'Bu matn bitimga yuborilgan' THEN RAISE EXCEPTION 'TEST 2.5 FAILED (same bitim): %', x; END IF;
  x := pg_temp.go('22', 'b1', false);
  IF x->>'reason' IS DISTINCT FROM 'Bugun shu raqamga yuborilgan' THEN RAISE EXCEPTION 'TEST 2.5 FAILED (same phone today): %', x; END IF;
END $$;

-- 6. a second ordinary SMS to that number today waits for tomorrow 09:00, then goes
SELECT pg_temp.back('02');
CREATE TEMP TABLE r6 AS SELECT pg_temp.go('02', 'a3', false) AS x;
DO $$
DECLARE r public.crm_trigger_runs; x jsonb;
BEGIN
  SELECT * INTO r FROM public.crm_trigger_runs WHERE lead_id = 'b1190000-0000-0000-0000-000000000002' ORDER BY id DESC LIMIT 1;
  IF r.status IS DISTINCT FROM 'pending' OR r.reason IS DISTINCT FROM 'Kunlik chegara — ertaga 09:00'
     OR r.due_at IS DISTINCT FROM ((now() AT TIME ZONE 'Asia/Tashkent')::date + 1 + time '09:00') AT TIME ZONE 'Asia/Tashkent'
     OR r.attempts <> 0 THEN RAISE EXCEPTION 'TEST 2.6 FAILED (reschedule): %', to_jsonb(r); END IF;
  -- yesterday's send no longer counts
  UPDATE public.crm_trigger_runs SET finished_at = finished_at - interval '1 day'
  WHERE lead_id = 'b1190000-0000-0000-0000-000000000002' AND status = 'done';
  UPDATE public.crm_trigger_runs SET status = 'running', attempts = 1, started_at = now() WHERE id = r.id;
  x := public.crm_trigger_execute(r.id, false, '{}');
  IF x->>'status' IS DISTINCT FROM 'done' THEN RAISE EXCEPTION 'TEST 2.6 FAILED (next day): %', x; END IF;
END $$;

-- 7. per-bitim cap for ordinary SMS; important ones pass
UPDATE public.crm_pipelines SET sms_per_lead_max = 1 WHERE id = 'c1190000-0000-0000-0000-000000000001';
DO $$
DECLARE x jsonb;
BEGIN
  x := pg_temp.go('07', 'a1', false);
  IF x->>'status' IS DISTINCT FROM 'done' THEN RAISE EXCEPTION 'TEST 2.7 FAILED (first): %', x; END IF;
  PERFORM pg_temp.back('07');
  x := pg_temp.go('07', 'a3', false);
  IF x->>'reason' IS DISTINCT FROM 'Bitim bo''yicha chegara (1)' THEN RAISE EXCEPTION 'TEST 2.7 FAILED (cap): %', x; END IF;
  PERFORM pg_temp.back('07');
  x := pg_temp.go('07', 'a5', false);
  IF x->>'status' IS DISTINCT FROM 'done' THEN RAISE EXCEPTION 'TEST 2.7 FAILED (important passes): %', x; END IF;
END $$;
UPDATE public.crm_pipelines SET sms_per_lead_max = 6 WHERE id = 'c1190000-0000-0000-0000-000000000001';

-- 8. the voronka's event is over: no SMS, except a general text in a lost stage
UPDATE public.events SET date = now() - interval '2 days' WHERE id = 'e1190000-0000-0000-0000-000000000001';
DO $$
DECLARE x jsonb;
BEGIN
  x := pg_temp.go('08', 'a3', false);
  IF x->>'reason' IS DISTINCT FROM 'Tadbir o''tgan' THEN RAISE EXCEPTION 'TEST 2.8 FAILED (event over): %', x; END IF;
  x := pg_temp.go('08', 'ff', false);
  IF x->>'status' IS DISTINCT FROM 'done' THEN RAISE EXCEPTION 'TEST 2.8 FAILED (general text in a lost stage): %', x; END IF;
  IF has_function_privilege('authenticated', 'public.crm_trigger_execute(bigint, boolean, text[])', 'execute')
  THEN RAISE EXCEPTION 'TEST 2.9 FAILED (API roles can execute)'; END IF;
END $$;

-- ── Review fixes
-- I-3: what goes out is Eskiz's approved pattern (a moderator may have changed the ERP text); a pattern with
-- placeholders is not a fixed text
INSERT INTO public.sms_templates (id, title, text, pattern, status, kind, eskiz_id) VALUES
  ('71190000-0000-0000-0000-000000000007', 't7', 'ERP dagi nusxa', E'Eskiz tasdiqlagan\nnusxa', 'approved', 'reminder', 911907),
  ('71190000-0000-0000-0000-000000000008', 't8', 'Belgisiz ko''rinadi', 'Salom %w, kutamiz', 'approved', 'reminder', 911908);
INSERT INTO public.crm_stages (id, pipeline_id, name, sort_order) VALUES
  ('d1190000-0000-0000-0000-0000000000a7', 'c1190000-0000-0000-0000-000000000002', 'S7 T7', 2),
  ('d1190000-0000-0000-0000-0000000000a8', 'c1190000-0000-0000-0000-000000000002', 'S8 T8', 3),
  ('d1190000-0000-0000-0000-0000000000a9', 'c1190000-0000-0000-0000-000000000002', 'S9 T1', 4);
INSERT INTO public.crm_triggers (pipeline_id, stage_id, name, event, action, action_cfg, enabled) VALUES
  ('c1190000-0000-0000-0000-000000000002', 'd1190000-0000-0000-0000-0000000000a7', 'T7', 'stage_enter', 'sms', '{"template_id":"71190000-0000-0000-0000-000000000007"}', true),
  ('c1190000-0000-0000-0000-000000000002', 'd1190000-0000-0000-0000-0000000000a8', 'T8', 'stage_enter', 'sms', '{"template_id":"71190000-0000-0000-0000-000000000008"}', true),
  ('c1190000-0000-0000-0000-000000000002', 'd1190000-0000-0000-0000-0000000000a9', 'T1', 'stage_enter', 'sms', '{"template_id":"71190000-0000-0000-0000-000000000001"}', true);
INSERT INTO public.clients (id, full_name, phone) VALUES
  ('0c119000-0000-0000-0000-000000000009', 'Toqqiz', '+998901112299'), ('0c119000-0000-0000-0000-000000000010', 'On', '+998901112210');
INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id, client_id) VALUES
  ('b1190000-0000-0000-0000-000000000009', 'L9', 'c1190000-0000-0000-0000-000000000002', 'd1190000-0000-0000-0000-0000000000b0', '0c119000-0000-0000-0000-000000000009'),
  ('b1190000-0000-0000-0000-000000000010', 'L10', 'c1190000-0000-0000-0000-000000000002', 'd1190000-0000-0000-0000-0000000000b0', '0c119000-0000-0000-0000-000000000010');
CREATE FUNCTION pg_temp.go2(p_lead text, p_stage text, p_dry boolean) RETURNS jsonb LANGUAGE plpgsql AS $f$
DECLARE v bigint;
BEGIN
  UPDATE public.crm_leads SET stage_id = 'd1190000-0000-0000-0000-0000000000b0' WHERE id = ('b1190000-0000-0000-0000-0000000000' || p_lead)::uuid;
  UPDATE public.crm_leads SET stage_id = ('d1190000-0000-0000-0000-0000000000' || p_stage)::uuid WHERE id = ('b1190000-0000-0000-0000-0000000000' || p_lead)::uuid;
  SELECT max(id) INTO v FROM public.crm_trigger_runs WHERE lead_id = ('b1190000-0000-0000-0000-0000000000' || p_lead)::uuid;
  UPDATE public.crm_trigger_runs SET status = 'running', attempts = 1, started_at = now() WHERE id = v;
  RETURN public.crm_trigger_execute(v, p_dry, '{}');
END $f$;
DO $$
DECLARE x jsonb;
BEGIN
  x := pg_temp.go2('09', 'a7', false);
  IF x->>'status' IS DISTINCT FROM 'done' OR (SELECT m.text FROM public.sms_messages m WHERE m.campaign_id = (x->'result'->>'campaign_id')::uuid)
     IS DISTINCT FROM E'Eskiz tasdiqlagan\nnusxa' THEN RAISE EXCEPTION 'TEST R.3 FAILED (Eskiz pattern sent): %', x; END IF;
  x := pg_temp.go2('10', 'a8', false);
  IF x->>'reason' IS DISTINCT FROM 'Shablon yaroqsiz' THEN RAISE EXCEPTION 'TEST R.3 FAILED (pattern with placeholders): %', x; END IF;
  IF EXISTS (SELECT 1 FROM public.trigger_sms_templates('c1190000-0000-0000-0000-000000000002') WHERE id = '71190000-0000-0000-0000-000000000008')
     OR (SELECT text FROM public.trigger_sms_templates('c1190000-0000-0000-0000-000000000002') WHERE id = '71190000-0000-0000-0000-000000000007')
        IS DISTINCT FROM E'Eskiz tasdiqlagan\nnusxa' THEN RAISE EXCEPTION 'TEST R.3 FAILED (picker)'; END IF;
  -- I-1: a dry run doesn't use up the real limits: the same text goes for real afterwards
  x := pg_temp.go2('10', 'a9', true);
  IF (x->'result'->>'dry_run')::boolean IS DISTINCT FROM true THEN RAISE EXCEPTION 'TEST R.1 FAILED (dry run first): %', x; END IF;
  x := pg_temp.go2('10', 'a9', false);
  IF x->>'status' IS DISTINCT FROM 'done' OR (x->'result'->>'campaign_id') IS NULL THEN RAISE EXCEPTION 'TEST R.1 FAILED (dry run counted as sent): %', x; END IF;
END $$;

-- part 3 review I-6: the picker names every copy of a text, so a trigger holding any of them is recognised
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.trigger_sms_templates('c1190000-0000-0000-0000-000000000001') t
                 WHERE t.id = '71190000-0000-0000-0000-000000000001' AND '71190000-0000-0000-0000-000000000011' = ANY (t.ids)) THEN RAISE EXCEPTION 'TEST 3.6 FAILED (twin ids)'; END IF;
END $$;
