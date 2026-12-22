-- 126 — A seller sees only their own bitimlar; the round robin follows its list
--
-- Asked by Nuriddin 2026-12-22: two sellers saw each other's leads. Who is limited: a person with the Sotuv module who
-- is neither an admin nor allowed "Hamma bitimlar" (user_permissions.can_edit of 'sotuv-crmn', free until now). The rule is
-- own_leads_only() + restrictive policies on top of the old ones, so it holds on every path that reads as the user: the
-- web, a direct API call, realtime, the Claude connector. SECURITY DEFINER functions pass by policies: each says it itself.
-- Customers (Mijozlar, 077) stay common; a person who is only a lead is seen by the seller who holds them.

BEGIN;

-- ═══ 1. The rule ═══════════════════════════════════════════════════════════════════════════════════════════
CREATE OR REPLACE FUNCTION public.own_leads_only(p_user uuid DEFAULT auth.uid())
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT public.has_permission(p_user, 'sotuv-crmn') AND NOT public.is_admin(p_user)
    AND NOT EXISTS (SELECT 1 FROM public.user_permissions WHERE user_id = p_user AND module = 'sotuv-crmn' AND can_view AND can_edit)
$$;

CREATE OR REPLACE FUNCTION public.can_see_lead(p_lead uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT NOT public.own_leads_only() OR EXISTS (SELECT 1 FROM public.crm_leads WHERE id = p_lead AND responsible_user_id = auth.uid())
$$;

CREATE OR REPLACE FUNCTION public.require_lead(p_lead uuid)
RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NOT public.can_see_lead(p_lead) THEN RAISE EXCEPTION 'Bitim topilmadi' USING ERRCODE = 'no_data_found'; END IF;
END $$;

-- A customer, a person with no bitim at all, or one of the reader's own
CREATE OR REPLACE FUNCTION public.client_visible(c public.clients)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT NOT public.own_leads_only() OR public.is_customer(c)
    OR NOT EXISTS (SELECT 1 FROM public.crm_leads WHERE client_id = c.id)
    OR EXISTS (SELECT 1 FROM public.crm_leads WHERE client_id = c.id AND responsible_user_id = auth.uid())
$$;

REVOKE ALL ON FUNCTION public.own_leads_only(uuid), public.can_see_lead(uuid), public.require_lead(uuid), public.client_visible(public.clients) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.own_leads_only(uuid), public.can_see_lead(uuid), public.client_visible(public.clients) TO authenticated;

-- Alimardon Abdukarimov sees everything (the head of sales); no such row on a test database
UPDATE public.user_permissions SET can_edit = true
WHERE user_id = '36d99f5a-86c3-4340-9887-f1069df54968' AND module = 'sotuv-crmn';

-- ═══ 2. Tables ═════════════════════════════════════════════════════════════════════════════════════════════
DROP POLICY IF EXISTS "own leads only" ON public.crm_leads;
CREATE POLICY "own leads only" ON public.crm_leads AS RESTRICTIVE FOR ALL TO authenticated
  USING ((SELECT NOT public.own_leads_only()) OR responsible_user_id = auth.uid());
DROP POLICY IF EXISTS "own leads only" ON public.clients;
CREATE POLICY "own leads only" ON public.clients AS RESTRICTIVE FOR ALL TO authenticated
  USING ((SELECT NOT public.own_leads_only()) OR public.client_visible(clients));
-- Below, the subqueries run under the reader's own policies, so "their bitimlar" is decided in one place (crm_leads / clients)
DROP POLICY IF EXISTS "own leads only" ON public.crm_notes;
CREATE POLICY "own leads only" ON public.crm_notes AS RESTRICTIVE FOR ALL TO authenticated
  USING ((SELECT NOT public.own_leads_only()) OR lead_id IN (SELECT id FROM public.crm_leads));
DROP POLICY IF EXISTS "own leads only" ON public.crm_tasks;
CREATE POLICY "own leads only" ON public.crm_tasks AS RESTRICTIVE FOR ALL TO authenticated
  USING ((SELECT NOT public.own_leads_only()) OR lead_id IN (SELECT id FROM public.crm_leads));
DROP POLICY IF EXISTS "own leads only" ON public.crm_call_results;
CREATE POLICY "own leads only" ON public.crm_call_results AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT NOT public.own_leads_only()) OR lead_id IN (SELECT id FROM public.crm_leads));
DROP POLICY IF EXISTS "own leads only" ON public.crm_lead_stage_entries;
CREATE POLICY "own leads only" ON public.crm_lead_stage_entries AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT NOT public.own_leads_only()) OR lead_id IN (SELECT id FROM public.crm_leads));
DROP POLICY IF EXISTS "own leads only" ON public.crm_trigger_runs;
CREATE POLICY "own leads only" ON public.crm_trigger_runs AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT NOT public.own_leads_only()) OR lead_id IS NULL OR lead_id IN (SELECT id FROM public.crm_leads));
-- calls: on their bitimlar, their own, and a number nobody works with yet (no bitim, nobody answered)
DROP POLICY IF EXISTS "own leads only" ON public.crm_calls;
CREATE POLICY "own leads only" ON public.crm_calls AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT NOT public.own_leads_only()) OR lead_id IN (SELECT id FROM public.crm_leads) OR staff_id = auth.uid()
         OR (lead_id IS NULL AND staff_id IS NULL AND (client_id IS NULL OR client_id IN (SELECT id FROM public.clients))));
DROP POLICY IF EXISTS "own leads only" ON public.crm_call_analyses;
CREATE POLICY "own leads only" ON public.crm_call_analyses AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT NOT public.own_leads_only()) OR call_uuid IN (SELECT uuid FROM public.crm_calls));
DROP POLICY IF EXISTS "own leads only" ON public.tg_chats;
CREATE POLICY "own leads only" ON public.tg_chats AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT NOT public.own_leads_only()) OR lead_id IN (SELECT id FROM public.crm_leads) OR (lead_id IS NULL AND client_id IN (SELECT id FROM public.clients)));
DROP POLICY IF EXISTS "own leads only" ON public.tg_messages;
CREATE POLICY "own leads only" ON public.tg_messages AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT NOT public.own_leads_only()) OR chat_id IN (SELECT id FROM public.tg_chats));
DROP POLICY IF EXISTS "own leads only" ON public.tg_schedule_runs;
CREATE POLICY "own leads only" ON public.tg_schedule_runs AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT NOT public.own_leads_only()) OR lead_id IN (SELECT id FROM public.crm_leads));
DROP POLICY IF EXISTS "own leads only" ON public.sms_messages;
CREATE POLICY "own leads only" ON public.sms_messages AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT NOT public.own_leads_only()) OR client_id IN (SELECT id FROM public.clients));
DROP POLICY IF EXISTS "own leads only" ON public.sms_campaigns;
CREATE POLICY "own leads only" ON public.sms_campaigns AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT NOT public.own_leads_only()) OR created_by = auth.uid() OR id IN (SELECT campaign_id FROM public.sms_messages));
DROP POLICY IF EXISTS "own leads only" ON public.client_profile_links;
CREATE POLICY "own leads only" ON public.client_profile_links AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT NOT public.own_leads_only()) OR client_id IS NULL OR client_id IN (SELECT id FROM public.clients));
DROP POLICY IF EXISTS "own leads only" ON public.client_profile_submissions;
CREATE POLICY "own leads only" ON public.client_profile_submissions AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT NOT public.own_leads_only()) OR client_id IS NULL OR client_id IN (SELECT id FROM public.clients));
-- the AmoCRM archive (080) has no owner of ours
DROP POLICY IF EXISTS "own leads only" ON public.amo_leads;
CREATE POLICY "own leads only" ON public.amo_leads AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT NOT public.own_leads_only()) OR false);
DROP POLICY IF EXISTS "own leads only" ON public.amo_tasks;
CREATE POLICY "own leads only" ON public.amo_tasks AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT NOT public.own_leads_only()) OR false);

-- 008 let anyone, signed in or not, read and change the raw lead requests (names, phones); only amo-sync (the owner) uses them
DROP POLICY IF EXISTS "webhook_logs_all" ON public.webhook_logs;
DROP POLICY IF EXISTS "webhook_logs admin read" ON public.webhook_logs;
CREATE POLICY "webhook_logs admin read" ON public.webhook_logs FOR SELECT TO authenticated USING (public.is_admin(auth.uid()));

DO $$ BEGIN   -- chat files are in/<chat>/… and out/<lead>/…; templates/… is everyone's (no storage schema on the test image)
  IF to_regclass('storage.objects') IS NOT NULL THEN
    DROP POLICY IF EXISTS "own leads only" ON storage.objects;
    CREATE POLICY "own leads only" ON storage.objects AS RESTRICTIVE FOR SELECT TO authenticated
      USING (bucket_id <> 'telegram-files' OR (SELECT NOT public.own_leads_only()) OR split_part(name, '/', 1) NOT IN ('in', 'out')
             OR split_part(name, '/', 2) IN (SELECT id::text FROM public.tg_chats UNION ALL SELECT id::text FROM public.crm_leads));
  END IF;
END $$;

-- ═══ 3. Giving a bitim to another seller ═══════════════════════════════════════════════════════════════════
-- The policy refuses a row its author could no longer see, so the hand-over is a function
CREATE OR REPLACE FUNCTION public.set_lead_owner(p_lead uuid, p_owner uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NOT public.has_permission(auth.uid(), 'sotuv-crmn') THEN RAISE EXCEPTION 'Ruxsat yo''q' USING ERRCODE = 'insufficient_privilege'; END IF;
  PERFORM public.require_lead(p_lead);
  IF p_owner IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_owner AND COALESCE(is_active, true)) THEN
    RAISE EXCEPTION 'Xodim topilmadi' USING ERRCODE = 'no_data_found';
  END IF;
  UPDATE public.crm_leads SET responsible_user_id = p_owner WHERE id = p_lead;
  IF NOT FOUND THEN RAISE EXCEPTION 'Bitim topilmadi' USING ERRCODE = 'no_data_found'; END IF;
