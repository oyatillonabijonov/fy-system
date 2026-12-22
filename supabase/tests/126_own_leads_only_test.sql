-- 126: a seller sees only their own bitimlar, on every path; admins and "Hamma bitimlar" see all; the round robin
\set ON_ERROR_STOP on
BEGIN;
\ir _helpers.sql
SELECT pg_temp.make_staff('a1260000-0000-0000-0000-000000000001', 'admin126@t.uz', 'Admin', 'admin');
SELECT pg_temp.make_staff('a1260000-0000-0000-0000-000000000002', 'z126@t.uz', 'Zuhra', 'manager');
SELECT pg_temp.make_staff('a1260000-0000-0000-0000-000000000003', 's126@t.uz', 'Shoxrux', 'manager');
SELECT pg_temp.make_staff('a1260000-0000-0000-0000-000000000004', 'al126@t.uz', 'Alimardon', 'manager');
SELECT pg_temp.make_staff('a1260000-0000-0000-0000-000000000005', 'd126@t.uz', 'Dashboardchi', 'xodim');
INSERT INTO public.user_permissions (user_id, module, can_view, can_edit)
SELECT u::uuid, m, true, (m = 'sotuv-crmn' AND u LIKE '%4')
FROM unnest(ARRAY['a1260000-0000-0000-0000-000000000002', 'a1260000-0000-0000-0000-000000000003', 'a1260000-0000-0000-0000-000000000004']) u,
     unnest(ARRAY['sotuv-crmn', 'dashboard', 'mijozlar', 'sms', 'tadbirlar']) m;
INSERT INTO public.user_permissions (user_id, module, can_view) VALUES ('a1260000-0000-0000-0000-000000000005', 'dashboard', true);

INSERT INTO public.crm_pipelines (id, name) VALUES ('c1260000-0000-0000-0000-000000000001', 'P126');
INSERT INTO public.crm_stages (id, pipeline_id, name, sort_order, is_won, is_lost, ask_call_result) VALUES
  ('d1260000-0000-0000-0000-000000000001', 'c1260000-0000-0000-0000-000000000001', 'Yangi', 0, false, false, false),
  ('d1260000-0000-0000-0000-000000000002', 'c1260000-0000-0000-0000-000000000001', 'Qayta', 1, false, false, true),
  ('d1260000-0000-0000-0000-000000000003', 'c1260000-0000-0000-0000-000000000001', 'Yutildi', 2, true, false, false);
INSERT INTO public.clients (id, full_name, phone, source) VALUES
  ('b1260000-0000-0000-0000-000000000001', 'Z mijoz', '+998901260001', 'sotuv'),
  ('b1260000-0000-0000-0000-000000000002', 'S mijoz', '+998901260002', 'sotuv'),
  ('b1260000-0000-0000-0000-000000000003', 'Egasiz', '+998901260003', 'sotuv'),
  ('b1260000-0000-0000-0000-000000000004', 'Umumiy mijoz', '+998901260004', 'manual');
INSERT INTO public.crm_leads (id, name, pipeline_id, stage_id, client_id, responsible_user_id, created_by) VALUES
  ('e1260000-0000-0000-0000-000000000001', 'Z lid', 'c1260000-0000-0000-0000-000000000001', 'd1260000-0000-0000-0000-000000000001', 'b1260000-0000-0000-0000-000000000001', 'a1260000-0000-0000-0000-000000000002', NULL),
  ('e1260000-0000-0000-0000-000000000002', 'S lid', 'c1260000-0000-0000-0000-000000000001', 'd1260000-0000-0000-0000-000000000001', 'b1260000-0000-0000-0000-000000000002', 'a1260000-0000-0000-0000-000000000003', NULL),
  ('e1260000-0000-0000-0000-000000000003', 'Egasiz lid', 'c1260000-0000-0000-0000-000000000001', 'd1260000-0000-0000-0000-000000000001', 'b1260000-0000-0000-0000-000000000003', NULL, 'a1260000-0000-0000-0000-000000000001');
