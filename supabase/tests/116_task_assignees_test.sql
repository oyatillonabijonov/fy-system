-- Behavioural tests for migration 116 (several people on a task). THROWAWAY DB only.
\set ON_ERROR_STOP on
\ir _helpers.sql
DO $staff$ BEGIN
  PERFORM pg_temp.make_staff('a1160000-0000-0000-0000-000000000001', 'a116@fy.uz', 'Bir116', 'xodim');
  PERFORM pg_temp.make_staff('a1160000-0000-0000-0000-000000000002', 'b116@fy.uz', 'Ikki116', 'xodim');
  PERFORM pg_temp.make_staff('a1160000-0000-0000-0000-000000000003', 'c116@fy.uz', 'Uch116', 'xodim');
  PERFORM pg_temp.make_staff('a1160000-0000-0000-0000-000000000004', 'd116@fy.uz', 'Tort116', 'xodim');
  PERFORM pg_temp.make_staff('a1160000-0000-0000-0000-000000000005', 'e116@fy.uz', 'Besh116', 'xodim');
  PERFORM pg_temp.make_staff('a1160000-0000-0000-0000-000000000006', 'f116@fy.uz', 'Olti116', 'xodim');
END $staff$;
INSERT INTO public.events (id, name, date) VALUES
  ('e1160000-0000-0000-0000-000000000001', 'Manba116', now()), ('e1160000-0000-0000-0000-000000000002', 'Nusxa116', now());
-- the old one-owner insert (the Telegram bot's way)
INSERT INTO public.tasks (id, title, event_id, assignee_id)
VALUES ('b1160000-0000-0000-0000-000000000001', 'Test 116', 'e1160000-0000-0000-0000-000000000001', 'a1160000-0000-0000-0000-000000000001');

GRANT USAGE ON SCHEMA public TO authenticated;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1160000-0000-0000-0000-000000000001', false);
DO $$
DECLARE v uuid[]; t public.tasks;
BEGIN
  SELECT array_agg(staff_id ORDER BY created_at) INTO v FROM public.task_assignees WHERE task_id = 'b1160000-0000-0000-0000-000000000001';
  IF v IS DISTINCT FROM ARRAY['a1160000-0000-0000-0000-000000000001']::uuid[] THEN RAISE EXCEPTION 'TEST 1 FAILED (one-owner insert makes the set): %', v; END IF;

  -- three people; the second one first
  PERFORM public.set_task_assignees('b1160000-0000-0000-0000-000000000001',
    ARRAY['a1160000-0000-0000-0000-000000000002', 'a1160000-0000-0000-0000-000000000001', 'a1160000-0000-0000-0000-000000000003', 'a1160000-0000-0000-0000-000000000002']::uuid[]);
  SELECT array_agg(staff_id ORDER BY staff_id) INTO v FROM public.task_assignees WHERE task_id = 'b1160000-0000-0000-0000-000000000001';
  IF cardinality(v) <> 3 THEN RAISE EXCEPTION 'TEST 2 FAILED (three people, duplicate dropped): %', v; END IF;
  SELECT * INTO t FROM public.tasks WHERE id = 'b1160000-0000-0000-0000-000000000001';
  IF t.assignee_id IS DISTINCT FROM 'a1160000-0000-0000-0000-000000000002' THEN RAISE EXCEPTION 'TEST 3 FAILED (ids[1] is the first): %', t.assignee_id; END IF;

  -- every one of the three finds it among "their" tasks
  IF (SELECT count(*) FROM public.task_assignees WHERE staff_id = 'a1160000-0000-0000-0000-000000000003' AND task_id = 'b1160000-0000-0000-0000-000000000001') <> 1 THEN
    RAISE EXCEPTION 'TEST 4 FAILED (third person not on the task)'; END IF;

  -- six is too many
  BEGIN
    PERFORM public.set_task_assignees('b1160000-0000-0000-0000-000000000001', ARRAY[
      'a1160000-0000-0000-0000-000000000001', 'a1160000-0000-0000-0000-000000000002', 'a1160000-0000-0000-0000-000000000003',
      'a1160000-0000-0000-0000-000000000004', 'a1160000-0000-0000-0000-000000000005', 'a1160000-0000-0000-0000-000000000006']::uuid[]);
    RAISE EXCEPTION 'TEST 5 FAILED (six people accepted)';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  -- …also by direct inserts past five
  INSERT INTO public.task_assignees (task_id, staff_id) VALUES
    ('b1160000-0000-0000-0000-000000000001', 'a1160000-0000-0000-0000-000000000004'),
    ('b1160000-0000-0000-0000-000000000001', 'a1160000-0000-0000-0000-000000000005');
  BEGIN
    INSERT INTO public.task_assignees (task_id, staff_id) VALUES ('b1160000-0000-0000-0000-000000000001', 'a1160000-0000-0000-0000-000000000006');
    RAISE EXCEPTION 'TEST 6 FAILED (a sixth row accepted)';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  PERFORM public.set_task_assignees('b1160000-0000-0000-0000-000000000001',
    ARRAY['a1160000-0000-0000-0000-000000000002', 'a1160000-0000-0000-0000-000000000001', 'a1160000-0000-0000-0000-000000000003']::uuid[]);
  IF (SELECT count(*) FROM public.task_assignees WHERE task_id = 'b1160000-0000-0000-0000-000000000001') <> 3 THEN
    RAISE EXCEPTION 'TEST 7 FAILED (set replaces, not adds)'; END IF;

  -- Nusxa olish keeps all three, with no "new task" message pending for the copy
  PERFORM public.copy_event_tasks('e1160000-0000-0000-0000-000000000001', 'e1160000-0000-0000-0000-000000000002');
  IF (SELECT count(*) FROM public.task_assignees a JOIN public.tasks k ON k.id = a.task_id
      WHERE k.event_id = 'e1160000-0000-0000-0000-000000000002' AND a.dm_sent_at IS NOT NULL) <> 3 THEN
    RAISE EXCEPTION 'TEST 8 FAILED (copy keeps the three, marked as messaged)'; END IF;

  -- the third person closes it: closed for everyone, and they are who did it
  PERFORM set_config('request.jwt.claim.sub', 'a1160000-0000-0000-0000-000000000003', false);
  UPDATE public.tasks SET status = 'done' WHERE id = 'b1160000-0000-0000-0000-000000000001' RETURNING * INTO t;
  IF t.completed_by IS DISTINCT FROM 'a1160000-0000-0000-0000-000000000003' THEN RAISE EXCEPTION 'TEST 9 FAILED (completed_by): %', t.completed_by; END IF;

  -- an outside person in the old way (assignee_id NULL) empties the set
  UPDATE public.tasks SET assignee_id = NULL, assignee_name = 'Hikmat aka' WHERE id = 'b1160000-0000-0000-0000-000000000001';
  IF EXISTS (SELECT 1 FROM public.task_assignees WHERE task_id = 'b1160000-0000-0000-0000-000000000001') THEN
    RAISE EXCEPTION 'TEST 10 FAILED (one-owner write to nobody keeps people)'; END IF;
  RAISE NOTICE '116: 10 tests passed';
END $$;
RESET ROLE;