END $$;
REVOKE ALL ON FUNCTION public.set_lead_owner(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_lead_owner(uuid, uuid) TO authenticated;

-- The old owner no longer sees the bitim's tasks, so their open ones go with it
CREATE OR REPLACE FUNCTION public.crm_owner_tasks()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  UPDATE public.crm_tasks SET assignee_id = NEW.responsible_user_id
  WHERE lead_id = NEW.id AND NOT is_done AND assignee_id = OLD.responsible_user_id;
  RETURN NULL;
END $$;
DROP TRIGGER IF EXISTS trigger_crm_owner_tasks ON public.crm_leads;
CREATE TRIGGER trigger_crm_owner_tasks AFTER UPDATE OF responsible_user_id ON public.crm_leads
  FOR EACH ROW WHEN (NEW.responsible_user_id IS NOT NULL AND OLD.responsible_user_id IS DISTINCT FROM NEW.responsible_user_id) EXECUTE FUNCTION public.crm_owner_tasks();

-- "+ Bitim": somebody else already works with this number (yes / no only)
CREATE OR REPLACE FUNCTION public.phone_with_other_seller(p_phone text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT public.own_leads_only() AND EXISTS (
    SELECT 1 FROM public.clients c JOIN public.crm_leads l ON l.client_id = c.id
    WHERE c.phone = public.normalize_phone(p_phone) AND NOT l.is_won AND NOT l.is_lost AND l.responsible_user_id IS DISTINCT FROM auth.uid())
$$;
REVOKE ALL ON FUNCTION public.phone_with_other_seller(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.phone_with_other_seller(text) TO authenticated;

-- ═══ 4. Functions that pass by the policies (earlier bodies; added: the check) ═════════════════════════════
-- 037's, used by nothing
REVOKE EXECUTE ON FUNCTION public.close_crm_lead_won(uuid) FROM authenticated;

-- 072's; DEFINER so that the client is found by phone even when another seller holds them
CREATE OR REPLACE FUNCTION public.create_crm_lead(
  p_pipeline uuid, p_stage uuid, p_name text,
  p_client_id uuid DEFAULT NULL, p_client_name text DEFAULT NULL, p_phone text DEFAULT NULL,
  p_price bigint DEFAULT 0, p_source text DEFAULT 'manual', p_responsible uuid DEFAULT auth.uid())
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_client uuid := p_client_id;
  v_phone  text := public.clean_client_phone(p_phone);
  v_name   text := NULLIF(btrim(COALESCE(p_client_name, '')), '');
  v_id     uuid;
BEGIN
  IF NOT public.has_permission(auth.uid(), 'sotuv-crmn') THEN
    RAISE EXCEPTION 'Sotuv bo''limiga ruxsat yo''q' USING ERRCODE = 'insufficient_privilege';
  END IF;
  IF public.own_leads_only() THEN p_responsible := auth.uid(); END IF;   -- a bitim for somebody else would vanish from its author
  IF p_client_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.clients c WHERE c.id = p_client_id AND public.client_visible(c)) THEN
    RAISE EXCEPTION 'Mijoz topilmadi' USING ERRCODE = 'no_data_found';
  END IF;
  IF v_client IS NULL AND v_phone IS NOT NULL THEN
    SELECT id INTO v_client FROM public.clients WHERE phone = v_phone;
    IF v_client IS NULL THEN
      INSERT INTO public.clients (full_name, phone, source)
      VALUES (COALESCE(v_name, NULLIF(btrim(p_name), ''), v_phone), v_phone, 'sotuv')
      RETURNING id INTO v_client;
    END IF;
  ELSIF v_client IS NULL AND v_name IS NOT NULL THEN
    INSERT INTO public.clients (full_name, source) VALUES (v_name, 'sotuv') RETURNING id INTO v_client;
  END IF;

  INSERT INTO public.crm_leads (name, pipeline_id, stage_id, client_id, price, source, responsible_user_id)
  VALUES (COALESCE(NULLIF(btrim(p_name), ''), (SELECT full_name FROM public.clients WHERE id = v_client), 'Yangi sdelka'),
          p_pipeline, p_stage, v_client, GREATEST(COALESCE(p_price, 0), 0), COALESCE(p_source, 'manual'), p_responsible)
  RETURNING id INTO v_id;
  RETURN v_id;
END $$;
REVOKE ALL ON FUNCTION public.create_crm_lead(uuid, uuid, text, uuid, text, text, bigint, text, uuid) FROM PUBLIC, anon;

CREATE OR REPLACE FUNCTION public.merge_crm_leads(p_keep uuid, p_drop uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  k public.crm_leads;
  d public.crm_leads;
BEGIN
  IF NOT public.has_permission(auth.uid(), 'sotuv-crmn') THEN
    RAISE EXCEPTION 'Sotuv bo''limiga ruxsat yo''q' USING ERRCODE = 'insufficient_privilege';
  END IF;
  PERFORM public.require_lead(p_keep);
  PERFORM public.require_lead(p_drop);
  SELECT * INTO k FROM public.crm_leads WHERE id = p_keep FOR UPDATE;
  SELECT * INTO d FROM public.crm_leads WHERE id = p_drop FOR UPDATE;
  IF k.id IS NULL OR d.id IS NULL OR k.id = d.id THEN
    RAISE EXCEPTION 'Bitim topilmadi' USING ERRCODE = 'no_data_found';
  END IF;
  IF k.client_id IS DISTINCT FROM d.client_id OR k.client_id IS NULL THEN
    RAISE EXCEPTION 'Faqat bitta mijozning bitimlari birlashtiriladi' USING ERRCODE = 'check_violation';
  END IF;

  UPDATE public.crm_notes SET lead_id = k.id WHERE lead_id = d.id;
  UPDATE public.crm_tasks SET lead_id = k.id WHERE lead_id = d.id;
  UPDATE public.crm_calls SET lead_id = k.id WHERE lead_id = d.id;
  -- Blanks of the kept bitim are filled from the other one
  UPDATE public.crm_leads SET
    price = CASE WHEN k.price > 0 THEN k.price ELSE d.price END,
    responsible_user_id = COALESCE(k.responsible_user_id, d.responsible_user_id),
    updated_at = now()
  WHERE id = k.id;
  INSERT INTO public.crm_notes (lead_id, kind, text, meta, created_by)
  VALUES (k.id, 'merged', 'Birlashtirildi: ' || d.name,
          jsonb_build_object('dropped', d.id, 'pipeline', d.pipeline_id, 'stage', d.stage_id), auth.uid());
  DELETE FROM public.crm_leads WHERE id = d.id;
END $$;

CREATE OR REPLACE FUNCTION public.copy_crm_lead(
  p_lead_id     uuid,
  p_to_pipeline uuid,
  p_to_stage    uuid DEFAULT NULL,
  p_assignee    uuid DEFAULT NULL,
  p_note        text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid   uuid := auth.uid();
  v_stage uuid;
  v_won   boolean;
  v_lost  boolean;
  src     record;
  v_dup   uuid;
  v_resp  uuid;
  v_new   uuid;
  v_note  text := NULLIF(btrim(COALESCE(p_note, '')), '');
BEGIN
  PERFORM set_config('fy.bulk', 'on', true);   -- 118: a copy fires no CRM trigger
  IF NOT public.has_permission(v_uid, 'sotuv-crmn') THEN
    RAISE EXCEPTION 'Sotuv bo''limiga ruxsat yo''q' USING ERRCODE = 'insufficient_privilege';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.crm_pipelines WHERE id = p_to_pipeline) THEN
    RAISE EXCEPTION 'Voronka topilmadi' USING ERRCODE = 'no_data_found';
  END IF;

  IF p_to_stage IS NOT NULL THEN
    SELECT id, is_won, is_lost INTO v_stage, v_won, v_lost
    FROM public.crm_stages WHERE id = p_to_stage AND pipeline_id = p_to_pipeline;
    IF v_stage IS NULL THEN
      RAISE EXCEPTION 'Bosqich bu voronkaga tegishli emas' USING ERRCODE = 'check_violation';
    END IF;
    IF COALESCE(v_won, false) OR COALESCE(v_lost, false) THEN
      RAISE EXCEPTION 'Faqat ochiq bosqichga nusxalash mumkin' USING ERRCODE = 'check_violation';
    END IF;
  ELSE
    SELECT id INTO v_stage FROM public.crm_stages
    WHERE pipeline_id = p_to_pipeline AND NOT is_won AND NOT is_lost
    ORDER BY sort_order, created_at LIMIT 1;
    IF v_stage IS NULL THEN
      RAISE EXCEPTION 'Voronkada ochiq bosqich yo''q' USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  IF p_assignee IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_assignee AND COALESCE(is_active, true)) THEN
      RAISE EXCEPTION 'Xodim topilmadi (assignee_id)' USING ERRCODE = 'no_data_found';
    END IF;
  END IF;

  SELECT l.id, l.name, l.client_id, l.source, l.responsible_user_id, l.fields, l.attribution, l.lead_score, l.qualified,
         c.full_name AS client_name
  INTO src
  FROM public.crm_leads l
  LEFT JOIN public.clients c ON c.id = l.client_id
  WHERE l.id = p_lead_id AND public.can_see_lead(l.id);

  IF src.id IS NULL THEN
    RETURN jsonb_build_object('status', 'skipped', 'lead_id', p_lead_id, 'reason', 'Bitim topilmadi');
  END IF;

  IF src.client_id IS NULL THEN
    RETURN jsonb_build_object('status', 'skipped', 'lead_id', p_lead_id, 'reason', 'Mijoz biriktirilmagan');
  END IF;

  -- Serialize concurrent copies for the same (target pipeline, client) so duplicates cannot slip in
  PERFORM pg_advisory_xact_lock(hashtextextended('copy_crm_lead:' || p_to_pipeline || ':' || src.client_id, 0));

  SELECT id INTO v_dup FROM public.crm_leads
  WHERE client_id = src.client_id AND pipeline_id = p_to_pipeline AND NOT is_won AND NOT is_lost
  ORDER BY created_at DESC LIMIT 1;

  IF v_dup IS NOT NULL THEN
    RETURN jsonb_build_object(
      'status', 'skipped',
      'lead_id', p_lead_id,
      'client_id', src.client_id,
      'client_name', src.client_name,
      'existing_lead_id', v_dup,
      'reason', 'Mijozda bu voronkada ochiq bitim bor'
    );
  END IF;

  v_resp := COALESCE(p_assignee, src.responsible_user_id);

  INSERT INTO public.crm_leads (
    name, pipeline_id, stage_id, client_id, price, source, responsible_user_id,
    created_by, fields, attribution, lead_score, qualified, capi
  )
  VALUES (
    src.name, p_to_pipeline, v_stage, src.client_id, 0, src.source, v_resp,
    v_uid, src.fields, src.attribution, src.lead_score, src.qualified, NULL
  )
  RETURNING id INTO v_new;

  IF v_note IS NOT NULL THEN
    INSERT INTO public.crm_notes (lead_id, kind, text, created_by, created_at)
    VALUES (v_new, 'note', v_note, v_uid, GREATEST(clock_timestamp(), now() + interval '1 millisecond'));
  END IF;

  RETURN jsonb_build_object(
    'status', 'created',
    'source_lead_id', p_lead_id,
    'lead_id', v_new,
    'client_id', src.client_id,
    'client_name', src.client_name,
    'responsible_user_id', v_resp
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.move_lead_with_call_result(p_lead uuid, p_stage uuid, p_answer text, p_next_call_at timestamptz DEFAULT NULL, p_note text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE s public.crm_stages;
BEGIN
  IF NOT public.has_permission(auth.uid(), 'sotuv-crmn') THEN RAISE EXCEPTION 'Ruxsat yo''q' USING ERRCODE = 'insufficient_privilege'; END IF;
  PERFORM public.require_lead(p_lead);
  SELECT * INTO s FROM public.crm_stages WHERE id = p_stage;
  IF NOT COALESCE(s.ask_call_result, false) THEN RAISE EXCEPTION 'Bu bosqich qo''ng''iroq natijasini so''ramaydi' USING ERRCODE = 'check_violation'; END IF;
  PERFORM set_config('fy.dialog', 'on', true);
  UPDATE public.crm_leads SET pipeline_id = s.pipeline_id, stage_id = s.id WHERE id = p_lead;
  IF NOT FOUND THEN RAISE EXCEPTION 'Bitim topilmadi' USING ERRCODE = 'no_data_found'; END IF;
  PERFORM set_config('fy.dialog', 'off', true);
  PERFORM public.crm_save_call_result(p_lead, p_answer, p_next_call_at, p_note);
END $$;

CREATE OR REPLACE FUNCTION public.record_call_result(p_lead uuid, p_answer text, p_next_call_at timestamptz DEFAULT NULL, p_note text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NOT public.has_permission(auth.uid(), 'sotuv-crmn') THEN RAISE EXCEPTION 'Ruxsat yo''q' USING ERRCODE = 'insufficient_privilege'; END IF;
  PERFORM public.require_lead(p_lead);
  IF NOT EXISTS (SELECT 1 FROM public.crm_leads l JOIN public.crm_stages s ON s.id = l.stage_id AND s.ask_call_result WHERE l.id = p_lead) THEN
    RAISE EXCEPTION 'Bu bosqich qo''ng''iroq natijasini so''ramaydi' USING ERRCODE = 'check_violation';
  END IF;
  PERFORM public.crm_save_call_result(p_lead, p_answer, p_next_call_at, p_note);
END $$;

CREATE OR REPLACE FUNCTION public.set_next_step(p_lead uuid, p_at timestamptz, p_stage uuid DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE l public.crm_leads; s public.crm_stages;
BEGIN
  IF NOT public.has_permission(auth.uid(), 'sotuv-crmn') THEN RAISE EXCEPTION 'Ruxsat yo''q' USING ERRCODE = 'insufficient_privilege'; END IF;
  IF p_at IS NULL OR p_at <= now() THEN RAISE EXCEPTION 'Kelajakdagi vaqtni tanlang' USING ERRCODE = 'check_violation'; END IF;
  PERFORM public.require_lead(p_lead);
  SELECT * INTO l FROM public.crm_leads WHERE id = p_lead FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Bitim topilmadi' USING ERRCODE = 'no_data_found'; END IF;
  SELECT * INTO s FROM public.crm_stages WHERE id = COALESCE(p_stage, l.stage_id);
  IF NOT COALESCE(s.ask_next_step, false) THEN RAISE EXCEPTION 'Bu bosqich keyingi qadam sanasini so''ramaydi' USING ERRCODE = 'check_violation'; END IF;
  IF s.id <> l.stage_id THEN
    PERFORM set_config('fy.dialog', 'on', true);
    UPDATE public.crm_leads SET pipeline_id = s.pipeline_id, stage_id = s.id WHERE id = l.id;
    PERFORM set_config('fy.dialog', 'off', true);
  END IF;
  UPDATE public.crm_tasks SET is_done = true, result = 'Yangi sana belgilandi' WHERE lead_id = l.id AND NOT is_done AND next_step;
  -- "Qayta qo'ng'iroq" is a call: it shows as one, and a trigger doesn't open a second call beside it
  INSERT INTO public.crm_tasks (lead_id, kind, text, due_date, assignee_id, next_step)
  VALUES (l.id, CASE WHEN s.next_step_task ~* 'qo.?ng.?iroq' THEN 'call' ELSE 'other' END, s.next_step_task, p_at, COALESCE(l.responsible_user_id, auth.uid()), true);
  INSERT INTO public.crm_notes (lead_id, kind, text, meta, created_by)
  VALUES (l.id, 'next_step', s.next_step_question || ' — ' || to_char(p_at AT TIME ZONE 'Asia/Tashkent', 'DD.MM HH24:MI'), jsonb_build_object('at', p_at), auth.uid());
END $$;

CREATE OR REPLACE FUNCTION public.trigger_sms_preview(p_pipeline uuid, p_template uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE t public.sms_templates; l record; cl public.clients; ep public.event_participants; v jsonb; v_text text;
  v_example jsonb := '{"ism": "Ali", "tadbir": "Tadbir nomi", "tadbir_sana": "24-dekabr", "tolangan_summa": "5 000 000", "qoldiq_summa": "2 000 000"}';
BEGIN
  IF NOT public.has_permission(auth.uid(), 'sotuv-crmn') THEN RAISE EXCEPTION 'Ruxsat yo''q' USING ERRCODE = 'insufficient_privilege'; END IF;
  SELECT * INTO t FROM public.sms_templates WHERE id = p_template AND status = 'approved' AND NOT hidden;
  SELECT x.id, x.name, x.client_id INTO l
  FROM public.crm_leads x JOIN public.crm_pipelines p ON p.id = x.pipeline_id JOIN public.clients c ON c.id = x.client_id
  LEFT JOIN public.event_participants q ON q.event_id = p.event_id AND q.contact_id = x.client_id AND q.no_show_at IS NULL
  WHERE x.pipeline_id = p_pipeline AND public.can_see_lead(x.id)
  ORDER BY (COALESCE(q.paid, 0) > 0 AND q.price > q.paid) DESC, (COALESCE(q.paid, 0) > 0) DESC, (c.full_name !~ '^[+(]?\d') DESC, x.created_at DESC LIMIT 1;
  SELECT * INTO cl FROM public.clients WHERE id = l.client_id;
  v := public.crm_sms_vals(p_pipeline, cl, ep);
  v_text := public.crm_sms_fill(t.text, t.pattern, v_example || jsonb_strip_nulls(v));
  IF v_text IS NULL THEN RAISE EXCEPTION 'Shablon yaroqsiz' USING ERRCODE = 'check_violation'; END IF;
  RETURN jsonb_build_object('text', v_text, 'lead', cl.full_name,
    'examples', ARRAY(SELECT DISTINCT m[1] FROM regexp_matches(t.text, '\{([^{}[:space:]]+)\}', 'g') AS m WHERE v->>m[1] IS NULL ORDER BY 1));
END $$;

CREATE OR REPLACE FUNCTION public.client_profile_link(p_client uuid)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v text;
BEGIN
  PERFORM public.anketa_require_link_right();
  IF NOT EXISTS (SELECT 1 FROM public.clients c WHERE c.id = p_client AND public.client_visible(c)) THEN
    RAISE EXCEPTION 'Mijoz topilmadi' USING ERRCODE = 'no_data_found';
  END IF;
  UPDATE public.client_profile_links SET closed_at = now()
   WHERE client_id = p_client AND closed_at IS NULL AND expires_at <= now();
  SELECT token INTO v FROM public.client_profile_links WHERE client_id = p_client AND closed_at IS NULL;
  IF v IS NULL THEN
    INSERT INTO public.client_profile_links (token, client_id, created_by, expires_at)
    VALUES (public.anketa_new_token(), p_client, auth.uid(), now() + interval '30 days') RETURNING token INTO v;
  END IF;
  RETURN v;
END $$;

CREATE OR REPLACE FUNCTION public.send_sms_template(p_template uuid, p_values jsonb, p_client_ids uuid[], p_send_at timestamptz DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  t public.sms_templates;
  v_text text;
  v_key text;
  v_campaign uuid;
  v_queued int;
  v_n int := coalesce(array_length(p_client_ids, 1), 0);
BEGIN
  IF NOT (public.has_permission(auth.uid(), 'sms') OR (public.has_permission(auth.uid(), 'sotuv-crmn') AND v_n = 1)) THEN
    RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO t FROM public.sms_templates WHERE id = p_template;
  IF t.id IS NULL OR t.status <> 'approved' OR t.hidden OR t.kind IS NULL THEN RAISE EXCEPTION 'not_approved'; END IF;

  -- Every blank except {ism} must have a value
  v_text := t.text;
  FOR v_key IN SELECT DISTINCT m[1] FROM regexp_matches(t.text, '\{([^{}[:space:]]+)\}', 'g') AS m WHERE m[1] <> 'ism' LOOP
    IF btrim(coalesce(p_values->>v_key, '')) = '' THEN RAISE EXCEPTION 'blank_missing: %', v_key; END IF;
    v_text := replace(v_text, '{' || v_key || '}', btrim(p_values->>v_key));
  END LOOP;

  INSERT INTO public.sms_campaigns (kind, text, created_by, send_at, template_id)
  VALUES (t.kind, v_text, auth.uid(), greatest(coalesce(p_send_at, now()), now()), t.id)
  RETURNING id INTO v_campaign;

  INSERT INTO public.sms_messages (campaign_id, client_id, phone, text)
  SELECT DISTINCT ON (c.phone) v_campaign, c.id, c.phone, replace(v_text, '{ism}', split_part(btrim(c.full_name), ' ', 1))
  FROM public.clients c
  WHERE c.id = ANY (p_client_ids) AND public.client_visible(c) AND c.phone IS NOT NULL AND NOT (t.kind = 'promo' AND c.sms_opt_out)
  ORDER BY c.phone, c.created_at;
  GET DIAGNOSTICS v_queued = ROW_COUNT;
  IF v_queued = 0 THEN RAISE EXCEPTION 'no_recipients'; END IF;

  PERFORM pg_notify('sms_outbox', v_campaign::text);
  RETURN jsonb_build_object('campaign_id', v_campaign, 'queued', v_queued, 'skipped', v_n - v_queued);
END $$;

CREATE OR REPLACE FUNCTION public.call_analysis_stats(p_from date, p_to date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_all boolean := public.is_manager(auth.uid()) AND NOT public.own_leads_only();
BEGIN
  IF NOT public.has_permission(auth.uid(), 'sotuv-crmn') THEN RAISE EXCEPTION 'Ruxsat yo''q' USING ERRCODE = '42501'; END IF;
  RETURN jsonb_build_object('sellers', COALESCE((
    WITH rows AS (
      SELECT c.staff_id, a.score, a.mistakes, (c.started_at AT TIME ZONE 'Asia/Tashkent')::date AS day
      FROM public.crm_call_analyses a JOIN public.crm_calls c ON c.uuid = a.call_uuid
      WHERE a.status = 'done' AND c.staff_id IS NOT NULL AND (v_all OR c.staff_id = auth.uid())
        AND (c.started_at AT TIME ZONE 'Asia/Tashkent')::date BETWEEN p_from AND p_to),
    sellers AS (
      SELECT r.staff_id, count(*)::int AS calls, round(avg(r.score))::int AS avg_score FROM rows r GROUP BY r.staff_id)
    SELECT jsonb_agg(jsonb_build_object(
      'staff_id', s.staff_id, 'name', p.full_name, 'calls', s.calls, 'avg_score', s.avg_score,
      'weeks', COALESCE((SELECT jsonb_agg(jsonb_build_object('week', w.week, 'avg', w.avg, 'calls', w.calls) ORDER BY w.week)
                FROM (SELECT date_trunc('week', r.day)::date AS week, round(avg(r.score))::int AS avg, count(*)::int AS calls
                      FROM rows r WHERE r.staff_id = s.staff_id GROUP BY 1) w), '[]'::jsonb),
      'tags', COALESCE((SELECT jsonb_agg(jsonb_build_object('tag', t.tag, 'count', t.n) ORDER BY t.n DESC, t.tag)
                FROM (SELECT m->>'tag' AS tag, count(*)::int AS n
                      FROM rows r, jsonb_array_elements(COALESCE(r.mistakes, '[]'::jsonb)) m
                      WHERE r.staff_id = s.staff_id AND m->>'tag' IS NOT NULL
                      GROUP BY 1 ORDER BY 2 DESC, 1 LIMIT 3) t), '[]'::jsonb))
      ORDER BY s.avg_score DESC NULLS LAST, p.full_name)
    FROM sellers s JOIN public.profiles p ON p.id = s.staff_id), '[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION public.lost_reasons(p_from date, p_to date, p_pipeline uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE t0 timestamptz; t1 timestamptz;
BEGIN
  IF NOT public.has_permission(auth.uid(), 'dashboard') THEN
    RAISE EXCEPTION 'Dashboard''ga ruxsat yo''q' USING ERRCODE = 'insufficient_privilege';
  END IF;
  IF p_from IS NULL OR p_to IS NULL OR p_to < p_from THEN
    RAISE EXCEPTION 'Davr noto''g''ri' USING ERRCODE = 'invalid_parameter_value';
  END IF;
  t0 := p_from::timestamp AT TIME ZONE 'Asia/Tashkent';
  t1 := (p_to + 1)::timestamp AT TIME ZONE 'Asia/Tashkent';
  RETURN COALESCE((
    SELECT jsonb_agg(jsonb_build_object('reason', reason, 'count', n) ORDER BY n DESC, reason)
    FROM (SELECT COALESCE(loss_reason, 'Ko''rsatilmagan') AS reason, count(*) AS n FROM public.crm_leads
          WHERE is_lost AND closed_at >= t0 AND closed_at < t1 AND (p_pipeline IS NULL OR pipeline_id = p_pipeline)
            AND (NOT public.own_leads_only() OR responsible_user_id = auth.uid())
          GROUP BY 1) x), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.sales_insights(p_from date, p_to date, p_pipeline uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  t0 timestamptz; t1 timestamptz; r jsonb;
  v_own boolean := public.own_leads_only();
  v_fin boolean := public.has_permission(auth.uid(), 'tadbirlar-moliya');
BEGIN
  IF NOT public.has_permission(auth.uid(), 'dashboard') THEN
    RAISE EXCEPTION 'Dashboard''ga ruxsat yo''q' USING ERRCODE = 'insufficient_privilege';
  END IF;
  IF p_from IS NULL OR p_to IS NULL OR p_to < p_from THEN
    RAISE EXCEPTION 'Davr noto''g''ri' USING ERRCODE = 'invalid_parameter_value';
  END IF;
  t0 := p_from::timestamp AT TIME ZONE 'Asia/Tashkent';
  t1 := (p_to + 1)::timestamp AT TIME ZONE 'Asia/Tashkent';

  WITH l AS (   -- every bitim in scope with the seat it sold and that seat's first payment
    SELECT b.*, s.id AS seat_id, s.price AS seat_price, s.paid AS seat_paid,
           (SELECT min(pm.paid_at) FROM public.payments pm WHERE pm.participant_id = s.id AND pm.voided_at IS NULL AND pm.amount > 0) AS first_paid
    FROM public.crm_leads b
    LEFT JOIN public.crm_pipelines p ON p.id = b.pipeline_id
    LEFT JOIN LATERAL (SELECT e.id, e.price, e.paid FROM public.event_participants e
                       WHERE e.event_id = p.event_id AND e.contact_id = b.client_id AND e.no_show_at IS NULL
                       ORDER BY e.created_at LIMIT 1) s ON true
    WHERE (p_pipeline IS NULL OR b.pipeline_id = p_pipeline) AND (NOT v_own OR b.responsible_user_id = auth.uid())
  ), coh AS (
    SELECT * FROM l WHERE created_at >= t0 AND created_at < t1
  ), won AS (
    SELECT l.*, GREATEST(extract(epoch FROM COALESCE(first_paid, closed_at) - created_at) / 86400, 0) AS days
    FROM l WHERE is_won AND closed_at >= t0 AND closed_at < t1
  ), c AS (
    SELECT direction, talk_time, (started_at AT TIME ZONE 'Asia/Tashkent') AS at FROM public.crm_calls
    WHERE started_at >= t0 AND started_at < t1 AND (p_pipeline IS NULL OR lead_id IN (SELECT id FROM l))
      AND (NOT v_own OR staff_id = auth.uid() OR lead_id IN (SELECT id FROM l))
  ), ev AS (   -- what the activity chart counts, one row a happening
    SELECT 'leads' AS kind, (created_at AT TIME ZONE 'Asia/Tashkent') AS at FROM coh
    UNION ALL SELECT CASE WHEN direction = 'in' THEN 'in' ELSE 'out' END, at FROM c
    UNION ALL SELECT 'connected', at FROM c WHERE direction = 'out' AND talk_time > 0
  )
  SELECT jsonb_build_object(
    'quality', (SELECT jsonb_build_object(
        'leads', count(*), 'scored', count(lead_score), 'qualified', count(*) FILTER (WHERE qualified),
        'won', count(*) FILTER (WHERE is_won), 'won_qualified', count(*) FILTER (WHERE is_won AND qualified),
        'threshold', (SELECT lead_threshold FROM public.crm_pipelines WHERE id = p_pipeline),
        'by_score', (SELECT COALESCE(jsonb_agg(jsonb_build_object('score', x.s, 'leads', x.n, 'won', x.w) ORDER BY x.s NULLS LAST), '[]'::jsonb)
                     FROM (SELECT lead_score AS s, count(*) AS n, count(*) FILTER (WHERE is_won) AS w FROM coh GROUP BY lead_score) x)) FROM coh),
    'lost_reasons', public.lost_reasons(p_from, p_to, p_pipeline),
    'activity', jsonb_build_object(
      'by_day', (SELECT jsonb_agg(jsonb_build_object('day', d::date,
                    'leads', (SELECT count(*) FROM ev WHERE kind = 'leads' AND at::date = d::date),
                    'out', (SELECT count(*) FROM ev WHERE kind = 'out' AND at::date = d::date),
                    'connected', (SELECT count(*) FROM ev WHERE kind = 'connected' AND at::date = d::date),
                    'in', (SELECT count(*) FROM ev WHERE kind = 'in' AND at::date = d::date)) ORDER BY d)
                 FROM generate_series(p_from::timestamp, p_to::timestamp, interval '1 day') d),
      -- every day of the period added up, by the hour it happened
      'by_hour', (SELECT jsonb_agg(jsonb_build_object('hour', h,
                    'leads', (SELECT count(*) FROM ev WHERE kind = 'leads' AND extract(hour FROM at) = h),
                    'out', (SELECT count(*) FROM ev WHERE kind = 'out' AND extract(hour FROM at) = h),
                    'connected', (SELECT count(*) FROM ev WHERE kind = 'connected' AND extract(hour FROM at) = h),
                    'in', (SELECT count(*) FROM ev WHERE kind = 'in' AND extract(hour FROM at) = h)) ORDER BY h)
                  FROM generate_series(0, 23) h)),
    -- Meta's own lead forms name the ad in platform / campaign_name / adset_name / ad_name, sites in utm_*
    'by_ad', (SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.leads DESC, x.source NULLS LAST, x.creative NULLS LAST), '[]'::jsonb) FROM (
        -- no source in the ad data (a Meta form without its platform, a plain site form, a call) = the bitim's own source
        SELECT COALESCE(NULLIF(attribution->>'utm_source', ''), NULLIF(attribution->>'platform', ''), source) AS source,
               COALESCE(NULLIF(attribution->>'utm_campaign', ''), NULLIF(attribution->>'campaign_name', '')) AS campaign,
               COALESCE(NULLIF(attribution->>'utm_term', ''), NULLIF(attribution->>'adset_name', '')) AS adset,
               COALESCE(NULLIF(attribution->>'utm_content', ''), NULLIF(attribution->>'ad_name', '')) AS creative,
               count(*) AS leads, count(*) FILTER (WHERE qualified) AS qualified, count(*) FILTER (WHERE is_won) AS won,
               count(seat_id) AS seats,
               CASE WHEN v_fin THEN COALESCE(sum(seat_price), 0) END AS agreed,
               CASE WHEN v_fin THEN COALESCE(sum(seat_paid), 0) END AS paid
        FROM coh GROUP BY 1, 2, 3, 4) x),
    'cycle', (SELECT jsonb_build_object(
        'count', count(*), 'avg_days', round(avg(days)::numeric, 1),
        'median_days', round((percentile_cont(0.5) WITHIN GROUP (ORDER BY days::float8))::numeric, 1),
        'lt1', count(*) FILTER (WHERE days < 1), 'd1_3', count(*) FILTER (WHERE days >= 1 AND days < 4),
        'd4_7', count(*) FILTER (WHERE days >= 4 AND days < 8), 'd8_14', count(*) FILTER (WHERE days >= 8 AND days < 15),
        'gt14', count(*) FILTER (WHERE days >= 15),
        'by_seller', (SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.count DESC, x.full_name), '[]'::jsonb) FROM (
            SELECT won.responsible_user_id AS id, pr.full_name, count(*) AS count,
                   round((percentile_cont(0.5) WITHIN GROUP (ORDER BY won.days::float8))::numeric, 1) AS median_days
            FROM won LEFT JOIN public.profiles pr ON pr.id = won.responsible_user_id GROUP BY won.responsible_user_id, pr.full_name) x),
        'by_source', (SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.count DESC, x.source), '[]'::jsonb) FROM (
            SELECT won.source, count(*) AS count,
                   round((percentile_cont(0.5) WITHIN GROUP (ORDER BY won.days::float8))::numeric, 1) AS median_days
            FROM won GROUP BY won.source) x)) FROM won)
  ) INTO r;
  RETURN r;
END $$;

CREATE OR REPLACE FUNCTION public.sales_dashboard(p_from date, p_to date, p_pipeline uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  t0 timestamptz; t1 timestamptz; p0 timestamptz; r jsonb;
  v_fin boolean := public.has_permission(auth.uid(), 'tadbirlar-moliya');
  v_own boolean := public.own_leads_only();   -- 126: a seller's page counts their own bitimlar, calls and seats
  v_today date := (now() AT TIME ZONE 'Asia/Tashkent')::date;
  v_week_end date;   -- this week's Sunday
  v_event uuid;      -- the chosen voronka's event
BEGIN
  IF NOT public.has_permission(auth.uid(), 'dashboard') THEN
    RAISE EXCEPTION 'Dashboard''ga ruxsat yo''q' USING ERRCODE = 'insufficient_privilege';
  END IF;
  IF p_from IS NULL OR p_to IS NULL OR p_to < p_from THEN
    RAISE EXCEPTION 'Davr noto''g''ri' USING ERRCODE = 'invalid_parameter_value';
  END IF;
  t0 := p_from::timestamp AT TIME ZONE 'Asia/Tashkent';
  t1 := (p_to + 1)::timestamp AT TIME ZONE 'Asia/Tashkent';
  p0 := (p_from - (p_to - p_from + 1))::timestamp AT TIME ZONE 'Asia/Tashkent';
  v_week_end := v_today + (7 - extract(isodow FROM v_today)::int);
  IF p_pipeline IS NOT NULL THEN SELECT event_id INTO v_event FROM public.crm_pipelines WHERE id = p_pipeline; END IF;

  WITH l AS (
    SELECT * FROM public.crm_leads WHERE (p_pipeline IS NULL OR pipeline_id = p_pipeline) AND (NOT v_own OR responsible_user_id = auth.uid())
  ), tk AS (
    SELECT t.* FROM public.crm_tasks t JOIN l ON l.id = t.lead_id
  ), c AS (
    SELECT * FROM public.crm_calls
    WHERE started_at >= t0 AND started_at < t1 AND (p_pipeline IS NULL OR lead_id IN (SELECT id FROM l))
      AND (NOT v_own OR staff_id = auth.uid() OR lead_id IN (SELECT id FROM l))
  ), missed AS (
    SELECT m.*, EXISTS (SELECT 1 FROM public.crm_calls o
                        WHERE o.direction = 'out' AND o.phone = m.phone AND o.started_at > m.started_at) AS called_back
    FROM c m WHERE m.direction = 'in' AND m.talk_time = 0
  ), k AS (
    SELECT
      count(*) FILTER (WHERE created_at >= t0 AND created_at < t1) AS new,
      count(*) FILTER (WHERE is_won AND closed_at >= t0 AND closed_at < t1) AS won,
      count(*) FILTER (WHERE is_lost AND closed_at >= t0 AND closed_at < t1) AS lost,
      COALESCE(sum(price) FILTER (WHERE is_won AND closed_at >= t0 AND closed_at < t1), 0) AS won_sum,
      count(*) FILTER (WHERE is_won AND created_at >= t0 AND created_at < t1) AS new_won,
      count(*) FILTER (WHERE is_lost AND created_at >= t0 AND created_at < t1) AS new_lost,
      count(*) FILTER (WHERE created_at >= p0 AND created_at < t0) AS p_new,
      count(*) FILTER (WHERE is_won AND closed_at >= p0 AND closed_at < t0) AS p_won,
      count(*) FILTER (WHERE is_lost AND closed_at >= p0 AND closed_at < t0) AS p_lost,
      COALESCE(sum(price) FILTER (WHERE is_won AND closed_at >= p0 AND closed_at < t0), 0) AS p_won_sum,
      count(*) FILTER (WHERE is_won AND created_at >= p0 AND created_at < t0) AS p_new_won
    FROM l
  ), ep AS (   -- Moliya rows the page counts: the chosen voronka's event, or every event
    SELECT p.*, (p.created_at >= t0 AND p.created_at < t1) AS cur, (p.created_at >= p0 AND p.created_at < t0) AS prev
    FROM public.event_participants p WHERE (p_pipeline IS NULL OR p.event_id = v_event) AND (NOT v_own OR p.seller_id = auth.uid())
  ), pay AS (
    SELECT pm.amount, ep.seller_id, (pm.paid_at AT TIME ZONE 'Asia/Tashkent')::date AS day,
           (pm.paid_at >= t0 AND pm.paid_at < t1) AS cur, (pm.paid_at >= p0 AND pm.paid_at < t0) AS prev
    FROM public.payments pm JOIN ep ON ep.id = pm.participant_id WHERE pm.voided_at IS NULL
  ), seller_ids AS (
    SELECT responsible_user_id AS id FROM l
    WHERE responsible_user_id IS NOT NULL
      AND ((NOT is_won AND NOT is_lost) OR (created_at >= t0 AND created_at < t1) OR (closed_at >= t0 AND closed_at < t1))
    UNION SELECT assignee_id FROM tk
    WHERE assignee_id IS NOT NULL AND ((done_at >= t0 AND done_at < t1) OR (NOT is_done AND due_date < now()))
    UNION SELECT staff_id FROM c WHERE staff_id IS NOT NULL
    UNION SELECT seller_id FROM ep WHERE seller_id IS NOT NULL AND cur
    UNION SELECT seller_id FROM pay WHERE seller_id IS NOT NULL AND cur
  ), ob AS (   -- every open bitim by its nearest open task
    SELECT o.owner, CASE WHEN o.due IS NULL THEN 'idle' WHEN o.due < now() THEN 'overdue'
                         WHEN o.day = v_today THEN 'today' WHEN o.day <= v_week_end THEN 'this_week'
                         WHEN o.day <= v_week_end + 7 THEN 'next_week' ELSE 'later' END AS bucket
    FROM (SELECT l.responsible_user_id AS owner, m.due, (m.due AT TIME ZONE 'Asia/Tashkent')::date AS day
          FROM l LEFT JOIN LATERAL (SELECT min(tk.due_date) AS due FROM tk WHERE tk.lead_id = l.id AND NOT tk.is_done) m ON true
          WHERE NOT l.is_won AND NOT l.is_lost) o
  ), sp AS (   -- form leads of the period and the first outgoing call to that client afterwards
    SELECT l.responsible_user_id AS owner, (NOT l.is_won AND NOT l.is_lost) AS is_open, f.at AS first_out,
           extract(epoch FROM f.at - l.created_at) / 60 AS total_min, public.business_minutes(l.created_at, f.at) AS biz_min
    FROM l LEFT JOIN LATERAL (SELECT min(o.started_at) AS at FROM public.crm_calls o
                              WHERE o.direction = 'out' AND o.started_at >= l.created_at
                                AND (o.lead_id = l.id OR o.client_id = l.client_id)) f ON true
    WHERE l.created_at >= t0 AND l.created_at < t1 AND l.created_by IS NULL AND COALESCE(l.source, '') NOT IN ('call', 'telegram')
  ), coh AS (
    SELECT * FROM l WHERE created_at >= t0 AND created_at < t1
  ), vis AS (  -- every stage a bitim of the period has been in: where it started, then each move
    SELECT n.lead_id, (n.meta->>'to')::uuid AS stage_id, n.created_at AS at
    FROM public.crm_notes n JOIN coh ON coh.id = n.lead_id WHERE n.kind = 'stage' AND n.meta ? 'to'
    UNION ALL
    SELECT coh.id, COALESCE((SELECT (n.meta->>'from')::uuid FROM public.crm_notes n
                             WHERE n.lead_id = coh.id AND n.kind = 'stage' AND n.meta ? 'from' ORDER BY n.created_at LIMIT 1), coh.stage_id),
           coh.created_at
    FROM coh
  ), stays AS (
    SELECT v.stage_id, v.at, lead(v.at) OVER (PARTITION BY v.lead_id ORDER BY v.at) AS left_at FROM vis v
  ), reach AS (  -- the furthest open stage of its own voronka each one got to
    SELECT coh.pipeline_id, COALESCE(coh.is_won, false) AS is_won,
           (SELECT max(s.sort_order) FROM vis v JOIN public.crm_stages s ON s.id = v.stage_id
            WHERE v.lead_id = coh.id AND s.pipeline_id = coh.pipeline_id AND NOT s.is_won AND NOT s.is_lost) AS top
    FROM coh
  ), a_tasks AS (
    SELECT tk.id, tk.lead_id, l.name AS lead_name, tk.text, tk.kind, tk.due_date, pr.full_name AS assignee
    FROM tk JOIN l ON l.id = tk.lead_id LEFT JOIN public.profiles pr ON pr.id = tk.assignee_id
    WHERE NOT tk.is_done AND tk.due_date < now()
  ), a_stale AS (
    SELECT l.id, l.name, s.name AS stage, floor(extract(epoch FROM now() - l.stage_changed_at) / 86400)::int AS days,
           pr.full_name AS responsible, l.stage_changed_at
    FROM l JOIN public.crm_stages s ON s.id = l.stage_id LEFT JOIN public.profiles pr ON pr.id = l.responsible_user_id
    WHERE NOT l.is_won AND NOT l.is_lost AND l.stage_changed_at < now() - interval '14 days'
      AND NOT EXISTS (SELECT 1 FROM public.crm_notes n WHERE n.lead_id = l.id AND n.created_at > now() - interval '14 days')
      AND NOT EXISTS (SELECT 1 FROM public.crm_calls cc WHERE cc.lead_id = l.id AND cc.started_at > now() - interval '14 days')
  ), a_idle AS (
    SELECT l.id, l.name, s.name AS stage, floor(extract(epoch FROM now() - l.created_at) / 86400)::int AS days,
           pr.full_name AS responsible, l.created_at
    FROM l JOIN public.crm_stages s ON s.id = l.stage_id LEFT JOIN public.profiles pr ON pr.id = l.responsible_user_id
    WHERE NOT l.is_won AND NOT l.is_lost AND NOT EXISTS (SELECT 1 FROM tk WHERE tk.lead_id = l.id AND NOT tk.is_done)
  ), a_missed AS (
    SELECT m.phone, max(cl.full_name) AS client_name, (array_agg(m.lead_id ORDER BY m.started_at DESC))[1] AS lead_id,
           max(m.started_at) AS last_missed_at, count(*) AS count
    FROM public.crm_calls m LEFT JOIN public.clients cl ON cl.id = m.client_id
    WHERE m.direction = 'in' AND m.talk_time = 0 AND m.phone IS NOT NULL AND m.started_at > now() - interval '14 days'
      AND (p_pipeline IS NULL OR m.lead_id IN (SELECT id FROM l)) AND (NOT v_own OR m.lead_id IN (SELECT id FROM l))
      -- handled: we called back, or they called again and someone answered
      AND NOT EXISTS (SELECT 1 FROM public.crm_calls o WHERE o.phone = m.phone AND o.started_at > m.started_at
                        AND (o.direction = 'out' OR o.talk_time > 0))
    GROUP BY m.phone
  )
  SELECT jsonb_build_object(
    'pipelines', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', name) ORDER BY sort_order, name), '[]'::jsonb)
                  FROM public.crm_pipelines),
    'kpi', (SELECT jsonb_build_object('new', new, 'won', won, 'lost', lost, 'won_sum', won_sum, 'new_won', new_won, 'new_lost', new_lost,
              'conversion', CASE WHEN won + lost > 0 THEN round(won * 100.0 / (won + lost), 1) END) FROM k),
    'kpi_prev', (SELECT jsonb_build_object('new', p_new, 'won', p_won, 'lost', p_lost, 'won_sum', p_won_sum, 'new_won', p_new_won,
              'conversion', CASE WHEN p_won + p_lost > 0 THEN round(p_won * 100.0 / (p_won + p_lost), 1) END) FROM k),
    'sales', jsonb_build_object(
      'linked', p_pipeline IS NULL OR v_event IS NOT NULL,
      'seats', (SELECT count(*) FROM ep WHERE cur AND no_show_at IS NULL),
      'p_seats', (SELECT count(*) FROM ep WHERE prev AND no_show_at IS NULL),
      'money', CASE WHEN v_fin THEN (SELECT jsonb_build_object(
          'agreed', COALESCE(sum(price) FILTER (WHERE cur), 0), 'p_agreed', COALESCE(sum(price) FILTER (WHERE prev), 0),
          'collected', (SELECT COALESCE(sum(amount) FILTER (WHERE cur), 0) FROM pay),
          'p_collected', (SELECT COALESCE(sum(amount) FILTER (WHERE prev), 0) FROM pay),
          -- of what the period's participants agreed to: paid by now, still owed (agreed = paid + owed)
          'paid', COALESCE(sum(LEAST(paid, price)) FILTER (WHERE cur), 0),
          'owed', COALESCE(sum(GREATEST(price - paid, 0)) FILTER (WHERE cur), 0),
          -- the period's seats by payment (full + partial + unpaid = seats)
          'full', count(*) FILTER (WHERE cur AND no_show_at IS NULL AND paid >= price),
          'partial', count(*) FILTER (WHERE cur AND no_show_at IS NULL AND paid > 0 AND paid < price),
          'unpaid', count(*) FILTER (WHERE cur AND no_show_at IS NULL AND paid <= 0 AND price > 0),
          -- as of now, whatever the period: what the scope's participants still owe
          'debt', COALESCE(sum(GREATEST(price - paid, 0)), 0)) FROM ep) END),
    'plan', (SELECT COALESCE(jsonb_agg(to_jsonb(y) ORDER BY y.event_date), '[]'::jsonb) FROM (
        SELECT x.*,
               -- (GREATEST skips NULLs, so no plan must be asked for by name: it would read as "0 needed")
               CASE WHEN x.days_left > 0 AND x.seats_plan IS NOT NULL THEN round(GREATEST(x.seats_plan - x.seats, 0)::numeric / x.days_left, 1) END AS seats_need_per_day,
               round(x.seats_7d / 7.0, 1) AS seats_per_day,
               x.seats + round(x.seats_7d / 7.0 * x.days_left) AS seats_forecast,
               CASE WHEN x.days_left > 0 AND x.revenue_plan IS NOT NULL THEN round(GREATEST(x.revenue_plan - x.agreed, 0) / x.days_left) END AS agreed_need_per_day,
               round(x.agreed_7d / 7) AS agreed_per_day,
               x.agreed + round(x.agreed_7d / 7 * x.days_left) AS agreed_forecast
        FROM (SELECT e.id AS event_id, e.name, (e.date AT TIME ZONE 'Asia/Tashkent')::date AS event_date,
                     GREATEST((e.date AT TIME ZONE 'Asia/Tashkent')::date - v_today, 0) AS days_left, e.seats_plan,
                     (SELECT count(*) FROM public.event_participants p WHERE p.event_id = e.id AND p.no_show_at IS NULL) AS seats,
                     (SELECT count(*) FROM public.event_participants p WHERE p.event_id = e.id AND p.no_show_at IS NULL
                        AND p.created_at > now() - interval '7 days') AS seats_7d,
                     CASE WHEN v_fin THEN NULLIF(e.total_value, 0) END AS revenue_plan,
                     CASE WHEN v_fin THEN (SELECT COALESCE(sum(p.price), 0) FROM public.event_participants p WHERE p.event_id = e.id) END AS agreed,
                     CASE WHEN v_fin THEN (SELECT COALESCE(sum(p.price), 0) FROM public.event_participants p WHERE p.event_id = e.id
                                             AND p.created_at > now() - interval '7 days') END AS agreed_7d,
                     CASE WHEN v_fin THEN (SELECT COALESCE(sum(pm.amount), 0) FROM public.payments pm
                                           JOIN public.event_participants p ON p.id = pm.participant_id
                                           WHERE p.event_id = e.id AND pm.voided_at IS NULL) END AS collected
              FROM public.events e
              -- the chosen voronka's event, or every coming event some voronka sells
              WHERE CASE WHEN p_pipeline IS NOT NULL THEN e.id = v_event
                         ELSE (COALESCE(e.end_date, e.date) AT TIME ZONE 'Asia/Tashkent')::date >= v_today
                              AND EXISTS (SELECT 1 FROM public.crm_pipelines cp WHERE cp.event_id = e.id) END) x) y),
    'funnel', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
                  'pipeline', p.name, 'pipeline_id', p.id, 'stage_id', s.id, 'name', s.name, 'color', s.color,
                  'open', (SELECT count(*) FROM l WHERE l.stage_id = s.id AND NOT l.is_won AND NOT l.is_lost),
                  'open_sum', (SELECT COALESCE(sum(price), 0) FROM l WHERE l.stage_id = s.id AND NOT l.is_won AND NOT l.is_lost))
                ORDER BY p.sort_order, p.name, s.sort_order), '[]'::jsonb)
               FROM public.crm_stages s JOIN public.crm_pipelines p ON p.id = s.pipeline_id
               WHERE NOT s.is_won AND NOT s.is_lost AND (p_pipeline IS NULL OR s.pipeline_id = p_pipeline)),
    -- of the bitimlar opened in the period: how many got to each stage or past it (the won stage = won)
    'stage_conv', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
                  'pipeline_id', s.pipeline_id, 'stage_id', s.id, 'name', s.name, 'color', s.color, 'won', s.is_won,
                  'reached', (SELECT count(*) FROM reach r WHERE r.pipeline_id = s.pipeline_id
                                AND (r.is_won OR (NOT s.is_won AND r.top >= s.sort_order))),
                  'avg_days', CASE WHEN NOT s.is_won THEN
                                (SELECT round((avg(extract(epoch FROM COALESCE(st.left_at, now()) - st.at)) / 86400)::numeric, 1)
                                 FROM stays st WHERE st.stage_id = s.id) END)
                ORDER BY p.sort_order, p.name, s.is_won, s.sort_order), '[]'::jsonb)
               FROM public.crm_stages s JOIN public.crm_pipelines p ON p.id = s.pipeline_id
               WHERE NOT s.is_lost AND (p_pipeline IS NULL OR s.pipeline_id = p_pipeline)),
    'by_source', (SELECT COALESCE(jsonb_agg(jsonb_build_object('source', source, 'new', n, 'won', w) ORDER BY n DESC, w DESC), '[]'::jsonb)
                  FROM (SELECT source,
                               count(*) FILTER (WHERE created_at >= t0 AND created_at < t1) AS n,
                               count(*) FILTER (WHERE is_won AND closed_at >= t0 AND closed_at < t1) AS w
                        FROM l GROUP BY source) x WHERE n + w > 0),
    'by_pipeline', (SELECT COALESCE(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'new', x.n, 'won', x.w) ORDER BY x.n DESC), '[]'::jsonb)
                    FROM (SELECT pipeline_id,
                                 count(*) FILTER (WHERE created_at >= t0 AND created_at < t1) AS n,
                                 count(*) FILTER (WHERE is_won AND closed_at >= t0 AND closed_at < t1) AS w
                          FROM l GROUP BY pipeline_id) x JOIN public.crm_pipelines p ON p.id = x.pipeline_id WHERE x.n + x.w > 0),
    'daily', (SELECT jsonb_agg(jsonb_build_object(
                'day', d::date,
                'new', (SELECT count(*) FROM l WHERE (l.created_at AT TIME ZONE 'Asia/Tashkent')::date = d::date),
                'won', (SELECT count(*) FROM l WHERE l.is_won AND (l.closed_at AT TIME ZONE 'Asia/Tashkent')::date = d::date),
                'seats', (SELECT count(*) FROM ep WHERE ep.no_show_at IS NULL AND (ep.created_at AT TIME ZONE 'Asia/Tashkent')::date = d::date),
                'collected', CASE WHEN v_fin THEN (SELECT COALESCE(sum(pay.amount), 0) FROM pay WHERE pay.day = d::date) END
              ) ORDER BY d)
              FROM generate_series(p_from::timestamp, p_to::timestamp, interval '1 day') d),
    'sellers', (SELECT COALESCE(jsonb_agg(to_jsonb(s) ORDER BY s.seats DESC, s.won DESC, s.tasks_done DESC, s.full_name), '[]'::jsonb)
                FROM (SELECT x.*, CASE WHEN x.won + x.lost > 0 THEN round(x.won * 100.0 / (x.won + x.lost), 1) END AS conversion
                      FROM (SELECT pr.id, pr.full_name, pr.avatar_url,
                              (SELECT count(*) FROM l WHERE l.responsible_user_id = pr.id AND NOT l.is_won AND NOT l.is_lost) AS open,
                              (SELECT count(*) FROM l WHERE l.responsible_user_id = pr.id AND l.created_at >= t0 AND l.created_at < t1) AS new,
                              (SELECT count(*) FROM l WHERE l.responsible_user_id = pr.id AND l.is_won AND l.closed_at >= t0 AND l.closed_at < t1) AS won,
                              (SELECT count(*) FROM l WHERE l.responsible_user_id = pr.id AND l.is_lost AND l.closed_at >= t0 AND l.closed_at < t1) AS lost,
                              (SELECT COALESCE(sum(price), 0) FROM l WHERE l.responsible_user_id = pr.id AND l.is_won AND l.closed_at >= t0 AND l.closed_at < t1) AS won_sum,
                              (SELECT count(*) FROM ep WHERE ep.seller_id = pr.id AND ep.cur AND ep.no_show_at IS NULL) AS seats,
                              CASE WHEN v_fin THEN (SELECT COALESCE(sum(ep.price), 0) FROM ep WHERE ep.seller_id = pr.id AND ep.cur) END AS agreed,
                              CASE WHEN v_fin THEN (SELECT COALESCE(sum(pay.amount), 0) FROM pay WHERE pay.seller_id = pr.id AND pay.cur) END AS collected,
                              (SELECT count(*) FROM tk WHERE tk.assignee_id = pr.id AND tk.done_at >= t0 AND tk.done_at < t1) AS tasks_done,
                              (SELECT count(*) FROM tk WHERE tk.assignee_id = pr.id AND tk.done_at >= t0 AND tk.done_at < t1 AND tk.done_at <= tk.due_date) AS tasks_on_time,
                              (SELECT count(*) FROM tk WHERE tk.assignee_id = pr.id AND NOT tk.is_done AND tk.due_date < now()) AS tasks_overdue_open,
                              (SELECT count(*) FROM c WHERE c.staff_id = pr.id AND c.direction = 'in') AS calls_in,
                              (SELECT count(*) FROM c WHERE c.staff_id = pr.id AND c.direction = 'out') AS calls_out,
                              (SELECT count(*) FROM c WHERE c.staff_id = pr.id AND c.direction = 'in' AND c.talk_time = 0) AS calls_missed,
                              (SELECT COALESCE(sum(talk_time), 0) FROM c WHERE c.staff_id = pr.id) AS talk_sec
                            FROM public.profiles pr
                            WHERE pr.id IN (SELECT id FROM seller_ids) AND COALESCE(pr.is_active, true) AND (NOT v_own OR pr.id = auth.uid())) x) s),
    'calls', (SELECT jsonb_build_object(
                'in', count(*) FILTER (WHERE direction = 'in'),
                'out', count(*) FILTER (WHERE direction = 'out'),
                'missed', count(*) FILTER (WHERE direction = 'in' AND talk_time = 0),
                'talk_sec', COALESCE(sum(talk_time), 0),
                'avg_talk_sec', COALESCE(round(avg(talk_time) FILTER (WHERE talk_time > 0)), 0),
                'missed_called_back', (SELECT count(*) FROM missed WHERE called_back)) FROM c),
    'tasks', jsonb_build_object(
      'total', (SELECT jsonb_build_object(
                  'overdue', count(*) FILTER (WHERE bucket = 'overdue'), 'today', count(*) FILTER (WHERE bucket = 'today'),
                  'this_week', count(*) FILTER (WHERE bucket = 'this_week'), 'next_week', count(*) FILTER (WHERE bucket = 'next_week'),
                  'later', count(*) FILTER (WHERE bucket = 'later'), 'idle', count(*) FILTER (WHERE bucket = 'idle')) FROM ob),
      -- by the bitim's owner (id NULL = no owner)
      'by_seller', (SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.overdue + x.idle DESC, x.full_name), '[]'::jsonb) FROM (
          SELECT ob.owner AS id, pr.full_name, pr.avatar_url,
                 count(*) FILTER (WHERE bucket = 'overdue') AS overdue, count(*) FILTER (WHERE bucket = 'today') AS today,
                 count(*) FILTER (WHERE bucket = 'this_week') AS this_week, count(*) FILTER (WHERE bucket = 'next_week') AS next_week,
                 count(*) FILTER (WHERE bucket = 'later') AS later, count(*) FILTER (WHERE bucket = 'idle') AS idle
          FROM ob LEFT JOIN public.profiles pr ON pr.id = ob.owner GROUP BY ob.owner, pr.full_name, pr.avatar_url) x)),
    'speed', (SELECT jsonb_build_object(
                'leads', count(*), 'called', count(first_out),
                'waiting', count(*) FILTER (WHERE first_out IS NULL AND is_open),
                'avg_min', round(avg(total_min)), 'median_min', round(percentile_cont(0.5) WITHIN GROUP (ORDER BY total_min::float8)),
                'avg_biz_min', round(avg(biz_min)), 'median_biz_min', round(percentile_cont(0.5) WITHIN GROUP (ORDER BY biz_min::float8)),
                -- by working time
                'lt15', count(*) FILTER (WHERE biz_min < 15), 'lt60', count(*) FILTER (WHERE biz_min >= 15 AND biz_min < 60),
                'lt240', count(*) FILTER (WHERE biz_min >= 60 AND biz_min < 240), 'gt240', count(*) FILTER (WHERE biz_min >= 240),
                'by_seller', (SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.leads DESC, x.full_name), '[]'::jsonb) FROM (
                    SELECT sp.owner AS id, pr.full_name, count(*) AS leads, count(sp.first_out) AS called,
                           count(*) FILTER (WHERE sp.first_out IS NULL AND sp.is_open) AS waiting,
                           round(percentile_cont(0.5) WITHIN GROUP (ORDER BY sp.biz_min::float8)) AS median_biz_min
                    FROM sp LEFT JOIN public.profiles pr ON pr.id = sp.owner GROUP BY sp.owner, pr.full_name) x)) FROM sp),
    'attention', jsonb_build_object(
      'totals', jsonb_build_object('overdue_tasks', (SELECT count(*) FROM a_tasks), 'stale_leads', (SELECT count(*) FROM a_stale),
                                   'idle_leads', (SELECT count(*) FROM a_idle), 'missed_unanswered', (SELECT count(*) FROM a_missed)),
      'overdue_tasks', (SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.due_date DESC), '[]'::jsonb)
                        FROM (SELECT * FROM a_tasks ORDER BY due_date DESC LIMIT 50) x),
      'stale_leads', (SELECT COALESCE(jsonb_agg(to_jsonb(x) - 'stage_changed_at' ORDER BY x.stage_changed_at DESC), '[]'::jsonb)
                      FROM (SELECT * FROM a_stale ORDER BY stage_changed_at DESC LIMIT 50) x),
      'idle_leads', (SELECT COALESCE(jsonb_agg(to_jsonb(x) - 'created_at' ORDER BY x.created_at DESC), '[]'::jsonb)
                     FROM (SELECT * FROM a_idle ORDER BY created_at DESC LIMIT 50) x),
      'missed_unanswered', (SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.last_missed_at DESC), '[]'::jsonb)
                            FROM (SELECT * FROM a_missed ORDER BY last_missed_at DESC LIMIT 50) x)
    )
  ) INTO r;
  RETURN r;
