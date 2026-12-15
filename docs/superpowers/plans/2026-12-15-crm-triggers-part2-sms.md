# CRM triggers — Part 2: SMS action — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A trigger can send an approved Eskiz text to the bitim's client — once per text per bitim, within the per-bitim and per-number-per-day limits, at any hour, in dry-run mode by default — and each text can carry an ERP-side event tag.

**Architecture:** Migration `119_crm_triggers_sms.sql` adds the tag / limit / queue columns, a picker function, and re-creates `crm_trigger_execute` with an `sms` branch and dry-run parameters. The execute function enqueues the SMS into the existing queue (`sms_campaigns` + `sms_messages`, `any_hour`, `trigger_run_id`). `amo-sync/src/sms.ts` sends `any_hour` campaigns outside 9–21 and marks an uncertain Eskiz call `check` for trigger messages. `triggers.ts` passes the dry-run settings from env.

**Tech Stack:** Postgres plpgsql, Bun worker, bun:test, React (one select on the Shablonlar tab).

**Spec:** `docs/superpowers/specs/2026-12-15-crm-triggers-design.md` (Actions → `sms`, SMS text picker, Safety, calls 2/4/6), owner's `docs/superpowers/specs/2026-12-15-crm-triggerlari-erp.md` §7, §9.

## Global Constraints