INSERT INTO public.crm_notes (lead_id, kind, text) SELECT id, 'note', 'izoh ' || name FROM public.crm_leads WHERE id::text LIKE 'e126%';
INSERT INTO public.crm_tasks (lead_id, kind, text, due_date, assignee_id) SELECT id, 'call', 'vazifa ' || name, now() - interval '1 hour', responsible_user_id FROM public.crm_leads WHERE id::text LIKE 'e126%';
INSERT INTO public.crm_calls (uuid, direction, phone, started_at, duration, talk_time, staff_id, lead_id, client_id) VALUES
  ('call126z', 'out', '+998901260001', now(), 60, 50, 'a1260000-0000-0000-0000-000000000002', 'e1260000-0000-0000-0000-000000000001', 'b1260000-0000-0000-0000-000000000001'),
  ('call126s', 'out', '+998901260002', now(), 60, 50, 'a1260000-0000-0000-0000-000000000003', 'e1260000-0000-0000-0000-000000000002', 'b1260000-0000-0000-0000-000000000002'),
  ('call126m', 'in',  '+998901260002', now(), 60, 0,  NULL, 'e1260000-0000-0000-0000-000000000002', 'b1260000-0000-0000-0000-000000000002'),
  ('call126n', 'in',  '+998901269999', now(), 60, 0,  NULL, NULL, NULL);
INSERT INTO public.crm_call_analyses (call_uuid, status, score) VALUES ('call126z', 'done', 80), ('call126s', 'done', 40);
INSERT INTO public.sms_campaigns (id, kind, text) VALUES ('f1260000-0000-0000-0000-000000000001', 'reminder', 'S ga');
INSERT INTO public.sms_messages (campaign_id, client_id, phone, text, status) VALUES ('f1260000-0000-0000-0000-000000000001', 'b1260000-0000-0000-0000-000000000002', '+998901260002', 'S ga', 'sent');
INSERT INTO public.telegram_accounts (id, title) VALUES ('91260000-0000-0000-0000-000000000001', 'T');
INSERT INTO public.tg_chats (id, account_id, tg_user_id, access_hash, title, lead_id, client_id) VALUES
  ('81260000-0000-0000-0000-000000000001', '91260000-0000-0000-0000-000000000001', 1261, '1', 'S chat', 'e1260000-0000-0000-0000-000000000002', 'b1260000-0000-0000-0000-000000000002');
INSERT INTO public.tg_messages (chat_id, tg_msg_id, direction, text) VALUES ('81260000-0000-0000-0000-000000000001', 1, 'in', 'salom');
INSERT INTO public.webhook_logs (source, raw_body) VALUES ('sayt', '{"phone": "+998901260002"}');

CREATE FUNCTION pg_temp.be(n int) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v text := 'a1260000-0000-0000-0000-00000000000' || n;
BEGIN
  PERFORM set_config('request.jwt.claim.sub', v, true), set_config('request.jwt.claims', json_build_object('sub', v, 'role', 'authenticated')::text, true);
