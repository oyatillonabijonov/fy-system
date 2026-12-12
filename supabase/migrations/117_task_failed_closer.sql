-- 117: a task closed as failed ("Bajarilmadi") records who and when too (2026-12-12, for the connector's fail_task).
-- completed_at / completed_by now mean "closed at / by": set when a task enters done OR failed (or moves between
-- them), cleared when it is open again. Everything else in tasks_touch is 114's, unchanged.
-- The morning report's "Kecha bajarildi" filters status = 'done', so a failed task never shows there.
CREATE OR REPLACE FUNCTION public.tasks_touch()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  NEW.updated_at := now();
  IF TG_OP = 'INSERT' THEN
    NEW.updated_by := COALESCE(auth.uid(), NEW.updated_by);
  ELSE
    NEW.updated_by := auth.uid();
  END IF;
  IF NEW.status IN ('done', 'failed') AND (TG_OP = 'INSERT' OR OLD.status IS DISTINCT FROM NEW.status) THEN
    NEW.completed_at := now();
    NEW.completed_by := COALESCE(auth.uid(), NEW.completed_by);
  ELSIF NEW.status NOT IN ('done', 'failed') THEN
    NEW.completed_at := NULL;
    NEW.completed_by := NULL;
  ELSE
    NEW.completed_by := OLD.completed_by;   -- stays closed: nobody rewrites who did it
  END IF;
  RETURN NEW;
END;
$$;
