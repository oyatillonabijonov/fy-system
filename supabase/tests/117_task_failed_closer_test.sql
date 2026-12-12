-- Behavioural tests for migration 117 (who closed a task as failed). THROWAWAY DB only.
\set ON_ERROR_STOP on
\ir _helpers.sql
DO $staff$ BEGIN
  PERFORM pg_temp.make_staff('a1170000-0000-0000-0000-000000000001', 'a117@fy.uz', 'Bir117', 'xodim');
  PERFORM pg_temp.make_staff('a1170000-0000-0000-0000-000000000002', 'b117@fy.uz', 'Ikki117', 'xodim');
END $staff$;
INSERT INTO public.tasks (id, title) VALUES ('b1170000-0000-0000-0000-000000000001', 'Test 117');
GRANT USAGE ON SCHEMA public TO authenticated;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1170000-0000-0000-0000-000000000001', false);
DO $$
DECLARE t public.tasks;
BEGIN
  UPDATE public.tasks SET status = 'failed' WHERE id = 'b1170000-0000-0000-0000-000000000001' RETURNING * INTO t;
  IF t.completed_by IS DISTINCT FROM 'a1170000-0000-0000-0000-000000000001' OR t.completed_at IS NULL THEN
    RAISE EXCEPTION 'TEST 1 FAILED (failed records who and when): % %', t.completed_by, t.completed_at; END IF;

  -- someone else edits the failed task: who closed it stays
  PERFORM set_config('request.jwt.claim.sub', 'a1170000-0000-0000-0000-000000000002', false);
  UPDATE public.tasks SET title = 'Test 117 b' WHERE id = 'b1170000-0000-0000-0000-000000000001' RETURNING * INTO t;
  IF t.completed_by IS DISTINCT FROM 'a1170000-0000-0000-0000-000000000001' THEN
    RAISE EXCEPTION 'TEST 2 FAILED (an edit rewrote who closed it): %', t.completed_by; END IF;

  -- failed → done: the new closer
  UPDATE public.tasks SET status = 'done' WHERE id = 'b1170000-0000-0000-0000-000000000001' RETURNING * INTO t;
  IF t.completed_by IS DISTINCT FROM 'a1170000-0000-0000-0000-000000000002' THEN
    RAISE EXCEPTION 'TEST 3 FAILED (done after failed = the new person): %', t.completed_by; END IF;

  UPDATE public.tasks SET status = 'todo' WHERE id = 'b1170000-0000-0000-0000-000000000001' RETURNING * INTO t;
  IF t.completed_by IS NOT NULL OR t.completed_at IS NOT NULL THEN
    RAISE EXCEPTION 'TEST 4 FAILED (reopen clears who and when): % %', t.completed_by, t.completed_at; END IF;
  RAISE NOTICE '117: 4 tests passed';
END $$;
RESET ROLE;