- New migration `supabase/migrations/119_crm_triggers_sms.sql`; 118 is applied in production — never edit it.
- Text is sent exactly as approved (newlines kept), no `{ism}` or any blank: templates whose text contains `{…}` are never offered nor sent.
- Phone must match `^\+998\d{9}$`; else skipped `Raqam noto'g'ri`.
- `clients.sms_opt_out` stops every trigger SMS (`Mijoz SMS'dan voz kechgan`).
- Same text group (whitespace-normalised) once per bitim (`Bu matn bitimga yuborilgan`); same text group to the same phone once per Tashkent day across all bitimlar (`Bugun shu raqamga yuborilgan`).
- Non-important only: ≤ `crm_pipelines.sms_per_lead_max` (default 6) trigger SMS per bitim (`Bitim bo'yicha chegara (6)`); ≤ 1 per phone per Tashkent day → run goes back to `pending`, `due_at` = next day 09:00 Tashkent, reason `Kunlik chegara — ertaga 09:00`.
- The voronka's event is over (last day `COALESCE(end_date, date)` in Tashkent < today) → skipped `Tadbir o'tgan`, unless the bitim is in a lost stage and the text is tagged Umumiy or with an event not yet over.
- Dry run on unless env `TRIGGER_SMS_DRY_RUN=off`; a phone in `TRIGGER_SMS_TEST_PHONES` (comma list) is sent for real even in dry run. Dry run = run `done`, `result.dry_run=true`, no queue row.
- Trigger SMS go at any hour (owner's decision); manual SMS keep 9:00–21:00.
- No production deploy without Oyatillo's OK; migration before the worker.

## Review Focus

1. Two runs for the same phone executed at the same moment → still one SMS that day (advisory lock per phone) — Task 2 test 8.
2. A template edited/hidden/un-approved between trigger setup and execution → skipped, nothing sent — Task 2 test 3.
3. An Eskiz timeout on a trigger message → `check`, never resent — Task 3 test.
4. The daily-cap reschedule loses nothing: next day the run executes — Task 2 test 6.
5. Outside 9–21 a manual campaign must still wait while a trigger one goes — Task 3 test.

---

### Task 1: Schema, tags, picker function

**Files:** Create `supabase/migrations/119_crm_triggers_sms.sql`, `supabase/tests/119_crm_triggers_sms_test.sql`.

**Interfaces — Produces:**
- `sms_templates.event_id uuid NULL → events ON DELETE SET NULL`, `sms_templates.is_general boolean NOT NULL DEFAULT false`.
- `crm_pipelines.sms_per_lead_max int NOT NULL DEFAULT 6 CHECK (>= 0)`.
- `sms_campaigns.any_hour boolean NOT NULL DEFAULT false`, `sms_campaigns.trigger_run_id bigint NULL → crm_trigger_runs ON DELETE SET NULL`.
- `sms_messages_status_check` widened with `check`.
- `crm_triggers` action CHECK widened with `sms` (drop/re-add the 118 constraint by its name, `crm_triggers_action_check`).
- `sms_text_key(p text) RETURNS text` IMMUTABLE = `lower(btrim(regexp_replace(p, '\s+', ' ', 'g')))`.
- `set_sms_template_tag(p_template uuid, p_event uuid, p_general boolean) RETURNS int` SECURITY DEFINER: needs `has_permission(uid,'sms') OR has_permission(uid,'sotuv-crmn')`; `p_general` true forces `event_id` NULL; sets the tag on every template with the same `sms_text_key(text)`; returns rows updated.
- `trigger_sms_templates(p_pipeline uuid) RETURNS TABLE (id uuid, text text, eskiz_id text, kind text, event_id uuid, is_general boolean, scope text)` SECURITY INVOKER, STABLE: approved, not hidden, `kind` not null, text without `\{[^{}]+\}`; one row per text key (prefer `kind='reminder'`, then lowest `eskiz_id`/`created_at`); `scope` = `this` (tag = the voronka's event), `general`, `other` (another event), `untagged`. Ordered: this, general, other, untagged, then text.

- [ ] **Step 1: failing test** `119_crm_triggers_sms_test.sql`: fixtures — an event E1 linked to voronka P, event E2; approved templates: T1 reminder "Bog'lana olmadik", T1b promo with the same text but different spacing/newline, T2 promo "Ikkinchi", T3 with `{ism}`, T4 hidden, T5 draft. As a seller (`sotuv-crmn`):
  1. `set_sms_template_tag(T1, E1, false)` returns 2 (T1 and T1b) and both carry `event_id=E1`.
  2. `set_sms_template_tag(T2, E2, true)` → `is_general=true, event_id NULL`.
  3. `trigger_sms_templates(P)` returns exactly T1 (reminder preferred) with scope `this`, T2 `general`; not T1b, T3, T4, T5.
  4. A user without `sms`/`sotuv-crmn` calling `set_sms_template_tag` raises.
  5. A `crm_triggers` row with `action='sms'` inserts; `sms_messages` accepts `status='check'`.
- [ ] **Step 2: run** `supabase/tests/run.sh 119` → FAIL (function missing).
- [ ] **Step 3: implement** the schema part of 119.
- [ ] **Step 4: run** `supabase/tests/run.sh 119 095 083` → PASS.
- [ ] **Step 5: commit** `feat: CRM triggerlari — SMS matnlariga tadbir belgisi (119)`.

### Task 2: The `sms` action in `crm_trigger_execute`

**Files:** Modify 119 (append), its test.

**Interfaces — Produces:** `DROP FUNCTION crm_trigger_execute(bigint)`; `crm_trigger_execute(p_run bigint, p_dry_run boolean DEFAULT true, p_test_phones text[] DEFAULT '{}') RETURNS jsonb` — 118's body unchanged except: the new `WHEN 'sms'` branch, and the `pending` outcome (daily cap) which sets `status='pending', due_at = next 09:00 Tashkent, attempts=0, started_at NULL` and writes no feed row. REVOKE from API roles as before. `action_cfg` for sms: `{template_id, important}`. `result`: `{template_id, text_key, phone, important, dry_run, campaign_id?}`. Feed text: `SMS yuborildi` / `SMS — sinov rejimi, yuborilmadi`. Order of checks: template usable (approved, not hidden, kind, no blank → else `Shablon yaroqsiz`) → client phone (`Mijoz yo'q` / `Raqam noto'g'ri`) → opt-out → event over → `pg_advisory_xact_lock(hashtext('sms:'||phone))` → same text per bitim → same text per phone today → (non-important) per-bitim cap → (non-important) daily cap → send. Counting uses `done` sms runs (`result->>'phone'`, `result->>'text_key'`, `result->>'important'`, `finished_at` Tashkent day). Real send: `sms_campaigns (kind = template.kind, text, template_id, send_at=now(), any_hour=true, trigger_run_id)` + one `sms_messages (campaign_id, client_id, phone, text)` + `pg_notify('sms_outbox', campaign)`.

