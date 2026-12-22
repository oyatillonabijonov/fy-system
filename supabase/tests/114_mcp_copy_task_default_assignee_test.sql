-- Behavioural tests for migration 114 (tasks.updated_by, pipeline default_assignee_id, copy_crm_lead).
-- THROWAWAY DB only (recipe: CLAUDE.md §5).
\set ON_ERROR_STOP on

\ir _helpers.sql
DO $staff$ BEGIN
  PERFORM pg_temp.make_staff('11400000-0000-0000-0000-000000000001', 'adm114@fy.uz', 'Admin114', 'admin');
  PERFORM pg_temp.make_staff('11400000-0000-0000-0000-000000000002', 's1_114@fy.uz', 'Sotuvchi114A', 'xodim');
  PERFORM pg_temp.make_staff('11400000-0000-0000-0000-000000000003', 's2_114@fy.uz', 'Sotuvchi114B', 'xodim');
  PERFORM pg_temp.make_staff('11400000-0000-0000-0000-000000000004', 'out114@fy.uz', 'Tashqi114', 'xodim');
END $staff$;

INSERT INTO public.user_permissions (user_id, module, can_view, can_edit) VALUES   -- can_edit: sees every bitim (126)
  ('11400000-0000-0000-0000-000000000002', 'sotuv-crmn', true, true),
  ('11400000-0000-0000-0000-000000000003', 'sotuv-crmn', true, true);

INSERT INTO public.crm_pipelines (id, name, sort_order, auto_assign, default_assignee_id) VALUES
  ('a1140000-0000-0000-0000-000000000001', 'P114 Src', -10, false, '11400000-0000-0000-0000-000000000002'),
  ('a1140000-0000-0000-0000-000000000002', 'P114 Dst', -9,  true,  '11400000-0000-0000-0000-000000000003');

INSERT INTO public.crm_stages (id, pipeline_id, name, sort_order, is_won, is_lost) VALUES
  ('b1140000-0000-0000-0000-000000000001', 'a1140000-0000-0000-0000-000000000001', 'Yangi', 0, false, false),
  ('b1140000-0000-0000-0000-000000000002', 'a1140000-0000-0000-0000-000000000001', 'Yutildi', 1, true, false),
  ('b1140000-0000-0000-0000-000000000003', 'a1140000-0000-0000-0000-000000000002', 'Birinchi', 0, false, false),
  ('b1140000-0000-0000-0000-000000000004', 'a1140000-0000-0000-0000-000000000002', 'Ikkinchi', 1, false, false),
  ('b1140000-0000-0000-0000-000000000005', 'a1140000-0000-0000-0000-000000000002', 'Yutqazildi', 2, false, true);

UPDATE public.crm_lead_sources SET pipeline_id = 'a1140000-0000-0000-0000-000000000001', enabled = true WHERE id = 'sayt';
UPDATE public.crm_lead_sources SET pipeline_id = 'a1140000-0000-0000-0000-000000000001', enabled = true WHERE id = 'call';

-- 1. default_assignee_id on site lead & incoming call (missed call task inherits default assignee)
DO $$
DECLARE
  r jsonb;
  l_site uuid;
  l_call uuid;
