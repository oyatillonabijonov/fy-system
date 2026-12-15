# CRM triggers — Part 1: core engine — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The database records every stage entry of a bitim and queues the matching enabled triggers; the amo-sync worker executes due runs after re-checking — with the four DB-only actions (open task, close tasks, change stage, change owner). No screen yet (part 3), no SMS (part 2).

**Architecture:** One migration `118_crm_triggers.sql` adds the tables and two triggers on `crm_leads` (stage entry + enqueue, leave-stage cleanup) plus worker-only SECURITY DEFINER functions `crm_trigger_claim` / `crm_trigger_execute`. A new worker module `amo-sync/src/triggers.ts` ticks every 30 s: claim → execute each run in its own transaction. Exactly-once = `UNIQUE (trigger_id, event_key)` + the execute function locking its run row.

**Tech Stack:** Postgres 17 (Supabase image) plpgsql; Bun + `postgres` (porsager) worker; bun:test; SQL tests via `supabase/tests/run.sh`.

**Spec:** `docs/superpowers/specs/2026-12-15-crm-triggers-design.md` (design, authority for this plan) and the owner's `docs/superpowers/specs/2026-12-15-crm-triggerlari-erp.md`.

## Global Constraints

- Never edit an existing migration; new file `supabase/migrations/118_crm_triggers.sql` (it may be edited freely until applied to production).
- The migration queues nothing and changes no bitim / task / stage of existing voronkalar: every existing `crm_pipelines` row gets `triggers_enabled=false, triggers_legacy=true`.
- Turning `triggers_enabled` on where `triggers_legacy` → only `is_admin()`; anyone else gets `RAISE EXCEPTION 'Faqat admin yoqa oladi'`.
- Copies (`copy_crm_lead`, i.e. connector `copy_leads`) fire no trigger: session flag `fy.bulk` = `on`.
- A move made by a trigger (`fy.by_trigger` = `on`) does not queue `stage_set` triggers of the new stage; other actions are queued.
- All times Asia/Tashkent (UTC+5, no DST). Work hours Mon–Sat 09:00–18:00.
- Every new SECURITY DEFINER function: `SET search_path = public, pg_temp`; worker-only ones `REVOKE ALL … FROM PUBLIC, anon, authenticated`.
- Worker DB access: fixed SQL with bound parameters only.
- Strict TS, no `any`; bun, not npm. UI copy in Uzbek.
- No production migration / deploy without Oyatillo's explicit OK; backup first (CLAUDE.md §5).
- Commits only after Oyatillo confirms (his global rule) — commit steps below are run when he says so.

## Review Focus

1. A bitim moved away and back before the delay ends → the old run must not fire; the new entry gets its own run (test in Task 3: `left and came back`).
2. Two workers claiming at once → each run executed once (test in Task 4: `two concurrent ticks`).
3. A trigger switched off, archived, or the voronka switch off while runs are pending → runs end `cancelled`, nothing executes (Task 2 tests 5–7).
4. `stage_set` to a lost stage without a reason → run `failed` with the 096 message, the bitim unchanged, other runs unaffected (Task 3 test 6).
5. `owner_set` round robin with an inactive user in the list → the inactive one is never picked (Task 3 test 8).

---

### Task 1: Schema, legacy switch, rights, audit

**Files:**
- Create: `supabase/migrations/118_crm_triggers.sql`
- Create: `supabase/tests/118_crm_triggers_test.sql`