- [ ] **Step 1: failing tests** (voronka P with event E1 tomorrow, stage S with sms triggers; client phones `+998901112233`, `+998901112244`; template T1 untouched text):
  1. Dry run (`p_dry_run` true, no test phones) → `done`, `result.dry_run=true`, no `sms_campaigns` row, feed `SMS — sinov rejimi, yuborilmadi`.
  2. Real (`p_dry_run` false) → one campaign (`any_hour`, `trigger_run_id`, `kind` = template's) and one message with the template text byte-for-byte; also: dry run with the phone in `p_test_phones` sends for real.
  3. Template hidden after setup → `skipped 'Shablon yaroqsiz'`; template with `{ism}` → same.
  4. Phone `+7…` → `Raqam noto'g'ri`; `sms_opt_out` → `Mijoz SMS'dan voz kechgan`.
  5. Same text again on the bitim (second trigger, same template) → `Bu matn bitimga yuborilgan`; a different bitim, same phone, same text, same day, important → `Bugun shu raqamga yuborilgan`.
  6. Second non-important text to the same phone the same day → run `pending`, `due_at` = tomorrow 09:00 Tashkent, reason `Kunlik chegara — ertaga 09:00`; after moving that day's sent run's `finished_at` back a day and re-executing → `done`.
  7. Per-bitim cap with `sms_per_lead_max=1` → second non-important `Bitim bo'yicha chegara (1)`; an important one still goes.
  8. Event over (E1 dated yesterday) → `Tadbir o'tgan`; the same in a lost stage with a general-tagged text → `done`.
  9. `has_function_privilege('authenticated','crm_trigger_execute(bigint,boolean,text[])','execute')` false; 118's tests (`run.sh 118`) still pass with the new signature.
- [ ] **Step 2: run** `supabase/tests/run.sh 119` → FAIL.
- [ ] **Step 3: implement.**
- [ ] **Step 4: run** `supabase/tests/run.sh 118 119 095` → PASS; mutation: drop the advisory lock … not testable single-session — instead remove the daily-cap check → test 6 red; restore.
- [ ] **Step 5: commit** `feat: CRM triggerlari — SMS amali, chegaralar, sinov rejimi (119)`.

### Task 3: Worker — dry-run settings, any-hour drain, uncertain sends

**Files:** Modify `amo-sync/src/triggers.ts`, `amo-sync/src/sms.ts`, `amo-sync/src/triggers.db.test.ts`; Create `amo-sync/src/triggerSettings.test.ts` (unit).

**Interfaces — Produces:**
- `triggers.ts`: `export function smsSettings(env: Record<string, string | undefined>): { dryRun: boolean; testPhones: string[] }` — `dryRun` false only for `off`/`false`/`0` (case-insensitive); phones: split on commas, digits only, 9 digits → `+998…`, 12 digits starting 998 → `+…`, others dropped. `runTriggers(sql, limit?, settings = smsSettings(process.env))` calls `crm_trigger_execute(${id}, ${dryRun}, ${testPhones}::text[])`; logs `[triggers] SMS sinov rejimi` once at start when dry.
- `sms.ts` drain: outside `sendingHours()` select only campaigns with `any_hour`; inside, everything as today. `eskiz()` throws `EskizError` for an HTTP/JSON answer (Eskiz answered); a rejected `fetch` (network/timeout) stays a plain error. On a plain error for a message whose campaign has `trigger_run_id`: `status='check'`, error kept, never retried. The token is fetched before the loop, so a login failure marks nothing.

- [ ] **Step 1: failing tests:** unit `smsSettings({})` → `{dryRun:true, testPhones:[]}`; `{TRIGGER_SMS_DRY_RUN:"off", TRIGGER_SMS_TEST_PHONES:"901112233, +998 90 111 22 44,abc"}` → `{dryRun:false, testPhones:["+998901112233","+998901112244"]}`. Export `selectDue(sql, anyHourOnly: boolean)` from `sms.ts` and test on the stand: at a night hour, a manual due message is not returned and a trigger (`any_hour`) one is. Export `markFailure(sql, id, err)` and test: `TypeError("fetch failed")` on a trigger message → `check`; on a manual one → attempts+1, still `queued`; `new EskizError(…)` on a trigger message → attempts+1.
- [ ] **Step 2: run** `bun test src/triggerSettings.test.ts` and the stand test → FAIL.
- [ ] **Step 3: implement.**
- [ ] **Step 4: run** all worker unit + DB tests, the explicit `tsc` command → PASS.
- [ ] **Step 5: commit** `feat: CRM triggerlari — ishchi: SMS sinov rejimi, tunda ham, noaniq javob 'check'`.

### Task 4: Tag select on the Shablonlar tab, docs

**Files:** Modify the SMS → Shablonlar tab component (`src/components/sms/` — the templates list), `src/lib/supabase/queries/sms.ts` (+ hook in `src/hooks/useSms.ts`), `CLAUDE.md`.

- Each approved template row gets a small select "Tadbir": `Belgisiz` / `Umumiy` / upcoming and recent events (name), saving through `set_sms_template_tag`; toast via mutation `meta.success` "Belgi saqlandi". Types: stale-types workaround for the two new columns.
- CLAUDE.md: migrations `001`–`119`; extend the CRM triggers note with the SMS rules and the two env vars (§4 env block too).
- [ ] **Step 1:** implement; **Step 2:** `bun run build`, `bunx eslint` on touched files → clean; look at the tab with a fixture preview if the list renders without sign-in, else describe; **Step 3:** commit `feat: SMS shablonlariga tadbir belgisi`.

## Done when

SQL suite, worker unit + DB tests, build green; final review; report; deploy only on Oyatillo's OK (backup → 119 → worker → merge). Env on the VM unchanged = dry run stays on.