BEGIN
  r := public.intake_lead('sayt', (SELECT token FROM public.crm_lead_sources WHERE id = 'sayt'), 'Sayt114', '+998901140001', NULL);
  l_site := (r->>'lead_id')::uuid;
  IF (SELECT responsible_user_id FROM public.crm_leads WHERE id = l_site) IS DISTINCT FROM '11400000-0000-0000-0000-000000000002' THEN
    RAISE EXCEPTION 'TEST 1a FAILED: site lead did not get default_assignee_id';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.crm_notes WHERE lead_id = l_site AND kind = 'created' AND text LIKE 'Standart mas''ul biriktirildi:%') THEN
    RAISE EXCEPTION 'TEST 1b FAILED: missing default_assigned feed note';
  END IF;

  PERFORM public.log_pbx_call('pbx-114-1', 'missed', '+998901140002', '100', extract(epoch from now())::bigint, 15, 0, 'NO_ANSWER');
  SELECT lead_id INTO l_call FROM public.crm_calls WHERE uuid = 'pbx-114-1';
  IF (SELECT responsible_user_id FROM public.crm_leads WHERE id = l_call) IS DISTINCT FROM '11400000-0000-0000-0000-000000000002' THEN
    RAISE EXCEPTION 'TEST 1c FAILED: call lead did not get default_assignee_id';
  END IF;
  IF (SELECT assignee_id FROM public.crm_tasks WHERE lead_id = l_call LIMIT 1) IS DISTINCT FROM '11400000-0000-0000-0000-000000000002' THEN
    RAISE EXCEPTION 'TEST 1d FAILED: missed call task did not inherit default_assignee_id';
  END IF;

  -- auto_assign = true with no ticked sellers falls back to default_assignee_id
  r := public.intake_lead('sayt', (SELECT token FROM public.crm_lead_sources WHERE id = 'sayt'), 'AutoEmpty114', '+998901140003', NULL, '{}', '[]', 'a1140000-0000-0000-0000-000000000002');
  IF (SELECT responsible_user_id FROM public.crm_leads WHERE id = (r->>'lead_id')::uuid) IS DISTINCT FROM '11400000-0000-0000-0000-000000000003' THEN
    RAISE EXCEPTION 'TEST 1e FAILED: empty auto_assign did not fall back to default_assignee_id';
  END IF;

  -- auto_assign = true WITH a ticked seller wins over default_assignee_id
  INSERT INTO public.crm_pipeline_sellers (pipeline_id, user_id) VALUES ('a1140000-0000-0000-0000-000000000002', '11400000-0000-0000-0000-000000000002');
  r := public.intake_lead('sayt', (SELECT token FROM public.crm_lead_sources WHERE id = 'sayt'), 'AutoWins114', '+998901140004', NULL, '{}', '[]', 'a1140000-0000-0000-0000-000000000002');
  IF (SELECT responsible_user_id FROM public.crm_leads WHERE id = (r->>'lead_id')::uuid) IS DISTINCT FROM '11400000-0000-0000-0000-000000000002' THEN
    RAISE EXCEPTION 'TEST 1f FAILED: round-robin did not beat default_assignee_id';
  END IF;

  -- deactivated default_assignee_id is skipped
  UPDATE public.profiles SET is_active = false WHERE id = '11400000-0000-0000-0000-000000000002';
  r := public.intake_lead('sayt', (SELECT token FROM public.crm_lead_sources WHERE id = 'sayt'), 'InactiveDef114', '+998901140005', NULL);
  IF (SELECT responsible_user_id FROM public.crm_leads WHERE id = (r->>'lead_id')::uuid) IS NOT NULL THEN
    RAISE EXCEPTION 'TEST 1g FAILED: inactive default_assignee_id assigned';
  END IF;
  UPDATE public.profiles SET is_active = true WHERE id = '11400000-0000-0000-0000-000000000002';
  RAISE NOTICE 'TEST 1 ok: default_assignee_id + round-robin priority';
END $$;

-- 2. tasks.updated_by + crm_pipelines.updated_by + copy_crm_lead permissions & behavior
INSERT INTO public.tasks (id, title) VALUES ('c1140000-0000-0000-0000-000000000001', 'Task 114');
INSERT INTO public.clients (id, full_name, phone) VALUES
  ('d1140000-0000-0000-0000-000000000001', 'Mijoz114', '+998901140010');
INSERT INTO public.crm_leads (id, pipeline_id, stage_id, client_id, name, price, source, responsible_user_id, fields, attribution, lead_score, qualified, capi)
VALUES (
  'e1140000-0000-0000-0000-000000000001',
  'a1140000-0000-0000-0000-000000000001',
  'b1140000-0000-0000-0000-000000000002',
  'd1140000-0000-0000-0000-000000000001',
  'Asl Bitim 114',
  2500000,
  'sayt',
  '11400000-0000-0000-0000-000000000002',
  '[{"k":"Lavozim","v":"Direktor"}]'::jsonb,
  '{"utm_source":"ig","utm_campaign":"cmp1"}'::jsonb,
  6,
  true,
  '{"event_id":"ev114"}'::jsonb
);

GRANT USAGE ON SCHEMA public TO authenticated;
SET ROLE authenticated;

-- Staff without sotuv-crmn cannot call copy_crm_lead, can edit tasks (records updated_by), cannot edit pipeline
SELECT set_config('request.jwt.claim.sub', '11400000-0000-0000-0000-000000000004', false);
DO $$ BEGIN
  BEGIN
    PERFORM public.copy_crm_lead('e1140000-0000-0000-0000-000000000001', 'a1140000-0000-0000-0000-000000000002');
    RAISE EXCEPTION 'TEST 2a FAILED: outsider copied lead';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;

  UPDATE public.tasks SET title = 'Task 114 edited' WHERE id = 'c1140000-0000-0000-0000-000000000001';
  IF (SELECT updated_by FROM public.tasks WHERE id = 'c1140000-0000-0000-0000-000000000001') IS DISTINCT FROM '11400000-0000-0000-0000-000000000004' THEN
    RAISE EXCEPTION 'TEST 2b FAILED: tasks.updated_by not recorded';
  END IF;

  UPDATE public.crm_pipelines SET default_assignee_id = NULL WHERE id = 'a1140000-0000-0000-0000-000000000001';
END $$;

-- Non-admin seller (can read pipelines) cannot edit default_assignee_id
SELECT set_config('request.jwt.claim.sub', '11400000-0000-0000-0000-000000000002', false);
DO $$ BEGIN
  UPDATE public.crm_pipelines SET default_assignee_id = NULL WHERE id = 'a1140000-0000-0000-0000-000000000001';
  IF (SELECT default_assignee_id FROM public.crm_pipelines WHERE id = 'a1140000-0000-0000-0000-000000000001') IS DISTINCT FROM '11400000-0000-0000-0000-000000000002' THEN
    RAISE EXCEPTION 'TEST 2c FAILED: non-admin cleared default_assignee_id';
  END IF;
END $$;