END $$;

-- ═══ 5. The round robin ════════════════════════════════════════════════════════════════════════════════════
CREATE TABLE IF NOT EXISTS public.crm_trigger_turns (
  trigger_id uuid PRIMARY KEY REFERENCES public.crm_triggers(id) ON DELETE CASCADE,
  users      jsonb NOT NULL,   -- the list this turn belongs to
  pos        bigint NOT NULL   -- the place that got the last bitim, from 1
);
ALTER TABLE public.crm_trigger_turns ENABLE ROW LEVEL SECURITY;   -- no policies: crm_trigger_execute only

-- 125's
CREATE OR REPLACE FUNCTION public.crm_trigger_execute(p_run bigint, p_dry_run boolean DEFAULT true, p_test_phones text[] DEFAULT '{}', p_now timestamptz DEFAULT now())
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  r public.crm_trigger_runs; t public.crm_triggers; l public.crm_leads;
  c jsonb; v_status text := 'done'; v_reason text; v_res jsonb; v_what text;
  v_task uuid; v_owner uuid; v_pos bigint; v_n int;
  tp public.sms_templates; cl public.clients; v_imp boolean; v_key text; v_campaign uuid; v_dry boolean;
  v_today date := (p_now AT TIME ZONE 'Asia/Tashkent')::date; v_max int; v_at timestamptz; v_day date;
  ep public.event_participants; v_ids uuid[]; v_chats text[]; v_names text; v_msg text;
