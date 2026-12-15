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
