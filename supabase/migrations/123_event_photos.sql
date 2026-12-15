-- 123: CRM triggers, part 6 — event photos (docs/superpowers/plans/2026-12-15-crm-triggers-part6-photos.md).
-- Eskiz approves an SMS text together with its link, before the photos exist: every event gets a short address that
-- never changes (https://api.fikryetakchilari.uz/r/bn13) and points wherever the photos end up.

-- Its own table, not columns on events: an UPDATE there wakes the FY app push (105), the activity log and updated_at
CREATE TABLE IF NOT EXISTS public.event_photos (
  event_id   uuid PRIMARY KEY REFERENCES public.events(id) ON DELETE CASCADE,
  code       text NOT NULL UNIQUE CHECK (code ~ '^[a-z0-9][a-z0-9-]{1,29}$'),
  url        text CHECK (url ~* '^https?://[^[:space:]]+$'),
  url_at     timestamptz,                 -- since when the link is there (an SMS slot needs it before the slot)
  opens      int NOT NULL DEFAULT 0,
  warned_at  timestamptz,                 -- the "no photos yet" message went out
  updated_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.event_photos ENABLE ROW LEVEL SECURITY;   -- read and written through the functions below

-- "Biznes nonushta 13" → bn13: the words' first letters + the first number; taken → bn13-2
CREATE OR REPLACE FUNCTION public.event_photos_code(p_name text)
RETURNS text LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
DECLARE v text; w text; base text; n int := 1;
BEGIN
  base := '';
  FOREACH w IN ARRAY regexp_split_to_array(lower(regexp_replace(COALESCE(p_name, ''), '[''’‘ʻ`]', '', 'g')), '[^a-z0-9]+') LOOP
    IF w ~ '^[a-z]' THEN base := base || left(w, 1); END IF;
  END LOOP;
  base := left(base, 8) || COALESCE(substring(p_name FROM '\d{1,6}'), '');
  IF base !~ '^[a-z0-9][a-z0-9-]{1,29}$' THEN base := 'ev'; END IF;
  v := base;
  WHILE EXISTS (SELECT 1 FROM public.event_photos WHERE code = v) LOOP n := n + 1; v := base || '-' || n; END LOOP;
  RETURN v;
END $$;

CREATE OR REPLACE FUNCTION public.event_photos_make()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  INSERT INTO public.event_photos (event_id, code) VALUES (NEW.id, public.event_photos_code(NEW.name)) ON CONFLICT DO NOTHING;
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN RAISE WARNING 'event_photos_make: %', SQLERRM; RETURN NULL;   -- never in the way of a new event
END $$;
DROP TRIGGER IF EXISTS trigger_event_photos_make ON public.events;
CREATE TRIGGER trigger_event_photos_make AFTER INSERT ON public.events FOR EACH ROW EXECUTE FUNCTION public.event_photos_make();
DO $$ DECLARE e record; BEGIN
  FOR e IN SELECT id, name FROM public.events x WHERE NOT EXISTS (SELECT 1 FROM public.event_photos p WHERE p.event_id = x.id) ORDER BY created_at, id LOOP
    INSERT INTO public.event_photos (event_id, code) VALUES (e.id, public.event_photos_code(e.name));
  END LOOP;
END $$;

-- Does this text hold this code's link (and not a longer code's: bn13 is not in /r/bn134)
CREATE OR REPLACE FUNCTION public.has_photos_link(p_text text, p_code text)
RETURNS boolean LANGUAGE sql IMMUTABLE AS $$ SELECT COALESCE(p_text ~ ('/r/' || p_code || '([^a-z0-9-]|$)'), false) $$;
-- Once a client holds the address in an SMS, it stays
CREATE OR REPLACE FUNCTION public.event_photos_locked(p_code text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (SELECT 1 FROM public.sms_messages WHERE status NOT IN ('failed', 'cancelled') AND text LIKE '%/r/%' AND public.has_photos_link(text, p_code)) $$;

CREATE OR REPLACE FUNCTION public.set_event_photos(p_event uuid, p_code text, p_url text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE cur public.event_photos; v_code text := lower(btrim(COALESCE(p_code, ''))); v_url text := NULLIF(btrim(COALESCE(p_url, '')), '');
BEGIN
  IF NOT public.has_permission(auth.uid(), 'tadbirlar') THEN RAISE EXCEPTION 'Ruxsat yo''q' USING ERRCODE = 'insufficient_privilege'; END IF;
  SELECT * INTO cur FROM public.event_photos WHERE event_id = p_event FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Tadbir topilmadi' USING ERRCODE = 'no_data_found'; END IF;
  IF v_code <> cur.code THEN
    IF public.event_photos_locked(cur.code) THEN RAISE EXCEPTION 'Qisqa havola SMS''da ketgan, endi o''zgarmaydi' USING ERRCODE = 'check_violation'; END IF;
    IF v_code !~ '^[a-z0-9][a-z0-9-]{1,29}$' THEN RAISE EXCEPTION 'Qisqa havolada faqat lotin harflari, raqam va chiziqcha bo''ladi' USING ERRCODE = 'check_violation'; END IF;
    IF EXISTS (SELECT 1 FROM public.event_photos WHERE code = v_code) THEN RAISE EXCEPTION 'Bu qisqa havola boshqa tadbirda bor' USING ERRCODE = 'check_violation'; END IF;
  END IF;
  IF v_url IS NOT NULL AND v_url !~* '^https?://[^[:space:]]+$' THEN RAISE EXCEPTION 'Havola https:// bilan boshlanishi kerak' USING ERRCODE = 'check_violation'; END IF;
  UPDATE public.event_photos
  SET code = v_code, url = v_url, url_at = CASE WHEN v_url IS NULL THEN NULL WHEN cur.url IS NULL THEN now() ELSE cur.url_at END,
      updated_by = auth.uid(), updated_at = now()
  WHERE event_id = p_event;
END $$;

-- The redirect (worker only): NULL = no such code; url NULL = not ready. Counts only real visits.
CREATE OR REPLACE FUNCTION public.event_photos_open(p_code text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE r jsonb;
BEGIN
  UPDATE public.event_photos SET opens = opens + 1 WHERE code = p_code AND url IS NOT NULL;
  SELECT jsonb_build_object('url', p.url, 'name', e.name) INTO r FROM public.event_photos p JOIN public.events e ON e.id = p.event_id WHERE p.code = p_code;
  RETURN r;
END $$;

-- What the event page shows
CREATE OR REPLACE FUNCTION public.event_photos_status(p_event uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE p public.event_photos; t record; r jsonb;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT (public.has_permission(auth.uid(), 'tadbirlar') OR public.has_permission(auth.uid(), 'sotuv-crmn')) THEN
    RAISE EXCEPTION 'Ruxsat yo''q' USING ERRCODE = 'insufficient_privilege';
  END IF;
  SELECT * INTO p FROM public.event_photos WHERE event_id = p_event;
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT x.id, x.pipeline_id, x.event_cfg, (x.enabled AND pl.triggers_enabled) AS on_ INTO t
  FROM public.crm_triggers x JOIN public.crm_pipelines pl ON pl.id = x.pipeline_id AND pl.event_id = p_event
  WHERE x.archived_at IS NULL AND x.event_cfg->>'photos' = 'true' ORDER BY (x.enabled AND pl.triggers_enabled) DESC, x.created_at LIMIT 1;
  WITH runs AS (   -- one line per phone: the SMS's own state when it went out, else the run's
    SELECT CASE WHEN m.id IS NOT NULL AND m.status IN ('queued', 'sent', 'delivered') THEN 'sent' WHEN m.id IS NULL AND r.status IN ('pending', 'running') THEN 'waiting' ELSE 'failed' END AS st,
           CASE WHEN m.status = 'check' THEN 'Tekshirish kerak' WHEN m.id IS NOT NULL THEN 'SMS yetmadi' WHEN (r.result->>'dry_run')::boolean THEN 'Sinov rejimi' ELSE COALESCE(r.reason, 'Xato') END AS why
    FROM public.crm_trigger_runs r
    JOIN public.crm_triggers x ON x.id = r.trigger_id AND x.event_cfg->>'photos' = 'true'
    JOIN public.crm_pipelines pl ON pl.id = x.pipeline_id AND pl.event_id = p_event
    LEFT JOIN public.sms_campaigns c ON c.trigger_run_id = r.id LEFT JOIN public.sms_messages m ON m.campaign_id = c.id
    WHERE r.participant_id IS NOT NULL)
  SELECT jsonb_build_object('code', p.code, 'url', p.url, 'opens', p.opens, 'locked', public.event_photos_locked(p.code),
    'recipients', (SELECT count(DISTINCT COALESCE(c.phone, public.normalize_phone(ep.phone), ep.id::text)) FROM public.event_participants ep LEFT JOIN public.clients c ON c.id = ep.contact_id
                   WHERE ep.event_id = p_event AND ep.paid > 0 AND ep.no_show_at IS NULL),
    'trigger', CASE WHEN t.id IS NOT NULL THEN jsonb_build_object('pipeline_id', t.pipeline_id, 'on', t.on_, 'days', (t.event_cfg->>'days')::int, 'at', t.event_cfg->>'at') END,
    'sent', (SELECT count(*) FROM runs WHERE st = 'sent'), 'waiting', (SELECT count(*) FROM runs WHERE st = 'waiting'),
    'failed', COALESCE((SELECT jsonb_agg(jsonb_build_object('reason', why, 'n', n) ORDER BY n DESC) FROM (SELECT why, count(*) AS n FROM runs WHERE st = 'failed' GROUP BY why) f), '[]'::jsonb)) INTO r;
  RETURN r;
END $$;

-- ── The photo trigger
-- Switched on (or edited while on) only with a text that holds this event's link
CREATE OR REPLACE FUNCTION public.crm_photo_trigger_guard()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_code text;
BEGIN
  IF NEW.event_cfg->>'photos' IS DISTINCT FROM 'true' THEN RETURN NEW; END IF;
  IF NEW.event <> 'event_after' OR NEW.action <> 'sms' OR NEW.event_cfg->>'audience' IS DISTINCT FROM 'participants' THEN
    RAISE EXCEPTION 'Suratlar SMS''i faqat tadbirdan keyin to''lagan ishtirokchilarga yuboriladi' USING ERRCODE = 'check_violation';
  END IF;
  IF NOT NEW.enabled OR NEW.archived_at IS NOT NULL THEN RETURN NEW; END IF;
  SELECT ph.code INTO v_code FROM public.crm_pipelines p JOIN public.event_photos ph ON ph.event_id = p.event_id WHERE p.id = NEW.pipeline_id;
  IF v_code IS NULL THEN RAISE EXCEPTION 'Voronka tadbirga bog''lanmagan' USING ERRCODE = 'check_violation'; END IF;
  IF NOT public.has_photos_link((SELECT pattern FROM public.sms_templates WHERE id::text = NEW.action_cfg->>'template_id'), v_code) THEN
    RAISE EXCEPTION 'SMS matnida shu tadbirning suratlar havolasi yo''q: /r/%', v_code USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS trigger_crm_photo_trigger_guard ON public.crm_triggers;
CREATE TRIGGER trigger_crm_photo_trigger_guard BEFORE INSERT OR UPDATE ON public.crm_triggers
  FOR EACH ROW EXECUTE FUNCTION public.crm_photo_trigger_guard();

-- Re-checked when the SMS goes (122's crm_trigger_execute asks): the link is there and the text still holds it
CREATE OR REPLACE FUNCTION public.crm_photos_ready(p_trigger uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (SELECT 1 FROM public.crm_triggers t JOIN public.crm_pipelines p ON p.id = t.pipeline_id JOIN public.event_photos ph ON ph.event_id = p.event_id AND ph.url IS NOT NULL
                 JOIN public.sms_templates s ON s.id::text = t.action_cfg->>'template_id' WHERE t.id = p_trigger AND public.has_photos_link(s.pattern, ph.code)) $$;

-- The worker's photo scan. Slots: the trigger's time every day from day N to day 14 after the event's last day; the
-- SMS goes at the first slot the link was there for. Returns the messages to send: [{chats, text}].
CREATE OR REPLACE FUNCTION public.crm_photos_scan()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE t record; v_due timestamptz; v_slot timestamptz; v_chats jsonb; notes jsonb := '[]'::jsonb; v_today date := (now() AT TIME ZONE 'Asia/Tashkent')::date;
BEGIN
  FOR t IN
    SELECT x.id, x.event_cfg, greatest(x.enabled_at, p.triggers_on_at) AS since, e.id AS ev, e.name, e.manager_id,
           (COALESCE(e.end_date, e.date) AT TIME ZONE 'Asia/Tashkent')::date AS last_day, ph.url, ph.url_at, ph.warned_at, ph.code
    FROM public.crm_triggers x JOIN public.crm_pipelines p ON p.id = x.pipeline_id AND p.triggers_enabled
    JOIN public.events e ON e.id = p.event_id JOIN public.event_photos ph ON ph.event_id = e.id
    WHERE x.event_cfg->>'photos' = 'true' AND x.enabled AND x.archived_at IS NULL
  LOOP
    BEGIN
      v_due := (t.last_day + (t.event_cfg->>'days')::int + (t.event_cfg->>'at')::time) AT TIME ZONE 'Asia/Tashkent';
      CONTINUE WHEN v_due IS NULL OR EXISTS (SELECT 1 FROM public.crm_trigger_fires WHERE trigger_id = t.id AND due_at = v_due);

      -- two days after the event and still no link: a task for the responsible person, once per event
      IF t.url IS NULL AND v_today BETWEEN t.last_day + 2 AND t.last_day + 14 THEN
        INSERT INTO public.tasks (title, event_id, assignee_id, due_date, external_id, created_by)
        VALUES ('Rasmlar havolasini qo''ying', t.ev, t.manager_id, greatest(v_today, t.last_day + (t.event_cfg->>'days')::int), 'photos:' || t.ev, NULL)
        ON CONFLICT (external_id) DO NOTHING;
      END IF;

      IF v_today > t.last_day + greatest(14, (t.event_cfg->>'days')::int) THEN
        -- too late: one line in the history, unless it was switched on only after that
        IF t.since <= v_due + interval '15 days' THEN
          INSERT INTO public.crm_trigger_fires (trigger_id, due_at) VALUES (t.id, v_due);
          INSERT INTO public.crm_trigger_runs (trigger_id, event_key, due_at, status, reason, finished_at)
          VALUES (t.id, 'photos-expired:' || extract(epoch FROM v_due)::bigint, v_due, 'cancelled', 'Rasmlar havolasi 14 kun ichida qo''yilmadi', now()) ON CONFLICT DO NOTHING;
        END IF;
        CONTINUE;
      END IF;
      CONTINUE WHEN now() < v_due;
      v_slot := v_due + make_interval(days => floor(extract(epoch FROM now() - v_due) / 86400)::int);
      CONTINUE WHEN v_slot < t.since OR v_slot <= now() - interval '12 hours';   -- switched on after it, or a long outage: the next one

      IF t.url IS NOT NULL THEN
        IF t.url_at <= v_slot THEN
          INSERT INTO public.crm_trigger_fires (trigger_id, due_at) VALUES (t.id, v_due);
          PERFORM public.crm_queue_participants(t.id, t.ev, v_due, v_slot);
        END IF;
      ELSE
        INSERT INTO public.crm_trigger_runs (trigger_id, event_key, due_at, status, reason, finished_at)
        VALUES (t.id, 'photos-hold:' || extract(epoch FROM v_due)::bigint, v_slot, 'skipped', 'Rasmlar havolasi hali qo''yilmagan — kutilmoqda', now()) ON CONFLICT DO NOTHING;
        IF t.warned_at IS NULL THEN
          UPDATE public.event_photos SET warned_at = now() WHERE event_id = t.ev;
          SELECT jsonb_agg(DISTINCT telegram_chat_id::text) INTO v_chats FROM public.profiles
          WHERE (id = t.manager_id OR role = 'admin') AND COALESCE(is_active, true) AND telegram_chat_id IS NOT NULL;
          IF v_chats IS NOT NULL THEN
            notes := notes || jsonb_build_object('chats', v_chats, 'text', '«' || t.name || '»: rasmlar havolasi qo''yilmagan, SMS to''xtab turibdi. Havolani tadbir sahifasidagi «Suratlar» bo''limiga qo''ying — SMS keyingi ' || (t.event_cfg->>'at') || ' da ketadi.');
          END IF;
        END IF;
      END IF;
    EXCEPTION WHEN OTHERS THEN RAISE WARNING 'crm_photos_scan %: %', t.id, SQLERRM;
    END;
  END LOOP;
  RETURN notes;
END $$;

REVOKE ALL ON FUNCTION public.event_photos_code(text), public.event_photos_locked(text), public.event_photos_open(text), public.crm_photos_ready(uuid), public.crm_photos_scan() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.set_event_photos(uuid, text, text), public.event_photos_status(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_event_photos(uuid, text, text), public.event_photos_status(uuid) TO authenticated;