**Interfaces:**
- Produces (tables/columns later tasks use):
  - `crm_pipelines.triggers_enabled boolean NOT NULL DEFAULT true`, `crm_pipelines.triggers_legacy boolean NOT NULL DEFAULT false`
  - `crm_triggers (id uuid pk, pipeline_id uuid NOT NULL → crm_pipelines ON DELETE CASCADE, stage_id uuid NULL → crm_stages ON DELETE CASCADE, name text NOT NULL, event text NOT NULL CHECK (event IN ('stage_enter','stage_create','stage_enter_or_create')), event_cfg jsonb NOT NULL DEFAULT '{}', delay_amount int NOT NULL DEFAULT 0 CHECK (>=0), delay_unit text NOT NULL DEFAULT 'min' CHECK (IN ('min','hour','day')), action text NOT NULL CHECK (action IN ('task_open','tasks_close','stage_set','owner_set')), action_cfg jsonb NOT NULL DEFAULT '{}', enabled boolean NOT NULL DEFAULT false, position int NOT NULL DEFAULT 0, archived_at timestamptz, created_by uuid DEFAULT auth.uid() → profiles ON DELETE SET NULL, created_at, updated_at)`; CHECK `stage_id IS NOT NULL` (stage events need a stage; NULL comes with part 5's events).
  - `crm_lead_stage_entries (id bigserial pk, lead_id uuid NOT NULL → crm_leads ON DELETE CASCADE, stage_id uuid NOT NULL, entered_at timestamptz NOT NULL DEFAULT now(), via text NOT NULL CHECK (via IN ('create','user','trigger','bulk')))`, index `(lead_id, id DESC)`.
  - `crm_trigger_runs (id bigserial pk, trigger_id uuid NOT NULL → crm_triggers ON DELETE CASCADE, lead_id uuid → crm_leads ON DELETE CASCADE, entry_id bigint → crm_lead_stage_entries ON DELETE CASCADE, event_key text NOT NULL, due_at timestamptz NOT NULL, status text NOT NULL DEFAULT 'pending' CHECK (IN ('pending','running','done','skipped','cancelled','failed','check')), reason text, attempts int NOT NULL DEFAULT 0, started_at timestamptz, result jsonb, created_at, finished_at, UNIQUE (trigger_id, event_key))`, partial index on `(due_at) WHERE status IN ('pending','running')`.
  - `crm_tasks.trigger_run_id bigint NULL → crm_trigger_runs ON DELETE SET NULL`
  - `crm_notes_kind_check` widened to `('note','created','stage','lead','merged','trigger')`.
- RLS: `crm_triggers` select/insert/update for `has_permission(auth.uid(),'sotuv-crmn')`, no delete policy (archive instead); `crm_trigger_runs`, `crm_lead_stage_entries` select for the same, no write policy.
- Audit: AFTER INSERT/UPDATE on `crm_triggers` and AFTER UPDATE OF `triggers_enabled` on `crm_pipelines` → a row in `activity_log` (`entity_type` `crm_trigger` / `crm_pipeline`, `changes` = `{before, after}`, actor from `get_current_actor()`), via a new function `crm_trigger_audit()`.

- [ ] **Step 1: Write the failing test** `supabase/tests/118_crm_triggers_test.sql` (`\ir _helpers.sql`, admin + seller fixtures via `pg_temp.make_staff`, seller gets `sotuv-crmn`). Blocks, each `RAISE EXCEPTION 'TEST n FAILED'` on failure:
  1. A pipeline inserted BEFORE the migration's legacy flip cannot be simulated here, so: insert a pipeline, `UPDATE crm_pipelines SET triggers_legacy=true, triggers_enabled=false`; as the seller (`set local role authenticated` + `request.jwt.claims`), `UPDATE … SET triggers_enabled=true` raises `Faqat admin yoqa oladi`; as the admin it succeeds.
  2. A new pipeline defaults `triggers_enabled=true, triggers_legacy=false`; the seller may switch it off and on.
  3. The seller inserts a `crm_triggers` row (enabled defaults false); a row with `event='sms_foo'` fails the CHECK; `DELETE` by the seller deletes 0 rows.
  4. Inserting/updating a trigger writes `activity_log` rows with `entity_type='crm_trigger'`.
  5. A `crm_notes` row with `kind='trigger'` inserts.
- [ ] **Step 2: Run** `supabase/tests/run.sh 118` → Expected: FAIL (relation `crm_triggers` does not exist).
- [ ] **Step 3: Write the schema part of `118_crm_triggers.sql`**: the columns/tables/constraints/RLS/audit above, then `UPDATE crm_pipelines SET triggers_enabled=false, triggers_legacy=true;` and the guard trigger `crm_pipeline_triggers_guard` (BEFORE UPDATE OF triggers_enabled: `IF NEW.triggers_enabled AND NOT OLD.triggers_enabled AND NEW.triggers_legacy AND NOT is_admin() THEN RAISE`). Service-role / worker sessions (`auth.uid()` NULL) are refused too — only an admin login turns a legacy voronka on.
- [ ] **Step 4: Run** `supabase/tests/run.sh 118` → Expected: PASS; also `supabase/tests/run.sh` (all) → every test passes (the widened notes check must not break 073/075 tests).
- [ ] **Step 5: Commit** (after Oyatillo's OK): `git add supabase/migrations/118_crm_triggers.sql supabase/tests/118_crm_triggers_test.sql && git commit -m "feat: CRM triggerlari — jadvallar va eski voronkalar o'chiq (118)"`

### Task 2: Stage entries, enqueue, cancel

**Files:**
- Modify: `supabase/migrations/118_crm_triggers.sql` (append)
- Modify: `supabase/tests/118_crm_triggers_test.sql` (append)

**Interfaces:**
- Consumes: Task 1 tables.
- Produces:
  - `crm_trigger_delay(p_amount int, p_unit text) RETURNS interval` (IMMUTABLE).
  - Trigger `trigger_crm_lead_entry` AFTER INSERT OR UPDATE OF stage_id ON crm_leads → `crm_lead_entry()` (SECURITY DEFINER): writes the entry (`via`: `bulk` if `current_setting('fy.bulk', true)='on'`, else `trigger` if `fy.by_trigger`='on', else `create` on INSERT / `user` on UPDATE); on UPDATE cancels the lead's `pending` runs (`reason 'Bosqichdan chiqdi'`) and closes its open tasks with `trigger_run_id IS NOT NULL` (`is_done=true, result='Bosqich o''zgardi'`); unless `via='bulk'` and only if the voronka's `triggers_enabled`, inserts one run per enabled, non-archived trigger of `NEW.stage_id` whose event matches (`stage_enter` on UPDATE, `stage_create` on INSERT, `stage_enter_or_create` on both), skipping `action='stage_set'` when `via='trigger'`; `event_key = 'entry:' || entry_id`, `due_at = entered_at + crm_trigger_delay(...)`, `ON CONFLICT DO NOTHING`.
  - Trigger on `crm_triggers` AFTER UPDATE: when `enabled` goes false or `archived_at` gets set → its pending runs `cancelled` (`'Trigger o''chirildi'`).
  - Trigger on `crm_pipelines` AFTER UPDATE OF triggers_enabled: going false → every pending run of the voronka's triggers `cancelled` (`'Voronka triggerlari o''chirildi'`).
  - `copy_crm_lead` re-created (body copied verbatim from 114) with `PERFORM set_config('fy.bulk','on', true);` as its first statement.

- [ ] **Step 1: Append failing tests** (new pipeline `P` with stages `A`,`B`,`LOST(is_lost)`; triggers on `B`):
  1. `crm_trigger_delay(5,'min')='5 min'`, `(20,'hour')='20 hours'`, `(2,'day')='2 days'`.
  2. Lead created in `A`, moved to `B` with an enabled `stage_enter` trigger (delay 5 min) on `B` → one run, `status='pending'`, `due_at = entry.entered_at + 5 min`, `event_key = 'entry:'||entry.id`; a `stage_create` trigger on `B` queues nothing for that move; a lead INSERTed straight into `B` queues the `stage_create` one.
  3. A disabled trigger and an archived trigger queue nothing.
  4. `set_config('fy.bulk','on',true)` then the move → entry `via='bulk'`, no run.
  5. Move `B`→`A` → the pending run becomes `cancelled`, reason `Bosqichdan chiqdi`; a task with `trigger_run_id` set is closed, a manual task stays open.
  6. Switch the trigger off → its pending runs `cancelled`; archive → same.
  7. Voronka `triggers_enabled=false` → pending runs `cancelled`; moving another lead into `B` then queues nothing; switching back on queues only the next move.
  8. Legacy voronka (`triggers_legacy=true, triggers_enabled=false`) with an enabled trigger: a move queues nothing.
  9. `fy.by_trigger='on'` move into `B` with one `stage_set` and one `task_open` trigger → only the `task_open` run.
  10. `copy_crm_lead` of a lead into `P`'s stage `B` (as the seller) → entry `via='bulk'`, no run.
- [ ] **Step 2: Run** `supabase/tests/run.sh 118` → Expected: FAIL at test 1 (function missing).
- [ ] **Step 3: Implement** the functions/triggers listed under Produces.
- [ ] **Step 4: Run** `supabase/tests/run.sh 118 114 072 088` → Expected: PASS (copy and auto-assign tests still green).
- [ ] **Step 5: Commit** (after OK): `git commit -am "feat: CRM triggerlari — bosqichga kirish va navbat (118)"`

### Task 3: Claim and execute (re-check + four actions)

**Files:**
- Modify: `supabase/migrations/118_crm_triggers.sql` (append)
- Modify: `supabase/tests/118_crm_triggers_test.sql` (append)

**Interfaces:**
- Consumes: Task 2 runs.
- Produces:
  - `crm_task_due(p_from timestamptz, p_cfg jsonb) RETURNS timestamptz` (STABLE). `p_cfg.type`: `after` (`amount`,`unit` → `p_from + crm_trigger_delay`), `next_workday` (`at` 'HH:MM' → the next Mon–Sat Tashkent day after `p_from`'s day, at that time), `work_hours` (`amount` hours of Mon–Sat 09:00–18:00 added from `p_from`; a start outside hours counts from the next opening).
  - `crm_trigger_claim(p_limit int DEFAULT 20) RETURNS SETOF bigint` — marks `running` (`attempts+1`, `started_at=now()`) the due `pending` runs, plus `running` ones with `started_at < now()-'10 min'`, `FOR UPDATE SKIP LOCKED`, ordered by `due_at`; a run reaching `attempts > 3` is set `failed` (`'3 urinishdan keyin'`) instead of returned.
  - `crm_trigger_execute(p_run bigint) RETURNS jsonb` — locks the run; if not `running` returns `{"status":"noop"}`. Re-checks in order, ending `skipped` with the quoted reason: voronka switch off → `Voronka triggerlari o'chiq`; trigger disabled/archived → `Trigger o'chiq`; the lead's latest entry id ≠ run.entry_id → `Bitim bosqichdan chiqqan`. Then the action, inside `BEGIN … EXCEPTION WHEN OTHERS` (→ `failed`, `reason = SQLERRM`). On success `done`, `result` jsonb, `finished_at`, and one `crm_notes` row `kind='trigger'`, `text = 'Trigger «'||name||'»: '||<what>`, `meta = {trigger_id, run_id, action}`. Returns `{status, reason, result}`.
  - Actions (`action_cfg`):
    - `task_open {text, kind='call', due:{…crm_task_due cfg}, assignee:'owner'|uuid}` → skipped `Ochiq qo'ng'iroq vazifasi bor` when `kind='call'` and the lead has an open `call` task; else insert `crm_tasks(lead_id, kind, text, due_date=crm_task_due(now(),due), assignee_id = owner (responsible_user_id) or the uuid, created_by NULL, trigger_run_id)`. `<what>` = `vazifa ochildi`.
    - `tasks_close {scope:'all'|'trigger'}` → open tasks of the lead (all, or `trigger_run_id IS NOT NULL`) `is_done=true, result='Trigger yopdi'`; `result.closed = n`.
    - `stage_set {stage_id, loss_reason?}` → skipped `Bitim allaqachon shu bosqichda` if equal; else `set_config('fy.by_trigger','on',true)` and UPDATE `stage_id` (+ `loss_reason` when given); the 096 guard raises for a lost stage without a reason → `failed`.
    - `owner_set {mode:'user'|'round_robin', users:[uuid]}` → candidates = listed users with `profiles.is_active`; `user` takes the first; `round_robin` takes the candidate with no `done` run of this trigger first, else the one whose latest `done` run (`result->>'owner'`) is oldest, ties by array order; none → skipped `Faol xodim yo'q`; sets `responsible_user_id`; `result.owner`.
  - All three functions REVOKEd from `PUBLIC, anon, authenticated`.

- [ ] **Step 1: Append failing tests:**
  1. `crm_task_due('2026-12-19 17:00+05', '{"type":"next_workday","at":"11:00"}')` (Saturday) = `2026-12-21 11:00+05` (Monday); `('2026-12-15 17:30+05','{"type":"work_hours","amount":1}')` = `2026-12-16 09:30+05`; `('2026-12-15 20:00+05', same)` = `2026-12-16 10:00+05`; `after 2 day` adds 2 days.
  2. Claim returns only due pending runs (a run due in the future is not returned; `due_at` set into the past is), and marks them `running`, attempts 1; a second claim returns nothing.
  3. **left and came back:** run queued for entry 1, lead moved out and back (entry 3, new run); executing run 1 (forced `running`) → `cancelled` already from the move; executing the new run after due → `done`.
  4. `task_open` → task with `trigger_run_id`, assignee = lead owner, due per cfg, feed row `kind='trigger'`; with an open manual call task → `skipped 'Ochiq qo''ng''iroq vazifasi bor'`.
  5. `tasks_close scope=trigger` closes only trigger tasks; `scope=all` closes all.
  6. `stage_set` to `LOST` without `loss_reason` → `failed`, reason contains `Yutqazish sababini tanlang`, lead still in its stage; with `loss_reason='Javob bermadi'` → moved, entry `via='trigger'`, and a `stage_set` trigger on `LOST` produced no run while a `task_open` trigger there did.
  7. Executing after the trigger was switched off (run forced back to `running`) → `skipped 'Trigger o''chiq'`.
  8. `owner_set round_robin users=[u1,u2(inactive),u3]` over three leads → owners u1, u3, u1.
  9. `has_function_privilege('authenticated','crm_trigger_execute(bigint)','execute')` is false.
- [ ] **Step 2: Run** `supabase/tests/run.sh 118` → Expected: FAIL (functions missing).
- [ ] **Step 3: Implement** the three functions.
- [ ] **Step 4: Run** `supabase/tests/run.sh 118 096` → Expected: PASS. Then prove tests bite: temporarily drop the entry check from `crm_trigger_execute`, rerun → test 3 fails; restore.
- [ ] **Step 5: Commit** (after OK): `git commit -am "feat: CRM triggerlari — qayta tekshiruv va 4 ta amal (118)"`

### Task 4: Worker loop

**Files:**
- Create: `amo-sync/src/triggers.ts`
- Create: `amo-sync/src/triggers.db.test.ts`
- Modify: `amo-sync/src/index.ts` (import + `startTriggers(sql)` after `startSms`)

**Interfaces:**
- Consumes: `crm_trigger_claim`, `crm_trigger_execute`.
- Produces: `export async function runTriggers(sql: Sql, limit?: number): Promise<{ executed: number }>` (claims, then executes each id with `select crm_trigger_execute(${id})` — one statement = one transaction; a thrown error is logged and the loop continues); `export function startTriggers(sql: Sql): void` (30 s interval, `running` guard like `startTgSchedules`, log line `[triggers] N bajarildi` only when N > 0).

- [ ] **Step 1: Write failing tests** `triggers.db.test.ts` (pattern of `tguser/schedules.db.test.ts`: fixtures in `beforeAll`, cleanup in `afterAll`, `run = sql ? test : test.skip`):
  - `due run executes once`: a pipeline/stages/trigger (`task_open`, delay 0) and a lead moved into the stage; `runTriggers(sql)` → one `crm_tasks` row with `trigger_run_id`; a second `runTriggers` → still one.
  - `two concurrent ticks`: three leads queued; `await Promise.all([runTriggers(sql), runTriggers(sql)])` → exactly three tasks, every run `done`.
  - `a failing run doesn't stop others`: one `stage_set` to a lost stage without reason + one `task_open`; after `runTriggers` → one `failed`, one `done`.
- [ ] **Step 2: Run** `cd amo-sync && TEST_DATABASE_URL=postgres://postgres:postgres@127.0.0.1:55432/postgres bun test src/triggers.db.test.ts` (stand built as in `.github/workflows/db-tests.yml` worker-db job, port published to 127.0.0.1 only) → Expected: FAIL (module missing).
- [ ] **Step 3: Implement** `triggers.ts` and wire `startTriggers` in `index.ts`.
- [ ] **Step 4: Run** the same command → PASS; `bun test db.test.ts` (all worker DB tests) → PASS; `bunx tsc --noEmit` in `amo-sync` → clean.
- [ ] **Step 5: Commit** (after OK): `git add amo-sync/src/triggers.ts amo-sync/src/triggers.db.test.ts amo-sync/src/index.ts && git commit -m "feat: CRM triggerlari — navbat ishchisi"`

### Task 5: Feed icon, Faollik label, docs

**Files:**
- Modify: `src/lib/supabase/queries/sotuv.ts` (`FeedNote.kind` union gains `"trigger"`, if the union is closed)
- Modify: `src/components/pages/SotuvLead.tsx:329-335` (`NoteItem`: `kind === "trigger"` → `Lightning` icon from `@phosphor-icons/react`, text as is)
- Modify: `src/lib/supabase/queries/activity.ts` (`ActivityEntityType` gains `crm_trigger`, `crm_pipeline`) and `src/components/pages/Faollik.tsx:20` (`ENTITY_LABELS`: `crm_trigger: "Trigger"`, `crm_pipeline: "Voronka"`)
- Modify: `CLAUDE.md` (migrations range `001`–`118`; a short "CRM triggers (118)" note under §7: tables, legacy switch, bulk flag, worker module, parts 2–6 pending)

- [ ] **Step 1:** Make the edits.
- [ ] **Step 2: Run** `bun run build` (root) → Expected: exit 0, no type errors; `bun run lint` → no new errors in touched files.
- [ ] **Step 3: Commit** (after OK): `git commit -am "feat: CRM triggerlari — bitim tarixida trigger yozuvi, Faollik belgisi"`

## Done for part 1 when

- `supabase/tests/run.sh` all green, worker `bun test db.test.ts` green, `bun run build` green, CI green on the PR.
- Report to Oyatillo: what was built, that nothing fires anywhere yet (no trigger can be created without part 3's screen; legacy voronkalar off), and what needs his OK (applying 118 to production + worker redeploy).