BEGIN
  SELECT * INTO r FROM public.crm_trigger_runs WHERE id = p_run FOR UPDATE;
  IF NOT FOUND OR r.status <> 'running' THEN RETURN jsonb_build_object('status', 'noop'); END IF;
  SELECT * INTO t FROM public.crm_triggers WHERE id = r.trigger_id;
  -- the lock first: a seller's move in flight commits before we look (its entry is then the latest), and no move
  -- starts while we act — otherwise a stale run could override the seller's choice
  SELECT * INTO l FROM public.crm_leads WHERE id = r.lead_id FOR UPDATE;
  SELECT * INTO ep FROM public.event_participants WHERE id = r.participant_id;
  c := t.action_cfg;

  v_reason := public.crm_trigger_stale(r, t, l, ep, false);
  IF v_reason IS NOT NULL THEN
    v_status := 'skipped';
  ELSE
    BEGIN
      CASE t.action
      WHEN 'task_open' THEN
        IF COALESCE(c->>'kind', 'call') = 'call'
           AND EXISTS (SELECT 1 FROM public.crm_tasks WHERE lead_id = l.id AND kind = 'call' AND NOT is_done) THEN
          v_status := 'skipped'; v_reason := 'Ochiq qo''ng''iroq vazifasi bor';
        ELSE
          INSERT INTO public.crm_tasks (lead_id, kind, text, due_date, assignee_id, created_by, trigger_run_id)
          VALUES (l.id, COALESCE(c->>'kind', 'call'), COALESCE(c->>'text', ''),
                  public.crm_task_due(now(), COALESCE(c->'due', '{}'::jsonb)),
                  CASE WHEN COALESCE(c->>'assignee', 'owner') = 'owner' THEN l.responsible_user_id ELSE (c->>'assignee')::uuid END,
                  NULL, r.id)
          RETURNING id INTO v_task;
          v_res := jsonb_build_object('task_id', v_task); v_what := 'vazifa ochildi';
        END IF;
      WHEN 'tasks_close' THEN
        UPDATE public.crm_tasks SET is_done = true, result = 'Trigger yopdi'
        WHERE lead_id = l.id AND NOT is_done AND (COALESCE(c->>'scope', 'all') = 'all' OR trigger_run_id IS NOT NULL);
        GET DIAGNOSTICS v_n = ROW_COUNT;
        v_res := jsonb_build_object('closed', v_n); v_what := v_n || ' ta vazifa yopildi';
      WHEN 'stage_set' THEN
        IF l.stage_id = (c->>'stage_id')::uuid THEN
          v_status := 'skipped'; v_reason := 'Bitim allaqachon shu bosqichda';
        ELSE
          PERFORM set_config('fy.by_trigger', 'on', true);
          UPDATE public.crm_leads SET stage_id = (c->>'stage_id')::uuid, loss_reason = COALESCE(c->>'loss_reason', loss_reason)
          WHERE id = l.id;
          PERFORM set_config('fy.by_trigger', 'off', true);
          v_res := jsonb_build_object('stage_id', c->>'stage_id');
          v_what := 'bosqich o''zgardi: ' || (SELECT name FROM public.crm_stages WHERE id = (c->>'stage_id')::uuid);
        END IF;
      WHEN 'owner_set' THEN
        -- 126: the turn is a PLACE in the list, not a person (a name written twice has two turns), kept in its own row:
        -- a deleted bitim takes its run with it and must not move the turn. Another list starts from its beginning.
        SELECT pos INTO v_pos FROM public.crm_trigger_turns WHERE trigger_id = t.id AND users = c->'users' FOR UPDATE;
        SELECT u.id, u.pos INTO v_owner, v_pos
        FROM unnest(ARRAY(SELECT jsonb_array_elements_text(COALESCE(c->'users', '[]'::jsonb))::uuid)) WITH ORDINALITY AS u(id, pos)
        JOIN public.profiles p ON p.id = u.id AND p.is_active
        ORDER BY (c->>'mode' = 'round_robin' AND u.pos <= COALESCE(v_pos, 0)), u.pos LIMIT 1;
        IF v_owner IS NULL THEN
          v_status := 'skipped'; v_reason := 'Faol xodim yo''q';
        ELSE
          PERFORM set_config('fy.by_trigger', 'on', true);   -- crm_owner_event: no owner_set answers this
          UPDATE public.crm_leads SET responsible_user_id = v_owner WHERE id = l.id;
          PERFORM set_config('fy.by_trigger', 'off', true);
          IF c->>'mode' = 'round_robin' THEN
            INSERT INTO public.crm_trigger_turns (trigger_id, users, pos) VALUES (t.id, c->'users', v_pos)
            ON CONFLICT (trigger_id) DO UPDATE SET users = EXCLUDED.users, pos = EXCLUDED.pos;
          END IF;
          v_res := jsonb_build_object('owner', v_owner);
          v_what := 'mas''ul: ' || COALESCE((SELECT full_name FROM public.profiles WHERE id = v_owner), '—');
        END IF;
      WHEN 'sms' THEN
        SELECT * INTO tp FROM public.sms_templates WHERE id = (c->>'template_id')::uuid;
        SELECT * INTO cl FROM public.clients WHERE id = COALESCE(l.client_id, ep.contact_id);
        IF cl.id IS NULL AND l.id IS NULL THEN   -- a participant without a card: theirs by phone (its "no SMS" counts), else the bare number
          SELECT * INTO cl FROM public.clients WHERE phone = public.normalize_phone(ep.phone);
          IF cl.id IS NULL THEN cl.phone := public.normalize_phone(ep.phone); END IF;
        END IF;
        v_imp := COALESCE((c->>'important')::boolean, false);
        -- what goes out is Eskiz's approved pattern (a moderator may have changed our text), its blanks filled (125)
        v_msg := public.crm_sms_fill(tp.text, tp.pattern, public.crm_sms_vals(t.pipeline_id, cl, ep));
        IF tp.id IS NULL OR tp.status <> 'approved' OR tp.hidden OR tp.kind IS NULL OR NOT public.crm_sms_usable(tp.text, tp.pattern) THEN
          v_status := 'skipped'; v_reason := 'Shablon yaroqsiz';
        ELSIF cl.id IS NULL AND l.id IS NOT NULL THEN
          v_status := 'skipped'; v_reason := 'Mijoz yo''q';
        ELSIF cl.phone IS NULL OR cl.phone !~ '^\+998\d{9}$' THEN
          v_status := 'skipped'; v_reason := 'Raqam noto''g''ri';
        ELSIF cl.sms_opt_out THEN
          v_status := 'skipped'; v_reason := 'Mijoz SMS''dan voz kechgan';
        ELSIF public.crm_trigger_event_over(t, l, tp, v_today) THEN
          v_status := 'skipped'; v_reason := 'Tadbir o''tgan';
        ELSIF v_msg IS NULL THEN
          v_status := 'skipped'; v_reason := public.crm_sms_lack(tp.text, public.crm_sms_vals(t.pipeline_id, cl, ep));
        ELSE
          v_key := public.sms_text_key(v_msg);   -- the filled text: a second payment's sum is another SMS
          v_at := public.sms_next_send(tp.kind, p_now);   -- an advertising text outside 09:00–18:00 waits, important or not
          v_dry := p_dry_run AND NOT (cl.phone = ANY (COALESCE(p_test_phones, '{}')));
          -- one number at a time: two runs for the same phone can't both pass the limits
          PERFORM pg_advisory_xact_lock(hashtext('sms:' || cl.phone));
          -- what waits for this number but no longer holds (the bitim left the stage and came back) frees its place first
          PERFORM public.crm_sms_recheck(m.id, p_now) FROM public.sms_messages m JOIN public.sms_campaigns s ON s.id = m.campaign_id
          WHERE m.phone = cl.phone AND m.status = 'queued' AND s.trigger_run_id IS NOT NULL AND s.send_at > p_now;
          -- the limits count only sends of the same kind: dry runs don't use up the real ones
          -- ponytail: limits count done sms runs by result jsonb (no index on phone); a column + index if runs grow large
          SELECT sms_per_lead_max INTO v_max FROM public.crm_pipelines WHERE id = t.pipeline_id;
          IF t.event_cfg->>'photos' = 'true' AND public.crm_photos_had(t.id, cl.phone) THEN
            v_status := 'skipped'; v_reason := 'Bu tadbir suratlari shu raqamga yuborilgan';
          ELSIF EXISTS (SELECT 1 FROM public.crm_trigger_runs x WHERE x.lead_id = l.id AND x.status = 'done' AND x.result->>'text_key' = v_key
                AND COALESCE((x.result->>'dry_run')::boolean, false) = v_dry) THEN
            v_status := 'skipped'; v_reason := 'Bu matn bitimga yuborilgan';
          ELSIF v_imp AND EXISTS (SELECT 1 FROM public.crm_trigger_runs x WHERE x.status = 'done' AND x.result->>'phone' = cl.phone
                        AND x.result->>'text_key' = v_key AND public.crm_run_sms_day(x.result, x.finished_at) = (v_at AT TIME ZONE 'Asia/Tashkent')::date
                AND COALESCE((x.result->>'dry_run')::boolean, false) = v_dry) THEN
            v_status := 'skipped'; v_reason := 'Bugun shu raqamga yuborilgan';
          ELSIF NOT v_imp AND (SELECT count(*) FROM public.crm_trigger_runs x WHERE x.lead_id = l.id AND x.status = 'done'
                               AND x.result ? 'text_key' AND NOT COALESCE((x.result->>'important')::boolean, false)
                AND COALESCE((x.result->>'dry_run')::boolean, false) = v_dry) >= v_max THEN
            v_status := 'skipped'; v_reason := 'Bitim bo''yicha chegara (' || v_max || ')';
          ELSE
            -- one ordinary trigger SMS per number per day (whatever the text): a taken day moves this one to the next day's 09:00
            WHILE NOT v_imp LOOP
              v_day := (v_at AT TIME ZONE 'Asia/Tashkent')::date;
              EXIT WHEN NOT EXISTS (SELECT 1 FROM public.crm_trigger_runs x WHERE x.status = 'done' AND x.result->>'phone' = cl.phone
                                    AND (NOT COALESCE((x.result->>'important')::boolean, false) OR x.result->>'text_key' = v_key)
                                    AND public.crm_run_sms_day(x.result, x.finished_at) = v_day
                                    AND COALESCE((x.result->>'dry_run')::boolean, false) = v_dry);
              v_at := (v_day + 1 + time '09:00') AT TIME ZONE 'Asia/Tashkent';
            END LOOP;
            v_res := jsonb_build_object('template_id', tp.id, 'text_key', v_key, 'phone', cl.phone, 'important', v_imp, 'dry_run', v_dry, 'send_at', v_at);
            IF v_dry THEN
              v_what := 'SMS — sinov rejimi, yuborilmadi';
            ELSE
              INSERT INTO public.sms_campaigns (kind, text, created_by, created_at, send_at, template_id, any_hour, trigger_run_id)
              VALUES (tp.kind, v_msg, NULL, p_now, v_at, tp.id, true, r.id) RETURNING id INTO v_campaign;
              INSERT INTO public.sms_messages (campaign_id, client_id, phone, text) VALUES (v_campaign, cl.id, cl.phone, v_msg);
              PERFORM pg_notify('sms_outbox', v_campaign::text);
              v_res := v_res || jsonb_build_object('campaign_id', v_campaign);
              v_what := CASE WHEN v_at > p_now THEN 'SMS navbatda, ' || to_char(v_at AT TIME ZONE 'Asia/Tashkent', 'DD.MM HH24:MI') || ' da ketadi' ELSE 'SMS yuborildi' END;
            END IF;
          END IF;
        END IF;
      WHEN 'notify_staff' THEN
        v_ids := CASE WHEN COALESCE(c->>'to', 'owner') = 'owner' THEN ARRAY[l.responsible_user_id]
                      ELSE ARRAY(SELECT jsonb_array_elements_text(COALESCE(c->'users', '[]'::jsonb))::uuid) END;
        SELECT array_agg(telegram_chat_id::text) FILTER (WHERE telegram_chat_id IS NOT NULL),
               COALESCE(string_agg(full_name, ', ' ORDER BY full_name) FILTER (WHERE telegram_chat_id IS NOT NULL) || COALESCE(' (Start bosmagan: ' || string_agg(full_name, ', ' ORDER BY full_name) FILTER (WHERE telegram_chat_id IS NULL) || ')', ''),
                        string_agg(full_name, ', ' ORDER BY full_name))
        INTO v_chats, v_names FROM public.profiles WHERE id = ANY (v_ids) AND COALESCE(is_active, true);
        IF v_names IS NULL THEN
          v_status := 'skipped'; v_reason := CASE WHEN COALESCE(c->>'to', 'owner') = 'owner' THEN 'Bitimda mas''ul yo''q' ELSE 'Faol xodim yo''q' END;
        ELSIF v_chats IS NULL THEN
          v_status := 'skipped'; v_reason := 'Botda Start bosilmagan: ' || v_names;
        ELSE
          -- the worker sends it after this commits
          v_res := jsonb_build_object('chats', to_jsonb(v_chats), 'text', COALESCE(c->>'text', t.name), 'lead_id', l.id,
                     'lead', COALESCE((SELECT full_name FROM public.clients WHERE id = l.client_id), l.name),
                     'stage', (SELECT name FROM public.crm_stages WHERE id = l.stage_id), 'pipeline', (SELECT name FROM public.crm_pipelines WHERE id = l.pipeline_id));
          v_what := 'xodimga xabar: ' || v_names;
        END IF;
      END CASE;
    EXCEPTION WHEN OTHERS THEN
      v_status := 'failed'; v_reason := SQLERRM; v_res := NULL;
    END;
  END IF;

  UPDATE public.crm_trigger_runs SET status = v_status, reason = v_reason, result = v_res, finished_at = p_now WHERE id = p_run;
  IF v_status = 'done' AND l.id IS NOT NULL THEN
    INSERT INTO public.crm_notes (lead_id, kind, text, meta, created_by)
    VALUES (l.id, 'trigger', 'Trigger «' || t.name || '»: ' || v_what,
            jsonb_build_object('trigger_id', t.id, 'run_id', r.id, 'action', t.action), NULL);
  END IF;
  RETURN jsonb_build_object('status', v_status, 'reason', v_reason, 'result', v_res);
END $$;

-- A run that is due now wakes the worker (LISTEN crm_triggers): a new lead shouldn't sit half a minute with the default owner
CREATE OR REPLACE FUNCTION public.crm_trigger_wake()
RETURNS trigger LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  PERFORM pg_notify('crm_triggers', '');
  RETURN NULL;
END $$;
DROP TRIGGER IF EXISTS trigger_crm_trigger_wake ON public.crm_trigger_runs;
CREATE TRIGGER trigger_crm_trigger_wake AFTER INSERT ON public.crm_trigger_runs
  FOR EACH ROW WHEN (NEW.due_at <= now()) EXECUTE FUNCTION public.crm_trigger_wake();

COMMIT;