END $$;
CREATE FUNCTION pg_temp.eq(what text, got anyelement, want anyelement) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF got IS DISTINCT FROM want THEN RAISE EXCEPTION '%: % (kutilgan %)', what, got, want; END IF; END $$;
CREATE FUNCTION pg_temp.refused(what text, q text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN EXECUTE q; EXCEPTION WHEN no_data_found OR insufficient_privilege OR raise_exception THEN RETURN; END;
  RAISE EXCEPTION '% — o''tib ketdi', what;
END $$;
-- what one person sees of the fixtures
CREATE FUNCTION pg_temp.seen() RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object(
    'leads', (SELECT count(*) FROM public.crm_leads WHERE id::text LIKE 'e126%'),
    'clients', (SELECT count(*) FROM public.clients WHERE id::text LIKE 'b126%'),
    'notes', (SELECT count(*) FROM public.crm_notes WHERE lead_id::text LIKE 'e126%' AND kind = 'note'),
    'tasks', (SELECT count(*) FROM public.crm_tasks WHERE lead_id::text LIKE 'e126%'),
    'entries', (SELECT count(*) FROM public.crm_lead_stage_entries WHERE lead_id::text LIKE 'e126%'),
    'calls', (SELECT count(*) FROM public.crm_calls WHERE uuid LIKE 'call126%'),
    'analyses', (SELECT count(*) FROM public.crm_call_analyses WHERE call_uuid LIKE 'call126%'),
    'sms', (SELECT count(*) FROM public.sms_messages WHERE phone LIKE '+99890126%'),
    'campaigns', (SELECT count(*) FROM public.sms_campaigns WHERE id::text LIKE 'f126%'),
    'chats', (SELECT count(*) FROM public.tg_chats WHERE id::text LIKE '8126%'), 'messages', (SELECT count(*) FROM public.tg_messages WHERE chat_id::text LIKE '8126%'),
    'raw', (SELECT count(*) FROM public.webhook_logs WHERE raw_body->>'phone' = '+998901260002'),
    'dash_new', public.sales_dashboard(current_date - 1, current_date + 1, 'c1260000-0000-0000-0000-000000000001')->'kpi'->'new',
    'dash_sellers', jsonb_array_length(public.sales_dashboard(current_date - 1, current_date + 1, 'c1260000-0000-0000-0000-000000000001')->'sellers'),
    'dash_missed', (SELECT count(*) FROM jsonb_array_elements(public.sales_dashboard(current_date - 1, current_date + 1)->'attention'->'missed_unanswered') m WHERE m->>'phone' = '+998901260002'),
    'insights', public.sales_insights(current_date - 1, current_date + 1, 'c1260000-0000-0000-0000-000000000001')->'quality'->'leads',
    'stats', jsonb_array_length(public.call_analysis_stats(current_date - 1, current_date + 1)->'sellers'))
$$;
SET LOCAL ROLE authenticated;

-- 1. who sees what
SELECT pg_temp.be(2);
SELECT pg_temp.eq('Zuhra', pg_temp.seen(), '{"leads":1,"clients":2,"notes":1,"tasks":1,"entries":1,"calls":2,"analyses":1,"sms":0,"campaigns":0,"chats":0,"messages":0,"raw":0,"dash_new":1,"dash_sellers":1,"dash_missed":0,"insights":1,"stats":1}'::jsonb);
SELECT pg_temp.be(3);
SELECT pg_temp.eq('Shoxrux', pg_temp.seen(), '{"leads":1,"clients":2,"notes":1,"tasks":1,"entries":1,"calls":3,"analyses":1,"sms":1,"campaigns":1,"chats":1,"messages":1,"raw":0,"dash_new":1,"dash_sellers":1,"dash_missed":1,"insights":1,"stats":1}'::jsonb);
SELECT pg_temp.be(4);
SELECT pg_temp.eq('Alimardon', pg_temp.seen(), '{"leads":3,"clients":4,"notes":3,"tasks":3,"entries":3,"calls":4,"analyses":2,"sms":1,"campaigns":1,"chats":1,"messages":1,"raw":0,"dash_new":3,"dash_sellers":2,"dash_missed":1,"insights":3,"stats":2}'::jsonb);
SELECT pg_temp.be(1);
SELECT pg_temp.eq('Admin', pg_temp.seen(), '{"leads":3,"clients":4,"notes":3,"tasks":3,"entries":3,"calls":4,"analyses":2,"sms":1,"campaigns":1,"chats":1,"messages":1,"raw":1,"dash_new":3,"dash_sellers":2,"dash_missed":1,"insights":3,"stats":2}'::jsonb);
SELECT pg_temp.be(5);   -- the Dashboard without Sotuv: the whole picture, as before
SELECT pg_temp.eq('Dashboard', public.sales_dashboard(current_date - 1, current_date + 1, 'c1260000-0000-0000-0000-000000000001')->'kpi'->'new', '3'::jsonb);

-- 2. nothing can be done to another seller's bitim, whichever way it is called
SELECT pg_temp.be(2);
UPDATE public.crm_leads SET responsible_user_id = auth.uid(), name = 'o''g''irlandi' WHERE id = 'e1260000-0000-0000-0000-000000000002';
SELECT pg_temp.refused('set_lead_owner', $q$SELECT public.set_lead_owner('e1260000-0000-0000-0000-000000000002', 'a1260000-0000-0000-0000-000000000002')$q$);
SELECT pg_temp.refused('egasiz lidni olish', $q$SELECT public.set_lead_owner('e1260000-0000-0000-0000-000000000003', 'a1260000-0000-0000-0000-000000000002')$q$);
SELECT pg_temp.refused('move', $q$SELECT public.move_lead_with_call_result('e1260000-0000-0000-0000-000000000002', 'd1260000-0000-0000-0000-000000000002', 'no_answer')$q$);
SELECT pg_temp.refused('record', $q$SELECT public.record_call_result('e1260000-0000-0000-0000-000000000002', 'no_answer')$q$);
SELECT pg_temp.refused('next step', $q$SELECT public.set_next_step('e1260000-0000-0000-0000-000000000002', now() + interval '1 day')$q$);
SELECT pg_temp.refused('merge', $q$SELECT public.merge_crm_leads('e1260000-0000-0000-0000-000000000001', 'e1260000-0000-0000-0000-000000000002')$q$);
-- (this image crashes on a call without EXECUTE, so the grant itself is checked)
SELECT pg_temp.eq('close', has_function_privilege('authenticated', 'public.close_crm_lead_won(uuid)', 'execute'), false);
SELECT pg_temp.refused('anketa', $q$SELECT public.client_profile_link('b1260000-0000-0000-0000-000000000002')$q$);
SELECT pg_temp.refused('client id bilan bitim', $q$SELECT public.create_crm_lead('c1260000-0000-0000-0000-000000000001', 'd1260000-0000-0000-0000-000000000001', '', 'b1260000-0000-0000-0000-000000000002')$q$);
SELECT pg_temp.refused('izoh', $q$INSERT INTO public.crm_notes (lead_id, text, created_by) VALUES ('e1260000-0000-0000-0000-000000000002', 'x', auth.uid())$q$);
SELECT pg_temp.refused('vazifa', $q$INSERT INTO public.crm_tasks (lead_id, kind, text, due_date, created_by) VALUES ('e1260000-0000-0000-0000-000000000002', 'call', 'x', now(), auth.uid())$q$);
SELECT pg_temp.eq('copy', public.copy_crm_lead('e1260000-0000-0000-0000-000000000002', 'c1260000-0000-0000-0000-000000000001')->>'reason', 'Bitim topilmadi');
UPDATE public.clients SET full_name = 'x' WHERE id = 'b1260000-0000-0000-0000-000000000002';

-- 3. what they could do before with their own still works
UPDATE public.crm_leads SET price = 5 WHERE id = 'e1260000-0000-0000-0000-000000000001';
SELECT public.move_lead_with_call_result('e1260000-0000-0000-0000-000000000001', 'd1260000-0000-0000-0000-000000000002', 'no_answer');
INSERT INTO public.crm_notes (lead_id, text, created_by) VALUES ('e1260000-0000-0000-0000-000000000001', 'meniki', auth.uid());
INSERT INTO public.clients (full_name, phone) VALUES ('Yangi', '+998901260010') RETURNING id;
SELECT pg_temp.eq('boshqa sotuvchida', public.phone_with_other_seller('90 126 00 02'), true);
SELECT pg_temp.eq('o''zida', public.phone_with_other_seller('+998901260001'), false);
-- + Bitim: a new number; and a number another seller holds (the same client, no second card), always the author's own
CREATE TEMP TABLE made AS SELECT
  public.create_crm_lead('c1260000-0000-0000-0000-000000000001', 'd1260000-0000-0000-0000-000000000001', '', NULL, 'Yangi odam', '901260011', 0, 'manual', 'a1260000-0000-0000-0000-000000000003') AS a,
  public.create_crm_lead('c1260000-0000-0000-0000-000000000001', 'd1260000-0000-0000-0000-000000000001', '', NULL, 'Boshqa ism', '901260002') AS b;
SELECT pg_temp.eq('yangi bitim', (SELECT l.name || '/' || (l.responsible_user_id = auth.uid()) || '/' || (l.created_by = auth.uid()) FROM public.crm_leads l JOIN made ON l.id = made.a), 'Yangi odam/true/true');
SELECT pg_temp.eq('mavjud mijozga', (SELECT client_id FROM public.crm_leads l JOIN made ON l.id = made.b), 'b1260000-0000-0000-0000-000000000002'::uuid);

-- 4. handed over: gone from the old one, with its open tasks at the new one
SELECT public.set_lead_owner('e1260000-0000-0000-0000-000000000001', 'a1260000-0000-0000-0000-000000000003');
SELECT pg_temp.eq('eskisida', (SELECT count(*) FROM public.crm_leads WHERE id = 'e1260000-0000-0000-0000-000000000001'), 0::bigint);
SELECT pg_temp.eq('eskisida mijoz', (SELECT count(*) FROM public.clients WHERE id = 'b1260000-0000-0000-0000-000000000001'), 0::bigint);
SELECT pg_temp.be(3);
SELECT pg_temp.eq('yangisida', (SELECT count(*) FROM public.crm_leads WHERE id = 'e1260000-0000-0000-0000-000000000001'), 1::bigint);
SELECT pg_temp.eq('vazifasi bilan', (SELECT count(*) FROM public.crm_tasks WHERE lead_id = 'e1260000-0000-0000-0000-000000000001' AND NOT is_done AND assignee_id = auth.uid()), 1::bigint);

RESET ROLE;
SELECT pg_temp.eq('S lid joyida', (SELECT name || '/' || (responsible_user_id = 'a1260000-0000-0000-0000-000000000003') FROM public.crm_leads WHERE id = 'e1260000-0000-0000-0000-000000000002'), 'S lid/true');
SELECT pg_temp.eq('S mijoz joyida', (SELECT full_name FROM public.clients WHERE id = 'b1260000-0000-0000-0000-000000000002'), 'S mijoz');

-- 5. the round robin: Zuhra, Zuhra, Shoxrux — in that order, whatever is deleted; a switched-off seller is stepped over
SELECT set_config('request.jwt.claim.sub', '', true), set_config('request.jwt.claims', '', true),
       set_config('fy.bulk', 'off', true);   -- copy_crm_lead above switched the triggers off for this transaction
UPDATE public.crm_pipelines SET triggers_enabled = true, triggers_on_at = now() WHERE id = 'c1260000-0000-0000-0000-000000000001';
INSERT INTO public.crm_triggers (id, pipeline_id, stage_id, name, event, action, action_cfg, enabled) VALUES
  ('71260000-0000-0000-0000-000000000001', 'c1260000-0000-0000-0000-000000000001', 'd1260000-0000-0000-0000-000000000001', 'Navbat', 'stage_create', 'owner_set',
   '{"mode":"round_robin","users":["a1260000-0000-0000-0000-000000000002","a1260000-0000-0000-0000-000000000002","a1260000-0000-0000-0000-000000000003"]}', true);
CREATE FUNCTION pg_temp.lids(n int, p_drop boolean DEFAULT false) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v uuid; r bigint; v_out text := '';
BEGIN
  FOR i IN 1..n LOOP
    INSERT INTO public.crm_leads (name, pipeline_id, stage_id) VALUES ('nav', 'c1260000-0000-0000-0000-000000000001', 'd1260000-0000-0000-0000-000000000001') RETURNING id INTO v;
    FOR r IN SELECT public.crm_trigger_claim(20) LOOP PERFORM public.crm_trigger_execute(r); END LOOP;
    v_out := v_out || COALESCE((SELECT left(p.full_name, 1) FROM public.crm_leads l JOIN public.profiles p ON p.id = l.responsible_user_id WHERE l.id = v), '-');
    IF p_drop THEN DELETE FROM public.crm_leads WHERE id = v; END IF;
  END LOOP;
  RETURN v_out;
END $$;
SELECT pg_temp.eq('6 ta lid', pg_temp.lids(6), 'ZZSZZS');
SELECT pg_temp.eq('o''chirilgan lidlar', pg_temp.lids(4, true), 'ZZSZ');
SELECT pg_temp.eq('davomi', pg_temp.lids(3), 'ZSZ');
UPDATE public.profiles SET is_active = false WHERE id = 'a1260000-0000-0000-0000-000000000003';
SELECT pg_temp.eq('faol emas', pg_temp.lids(3), 'ZZZ');
UPDATE public.profiles SET is_active = true WHERE id = 'a1260000-0000-0000-0000-000000000003';
UPDATE public.crm_triggers SET action_cfg = '{"mode":"round_robin","users":["a1260000-0000-0000-0000-000000000003","a1260000-0000-0000-0000-000000000002"]}' WHERE id = '71260000-0000-0000-0000-000000000001';
SELECT pg_temp.eq('yangi ro''yxat', pg_temp.lids(3), 'SZS');
ROLLBACK;