-- Admin updates pipeline -> updated_by recorded
SELECT set_config('request.jwt.claim.sub', '11400000-0000-0000-0000-000000000001', false);
DO $$ BEGIN
  UPDATE public.crm_pipelines SET default_assignee_id = '11400000-0000-0000-0000-000000000004' WHERE id = 'a1140000-0000-0000-0000-000000000001';
  IF (SELECT updated_by FROM public.crm_pipelines WHERE id = 'a1140000-0000-0000-0000-000000000001') IS DISTINCT FROM '11400000-0000-0000-0000-000000000001' THEN
    RAISE EXCEPTION 'TEST 2d FAILED: crm_pipelines.updated_by not recorded';
  END IF;
END $$;

-- Seller copies lead into target pipeline
SELECT set_config('request.jwt.claim.sub', '11400000-0000-0000-0000-000000000003', false);
DO $$
DECLARE
  res jsonb;
  dup jsonb;
  new_id uuid;
  new_row public.crm_leads;
  old_row public.crm_leads;
BEGIN
  res := public.copy_crm_lead('e1140000-0000-0000-0000-000000000001', 'a1140000-0000-0000-0000-000000000002', NULL, NULL, 'Birinchi izoh');
  IF res->>'status' <> 'created' THEN RAISE EXCEPTION 'TEST 3a FAILED: %', res; END IF;
  new_id := (res->>'lead_id')::uuid;
  SELECT * INTO new_row FROM public.crm_leads WHERE id = new_id;
  SELECT * INTO old_row FROM public.crm_leads WHERE id = 'e1140000-0000-0000-0000-000000000001';

  IF new_row.price <> 0 OR new_row.stage_id <> 'b1140000-0000-0000-0000-000000000003'
     OR new_row.responsible_user_id <> '11400000-0000-0000-0000-000000000002'
     OR new_row.created_by <> '11400000-0000-0000-0000-000000000003'
     OR new_row.lead_score <> 6 OR new_row.qualified IS DISTINCT FROM true OR new_row.capi IS NOT NULL
     OR new_row.fields <> old_row.fields OR new_row.attribution <> old_row.attribution THEN
    RAISE EXCEPTION 'TEST 3b FAILED: copied lead fields mismatch %', row_to_json(new_row);
  END IF;

  -- original untouched
  IF old_row.price <> 2500000 OR old_row.stage_id <> 'b1140000-0000-0000-0000-000000000002' THEN
    RAISE EXCEPTION 'TEST 3c FAILED: source lead mutated';
  END IF;
  IF (SELECT count(*) FROM public.crm_notes WHERE lead_id = old_row.id AND kind = 'note') <> 0 THEN
    RAISE EXCEPTION 'TEST 3d FAILED: note added to source lead';
  END IF;

  -- new lead has created + note in order
  IF (SELECT string_agg(kind, ',' ORDER BY created_at) FROM public.crm_notes WHERE lead_id = new_id) <> 'created,note' THEN
    RAISE EXCEPTION 'TEST 3e FAILED: feed order on new lead';
  END IF;
  IF (SELECT created_by FROM public.crm_notes WHERE lead_id = new_id AND kind = 'note') <> '11400000-0000-0000-0000-000000000003' THEN
    RAISE EXCEPTION 'TEST 3f FAILED: note created_by mismatch';
  END IF;

  -- duplicate check skips second copy
  dup := public.copy_crm_lead('e1140000-0000-0000-0000-000000000001', 'a1140000-0000-0000-0000-000000000002');
  IF dup->>'status' <> 'skipped' OR (dup->>'existing_lead_id')::uuid <> new_id THEN
    RAISE EXCEPTION 'TEST 3g FAILED: duplicate not skipped %', dup;
  END IF;

  -- closed target stage rejected
  BEGIN
    PERFORM public.copy_crm_lead('e1140000-0000-0000-0000-000000000001', 'a1140000-0000-0000-0000-000000000002', 'b1140000-0000-0000-0000-000000000005');
    RAISE EXCEPTION 'TEST 3h FAILED: closed stage allowed';
  EXCEPTION WHEN check_violation THEN NULL; END;

  RAISE NOTICE 'TEST 3 ok: copy_crm_lead';
END $$;

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '', false);

-- No Meta CAPI event queued for copied lead (capi was cleared)
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.meta_events_log WHERE lead_id <> 'e1140000-0000-0000-0000-000000000001'
             AND lead_id IN (SELECT id FROM public.crm_leads WHERE client_id = 'd1140000-0000-0000-0000-000000000001')) THEN
    RAISE EXCEPTION 'TEST 4 FAILED: meta event queued for copied lead';
  END IF;
  -- Deleting staff clears default_assignee_id
  DELETE FROM public.profiles WHERE id = '11400000-0000-0000-0000-000000000004';
  IF (SELECT default_assignee_id FROM public.crm_pipelines WHERE id = 'a1140000-0000-0000-0000-000000000001') IS NOT NULL THEN
    RAISE EXCEPTION 'TEST 5 FAILED: deleting profile did not clear default_assignee_id';
  END IF;
  RAISE NOTICE '114: all tests passed';
END $$;
