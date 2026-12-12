-- 116: several people on one task, 1–5, like Trello (2026-12-12).
-- task_assignees holds the set; tasks.assignee_id stays as the FIRST of them, so everything that reads one owner
-- (the Telegram bot's insert, copy, older clients, the connector's "assignee", the Todoist sync) keeps working:
--   * a write that sets tasks.assignee_id (the old one-owner way) makes the set that one person;
--   * set_task_assignees(task, ids[]) replaces the whole set and makes ids[1] the first.
-- An outside person (tasks.assignee_name) stays a single name instead of staff, as before.
-- dm_sent_at: amo-sync's "you have a new task" private message, once per person (old rows are marked as sent).
BEGIN;

CREATE TABLE public.task_assignees (
  task_id    uuid NOT NULL REFERENCES public.tasks(id) ON DELETE CASCADE,
  staff_id   uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  dm_sent_at timestamptz,
  PRIMARY KEY (task_id, staff_id)
);
CREATE INDEX task_assignees_staff_idx ON public.task_assignees (staff_id);

INSERT INTO public.task_assignees (task_id, staff_id, created_at, dm_sent_at)
SELECT id, assignee_id, created_at, now() FROM public.tasks WHERE assignee_id IS NOT NULL;

-- At most 5 people; the task row is locked so two writers can't both add the fifth
CREATE FUNCTION public.task_assignees_cap()
RETURNS trigger LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  PERFORM 1 FROM public.tasks WHERE id = NEW.task_id FOR UPDATE;
  IF (SELECT count(*) FROM public.task_assignees WHERE task_id = NEW.task_id) >= 5 THEN
    RAISE EXCEPTION 'task_assignees_max' USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER task_assignees_cap BEFORE INSERT ON public.task_assignees
  FOR EACH ROW EXECUTE FUNCTION public.task_assignees_cap();

-- The old one-owner write: tasks.assignee_id set → the set is that one person (skipped inside set_task_assignees)
CREATE FUNCTION public.tasks_sync_assignees()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF current_setting('fy.task_assignees', true) = 'on' THEN RETURN NULL; END IF;
  IF TG_OP = 'UPDATE' THEN
    DELETE FROM public.task_assignees WHERE task_id = NEW.id AND staff_id IS DISTINCT FROM NEW.assignee_id;
  END IF;
  IF NEW.assignee_id IS NOT NULL THEN
    INSERT INTO public.task_assignees (task_id, staff_id) VALUES (NEW.id, NEW.assignee_id) ON CONFLICT DO NOTHING;
  END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER tasks_sync_assignees AFTER INSERT ON public.tasks
  FOR EACH ROW EXECUTE FUNCTION public.tasks_sync_assignees();
CREATE TRIGGER tasks_sync_assignees_upd AFTER UPDATE OF assignee_id ON public.tasks
  FOR EACH ROW WHEN (OLD.assignee_id IS DISTINCT FROM NEW.assignee_id) EXECUTE FUNCTION public.tasks_sync_assignees();

-- Replace a task's people in one go; ids[1] becomes tasks.assignee_id. Staff only (RLS of 066: every staff edits every task).
CREATE FUNCTION public.set_task_assignees(p_task uuid, p_staff uuid[])
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_ids uuid[];
BEGIN
  IF NOT public.is_staff(auth.uid()) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  SELECT coalesce(array_agg(id ORDER BY o), '{}') INTO v_ids
  FROM (SELECT id, min(o) AS o FROM unnest(coalesce(p_staff, '{}')) WITH ORDINALITY u(id, o) WHERE id IS NOT NULL GROUP BY id) s;
  IF cardinality(v_ids) > 5 THEN RAISE EXCEPTION 'task_assignees_max' USING ERRCODE = 'check_violation'; END IF;
  -- a new person must be an active staff member; someone already on the task may stay even if deactivated since
  IF EXISTS (SELECT 1 FROM unnest(v_ids) i
             WHERE NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = i AND p.is_active IS DISTINCT FROM false)
               AND NOT EXISTS (SELECT 1 FROM public.task_assignees a WHERE a.task_id = p_task AND a.staff_id = i)) THEN
    RAISE EXCEPTION 'task_assignee_unknown' USING ERRCODE = 'foreign_key_violation';
  END IF;

  PERFORM set_config('fy.task_assignees', 'on', true);
  UPDATE public.tasks
     SET assignee_id = v_ids[1], assignee_name = CASE WHEN cardinality(v_ids) > 0 THEN NULL ELSE assignee_name END
   WHERE id = p_task;
  IF NOT FOUND THEN
    PERFORM set_config('fy.task_assignees', '', true);
    RAISE EXCEPTION 'task_not_found' USING ERRCODE = 'no_data_found';
  END IF;
  DELETE FROM public.task_assignees WHERE task_id = p_task AND NOT (staff_id = ANY (v_ids));
  INSERT INTO public.task_assignees (task_id, staff_id)
  SELECT p_task, i FROM unnest(v_ids) WITH ORDINALITY u(i, o) ORDER BY o ON CONFLICT DO NOTHING;
  PERFORM set_config('fy.task_assignees', '', true);
END $$;
REVOKE ALL ON FUNCTION public.set_task_assignees(uuid, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_task_assignees(uuid, uuid[]) TO authenticated;

ALTER TABLE public.task_assignees ENABLE ROW LEVEL SECURITY;
CREATE POLICY "task assignees select staff" ON public.task_assignees FOR SELECT USING (public.is_staff(auth.uid()));
CREATE POLICY "task assignees insert staff" ON public.task_assignees FOR INSERT WITH CHECK (public.is_staff(auth.uid()));
CREATE POLICY "task assignees update staff" ON public.task_assignees FOR UPDATE
  USING (public.is_staff(auth.uid())) WITH CHECK (public.is_staff(auth.uid()));
CREATE POLICY "task assignees delete staff" ON public.task_assignees FOR DELETE USING (public.is_staff(auth.uid()));
GRANT SELECT, INSERT, UPDATE, DELETE ON public.task_assignees TO authenticated;

-- "Nusxa olish" (071) keeps every person, and sends nobody a "new task" message for the copies
CREATE OR REPLACE FUNCTION public.copy_event_tasks(p_from uuid, p_to uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_base int := (SELECT COALESCE(MAX(sort_order), 0) FROM public.tasks WHERE event_id = p_to);
  v_n    int := 0;
  r      record;
  v_new  uuid;
BEGIN
  FOR r IN SELECT * FROM public.tasks WHERE event_id = p_from ORDER BY sort_order LOOP
    INSERT INTO public.tasks (event_id, section, title, assignee_id, assignee_name, sort_order)
    VALUES (p_to, r.section, r.title, r.assignee_id, r.assignee_name, v_base + r.sort_order)
    RETURNING id INTO v_new;
    INSERT INTO public.task_assignees (task_id, staff_id)
    SELECT v_new, a.staff_id FROM public.task_assignees a WHERE a.task_id = r.id ORDER BY a.created_at ON CONFLICT DO NOTHING;
    UPDATE public.task_assignees SET dm_sent_at = now() WHERE task_id = v_new;
    INSERT INTO public.task_attachments (task_id, title, url, file_path, file_size)
    SELECT v_new, a.title, a.url, a.file_path, a.file_size FROM public.task_attachments a WHERE a.task_id = r.id;
    v_n := v_n + 1;
  END LOOP;
  RETURN v_n;
END;
$$;

COMMIT;
