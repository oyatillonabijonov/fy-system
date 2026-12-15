# CRM triggers — stage automation for the sales funnel

Status: design, stage 1. Date 2026-12-15. Owner's spec (the authority, in Uzbek):
`docs/superpowers/specs/2026-12-15-crm-triggerlari-erp.md` (2nd edition; Nuriddin). This document is how we
build it on the existing code; where the two differ, the decision is written here with its reason.

## Why

A month of the native CRM (15 Nov – 15 Dec 2026): 96 of 295 lost bitimlar were lost as "Javob bermadi", and 150
open bitimlar have no task at all. Sellers forget the second call and the "we couldn't reach you" SMS. The owner
wants AmoCRM's "digital pipeline": trigger cards inside each stage column that send an SMS, open a task, move
the bitim or its owner — at once or after a delay — and only while the bitim is still where it was.

## Goals / non-goals / anti-goals

Goals (stage 1 of the spec, §14): the triggers screen, free assembly (any event + any action), per-trigger and
per-voronka switches, the delay choice, SMS text picking with an event tag, the mandatory "Qayta aloqa"
call-result dialog, the event-photos short link (§7.1), the first action group (SMS, open task, close tasks,
change stage, change owner, notify staff), the protection rules (§9), history, ready-made presets.

Non-goals (stage 2, later): open a bitim in another voronka, enrol as participant, tags, fill a field / write a
note, Telegram bot message, webhook, "save as preset", copy triggers to another voronka. Also never: conditions /
filters in the form, triggers driven by telephony data, chains / scenario builder, any change to the public site.

Anti-goals — a failure even if it "works":
- Any SMS or task in an existing voronka (above all "Biznes nonushta 12", on sale, event 24 Dec) — or at
  migration time.
- The same SMS twice to a person (worker restart, two workers, retry after an unknown Eskiz answer).
- Hundreds of SMS from a bulk operation (`copy_leads` added 134 bitimlar on 5 Dec).
- "We couldn't reach you" to someone who said "call me later".

## Decisions taken with the owner (2026-12-15)

- **Trigger SMS go at any hour** (the spec's "no sending-hour limit"), unlike manual SMS which keep the
  9:00–21:00 window. The per-number daily cap still pushes a second SMS to 09:00 next day.
- **Photo short link lives at `https://api.fikryetakchilari.uz/r/<code>`** (no new DNS: the gateway proxies
  `/r/` to amo-sync like `/hooks/`).
- **Engine: the database records, the worker executes** (approach A below).

## Approaches considered

- **A. DB enqueues, worker executes (chosen).** Postgres triggers on `crm_leads` (and payments, notes, tasks)
  write a stage-entry row and queue rows for every matching trigger, whatever wrote the change — web, connector,
  intake, call log. A UNIQUE key on the queue makes "one event → one run" a database fact. The amo-sync worker
  claims due rows (`FOR UPDATE SKIP LOCKED`) and runs each in its own transaction through one SQL function that
  re-checks and acts; the call-result dialog is one RPC, so move + answer + task are one transaction (spec §6.3).
- **B. Worker watches the bitim feed (`crm_notes` stage rows).** Less SQL, but the dialog's "one transaction"
  and exactly-once need the same queue anyway, and every event source would need its own watcher.
- **C. In the browser (like today's stage Telegram offer, 101).** Rejected: moves by the connector, forms and
  calls would never fire.

## How it works today (stage 0 findings) and what changes

- Stage changes: Kanban drop (`sotuv/Board.tsx`), bitim page / mobile / Voronka select (`SotuvLead.tsx`, all a
  plain `crm_leads` UPDATE), new bitimlar from `create_crm_lead`, `intake_lead` (forms, calls via
  `log_pbx_call`), `copy_crm_lead` (connector `copy_leads`, up to 200 per call). No bulk-move UI exists.
  `crm_lead_stage_rules` / `crm_lead_feed` (072) are the central hooks; `crm_lead_loss_reason` (096) already makes
  the DB refuse a lost stage without a reason.
- Voronka ↔ event: `crm_pipelines.event_id`; `events.date` (start, timestamptz) and `end_date`; participants in
  `event_participants` (contact copy incl. phone, `price`, derived `paid`). Payment rows in `payments`, linked to
  a bitim only through `client_id` + the voronka's event. Partial = `0 < paid < price`, full = `paid >= price > 0`.
- The "Javobsiz qo'ng'iroq" task: inserted by `log_pbx_call` (111), de-duplicated by exact text.
- Loss-reason dialog: `lib/lossReason.ts` + `LossReasonHost` — a promise the drop awaits before `mutate`.
- Eskiz is integrated (`amo-sync/src/sms.ts`): queue `sms_campaigns`/`sms_messages`, send, delivery callback,
  approved-template mirror every 10 min (`syncTemplates`, also `POST /hooks/sms/templates/sync` = "Yangilash").
  `send_sms_template` needs a user session, so the worker path inserts queue rows itself.
- Scheduling: no cron; amo-sync timers. Staff notification: Telegram bot private chat (`profiles.telegram_chat_id`,
  only for people who pressed Start). Audit: `activity_log` (024) shown in Faollik.
- Rights: module `sotuv-crmn` (`has_permission`), `is_admin()`, `is_manager()`.

Conflicts with the spec and how they're settled (marked **call** = mine, owner can overrule):
1. Sending hours — owner decided: any hour (above).
2. Templates with blanks (`{ism}`, `{matn1}` → `%w`): the spec forbids adding variables. **Call:** the trigger
   picker lists only approved templates with no blank; the text is sent exactly as approved, newlines kept.
3. `sms_opt_out` today stops only promo SMS. Trigger SMS respect it for every kind (spec §9).
4. No "loyiha menejeri" role. **Call:** anyone with `sotuv-crmn` view may create/edit/toggle triggers; the
   voronka switch of a legacy voronka is admin-only.
5. "Xodimga xabar" uses the existing Telegram bot DM. **Call:** a recipient without `telegram_chat_id` → run
   `skipped`, reason "Botda Start bosilmagan", visible in the history.
6. `SMS_DRY_RUN` applies to trigger SMS only; manual SMS keep sending.
7. Today's per-stage Telegram offer (101) and date-tied Telegram messages (102) stay as they are.

## Data model (new migrations from 118)

- `crm_pipelines.triggers_enabled boolean NOT NULL DEFAULT true`, `crm_pipelines.triggers_legacy boolean NOT
  NULL DEFAULT false`, `crm_pipelines.sms_per_lead_max int NOT NULL DEFAULT 6`. The migration sets every
  EXISTING row `triggers_enabled=false, triggers_legacy=true`. Guard trigger: turning `triggers_enabled` on where
  `triggers_legacy` needs `is_admin()`.
- `crm_stages.ask_call_result boolean NOT NULL DEFAULT false`; for a non-legacy voronka a stage inserted with the
  name "Qayta aloqa" (trimmed, case-insensitive) defaults to true.
- `crm_triggers`: `id, pipeline_id, stage_id` (NULL = "Hamma ochiq bosqichlar", allowed only for payment, task
  and time events), `name, event text, event_cfg jsonb, delay_amount int, delay_unit text (min|hour|day),
  action text, action_cfg jsonb, enabled bool DEFAULT false, position int, archived_at, created_by, created_at,
  updated_at`. Events: `stage_enter | stage_create | stage_enter_or_create | pay_partial | pay_full |
  task_overdue | no_open_tasks | owner_changed | repeat_request | event_before | event_after | at_datetime`.
  Actions (stage 1): `sms | task_open | tasks_close | stage_set | owner_set | notify_staff`. A CHECK keeps the
  lists closed; the web hides anything not in them. Deleting = `archived_at` (kept for history).
- `crm_lead_stage_entries`: `id bigserial, lead_id, stage_id, entered_at, via text` (`user | dialog | trigger |
  bulk | intake | create`). Written by the AFTER INSERT / UPDATE OF stage_id trigger on `crm_leads`. Delays and
  event keys hang on it; "left and came back" = a new entry = a fresh clock (spec §5.2).
- `crm_call_results`: `id, lead_id, entry_id, answer (no_answer | later), next_call_at, note, created_by,
  created_at`. Also written to the bitim feed.
- `crm_trigger_runs` (queue + history): `id bigserial, trigger_id, lead_id NULL, participant_id NULL, phone NULL,
  entry_id NULL, event_key text, due_at, status (pending | running | done | skipped | cancelled | failed |
  check), reason, attempts, result jsonb, created_at, finished_at`, **UNIQUE (trigger_id, event_key)**. Keys:
  `entry:<entry_id>` (stage events), `pay:<payment_id>` / `full:<participant_id>`, `task:<task_id>`,
  `notasks:<lead_id>:<entry_id>:<n>`, `owner:<lead_id>:<n>`, `repeat:<note_id>`, `evt:<event_id>:<lead_id|phone>`,
  `at:<lead_id>`. RLS: read with `sotuv-crmn`; nothing but SECURITY DEFINER functions writes.
- `crm_tasks.trigger_run_id bigint NULL` — marks a task a trigger opened.
- `crm_notes.kind` gains `trigger` and `call_result` (feed rows: what a trigger did, SMS refusals, each dialog
  answer — who, when, what).
- `sms_templates.event_id uuid NULL` + `sms_templates.is_general boolean DEFAULT false` (the ERP-side tag;
  neither = untagged). `sms_campaigns.any_hour boolean DEFAULT false`, `sms_campaigns.trigger_run_id bigint`.
  `sms_messages.status` gains `check` (Eskiz acceptance unknown — never resent automatically).
- `events.photos_code text UNIQUE` (auto on insert, e.g. initials + number "bn13"; editable until an SMS with it
  went), `events.photos_url text`, `events.photos_opens int DEFAULT 0`.
- Config changes on `crm_triggers` and the voronka switch go to `activity_log` (entity `crm_trigger`, before/after
  through `log_activity`, extended by a new migration — 024 itself is not edited).

The migrations only add columns/tables and flip legacy voronkalar off; they insert no queue row (spec §2.3).

## Engine

**Enqueue (DB, in the writer's transaction).**
- On a stage entry: for each enabled, non-archived trigger of that stage with a stage event, if the voronka's
  switch is on → insert a run (`due_at = entered_at + delay`, `ON CONFLICT DO NOTHING`). Skipped entirely when the
  session says bulk (`set_config('fy.bulk','on',true)` — set by `copy_crm_lead`; imports set it too) → entry
  `via=bulk`, no runs. When the move was made by a trigger (`fy.by_trigger`), `stage_set` triggers of the new
  stage are not queued; the others are (spec §9 "Aylanib qolish").
- **Dialog stages** (`ask_call_result`): a move queues nothing; `stage_enter` runs are queued when a `no_answer`
  result is saved for the current entry (in the dialog RPC, or later via the card button). So moves by
  connector, trigger or bulk into such a stage fire nothing until a seller answers (spec §6.3).
- Leaving a stage: pending runs of the old entry → `cancelled` ("bosqichdan chiqdi"); open tasks opened by a
  trigger for the old entry → closed (`result` "Bosqich o'zgardi"). Manual tasks untouched.
- Switching a trigger off / archiving it cancels its pending runs; the voronka switch off cancels all pending
  runs of the voronka (each trigger keeps its own state). Turning back on queues only new events.
- "Hozirgi bitimlarga ham qo'llash" (off by default): the form first shows how many bitimlar and SMS it would
  make, then queues runs for bitimlar in the stage with `due_at = greatest(now(), entered_at + delay)`.
- Other events (stage 1, part 5): payments (AFTER INSERT on `payments` → partial per payment; full when the
  participant's `paid` first reaches `price`) map to the client's open bitimlar in voronkalar linked to that
  event; `owner_changed` (UPDATE OF `responsible_user_id`); `repeat_request` (`crm_notes` kind `lead` insert);
  `no_open_tasks` (a task closed/deleted leaves none open); `task_overdue`, `event_before/after`, `at_datetime`
  are found by the worker's minute scan. Event audience: bitimlar in the stage (default) or the event's paying
  participants (`paid > 0`), one run per phone.

**Execute (worker → `crm_trigger_execute(run_id, dry_run, test_phones)`).** The worker ticks every 30 s:
scan time events → claim due `pending` rows (`running`, attempts+1, lease 10 min) → one transaction each. The
function re-checks in order: voronka switch and trigger enabled; the lead's current entry is the run's entry
(for "all open stages": the bitim is open); in a dialog stage the latest answer for the entry is `no_answer`;
the action's own rules; then acts and writes the feed row. Failures in one run never stop the others. Network
errors retried up to 3 times; an Eskiz call whose acceptance is unknown → `check`, never resent.

**Actions.**
- `sms` → `action_cfg {template_id, important}`. Checks: phone `+998` + 9 digits; `clients.sms_opt_out`; same
  template already sent/queued by a trigger for this bitim (or, for participant audience, this event+phone);
  non-important: ≤ `sms_per_lead_max` trigger SMS on the bitim, ≤ 1 trigger SMS per phone per Tashkent day across
  all voronkalar — else `due_at` moves to next day 09:00 and the run stays pending; event over (pipeline event's
  last day passed) → skipped, except `event_after`, and in a lost stage templates tagged general or a future
  event. Sends by inserting `sms_campaigns (any_hour=true, trigger_run_id)` + one `sms_messages` row; `sms.ts`
  drains `any_hour` campaigns outside 9–21. Dry run: no queue row, run `done` with `result.dry_run=true` and the
  text/phone, unless the phone is in `TRIGGER_SMS_TEST_PHONES`.
- `task_open` → `{text, kind, due: {type: after|next_workday|work_hours, amount, unit, at}, assignee: owner|<id>}`;
  skipped if the bitim already has an open `call` task (spec §9). Working days Mon–Sat 09:00–18:00 Tashkent
  (reuse 103's fixed hours; setting later).
- `tasks_close` → `{scope: all|trigger}`; sets `is_done`, `result` "Trigger yopdi".
- `stage_set` → `{stage_id, loss_reason}` (reason required for an `is_lost` stage; the 096 guard enforces it);
  runs with `fy.by_trigger`.
- `owner_set` → `{mode: user|round_robin, users[]}`; round robin = the listed active user whose last
  assignment by this trigger is oldest (never assigned first).
- `notify_staff` → `{to: owner|users, users[], text}`; the function returns chat ids + text, the worker sends.

**The "Qayta aloqa" dialog.** `move_lead_with_call_result(lead, stage, answer, next_call_at, note)` (SECURITY
INVOKER, `sotuv-crmn`): moves (`via=dialog`), saves the answer, and either queues the stage triggers
(`no_answer`) or opens a call task at `next_call_at` for the owner with the note in the feed (`later`;
`next_call_at` must be in the future). `record_call_result(lead, answer, next_call_at, note)` for the card button
applies the repeat table of spec §6.3 (no_answer→later cancels pending SMS and trigger tasks and opens the new
task; no_answer→no_answer changes nothing; later→no_answer queues from now; later→later moves the open call
task's time). Web: `askCallResult()` + `CallResultHost` (copy of the loss-reason pattern) awaited before the move
on the Kanban drop, the bitim page and mobile; no close on Esc / outside / back; quick picks "2 soatdan keyin",
"Ertaga 11:00", date + time; a bottom sheet on a phone. Cancel → nothing saved.

**SMS text picker.** Approved, not hidden, blank-free templates; identical texts (whitespace-normalised) shown
once, service kind preferred. Each row: full text, Eskiz id, characters, parts, Servis/Reklama. Filters "Shu
tadbir" (default; the voronka's event) · "Umumiy" · "Hammasi", search, "Yangilash". A tag is set per template
(event or Umumiy) in the picker and on the SMS → Shablonlar page. Picking another event's or an untagged text
asks for confirmation; a voronka without an event opens on "Hammasi" and offers to link one. "Sinov SMS" sends
the text to a chosen staff member's phone (real only if dry run is off or the phone is in the test list).

**Event photos (§7.1).** Event card → "Suratlar": short link (copy), photos URL (Tekshirish — the worker fetches it
anonymously and warns on a login page / non-200), status line. `GET /r/<code>` on the gateway → amo-sync: 302 to
`photos_url` and `photos_opens+1`, or a plain mobile "Rasmlar tayyorlanmoqda" page. A photo trigger is an
`event_after` SMS trigger to paying participants; enabling it checks the chosen text contains this event's short
link. Day end+2 with no URL → a Vazifalar task to the event's responsible person; due day 11:00 with no URL → run
waits, Telegram note to the responsible person and admins; URL added later → next 11:00; 14 days → cancelled.
The card shows sent / not sent with reasons / opens. Gateway change: a `location /r/` block like `/hooks/` (with
the bind-mount restart trap of CLAUDE.md §5).

## Screens

Voronka sozlamalari → "Triggerlar": top switch "Voronkadagi hamma triggerlar yoqilgan" (admin-only when legacy),
then one column per stage plus "Hamma ochiq bosqichlar"; cards (action type, name, time in words — "darhol",
"2 kundan keyin", "1 kun oldin, 11:00" — and a switch); "+ Trigger" → blank form or a preset (§11 list, SMS
text left empty); edit, duplicate, drag to another stage, delete (archive); a history list (runs with status and
reason). New triggers are saved off. Stage settings gain "O'tkazganda qo'ng'iroq natijasi so'ralsin". The layout
is subjective: two or three variants are shown in the browser with fixtures before it is built (project rule).

## Safety for rollout

- Legacy voronkalar off; migration queues nothing; dry run on by default (`TRIGGER_SMS_DRY_RUN` unset = on);
  real tests only to `TRIGGER_SMS_TEST_PHONES` (team numbers given by Oyatillo), in a new voronka "Sinov".
- No production migration without Oyatillo's go-ahead; backup first.

## Delivery — stage 1 in six parts (each its own PR, tests, report)

1. Core: schema (118), entries, queue, worker loop, re-checks, `task_open` / `tasks_close` / `stage_set` /
   `owner_set`, bulk/loop/task rules, history feed. SQL tests + worker tests.
2. SMS action: template tag, picker data, limits, dry run, `any_hour`, `check` status.
3. Triggers screen + form + presets (after variants are approved).
4. "Qayta aloqa" dialog (RPCs + host + card button).
5. Payment / task / owner / repeat / event-time events + `notify_staff`.
6. Event photos short link + its trigger + gateway route.

Automated tests (spec §14): delay maths, re-check (left and came back, paid before due), exactly-once under two
workers, SMS limits (per bitim, per day → 09:00, important bypass, opt-out, phone format), bulk produces nothing,
legacy voronka produces nothing, each must fail on the code before it.

## Calls settled after the builder check (mine; the owner can overrule)

1. **Rollout:** each part goes to `main` on its own, its migration applied first (with Oyatillo's OK and a
   backup). Worker code ships dark: legacy voronkalar off, no trigger exists until part 3's screen, dry run on.
   Dry run is switched off only by Oyatillo, after the team test numbers (`TRIGGER_SMS_TEST_PHONES`) are set.
2. **One event, several voronkalar:** an SMS with the same template to the same phone on the same Tashkent day is
   skipped whatever trigger or voronka sends it ("allaqachon yuborilgan"); participant-audience runs are keyed
   `evt:<event_id>:<phone>` per trigger and also checked against that rule. This covers "one SMS per number per
   event" and payment events reaching bitimlar in two voronkalar.
3. **Photo reminders** (task at end+2, note at 11:00) exist only for an event with an enabled photo trigger in a
   voronka whose switch is on. An event without a voronka gets no photo SMS in stage 1.
4. **Daily cap** counts trigger SMS only; a seller's manual SMS is a deliberate act and is not blocked or counted.
5. **"Open call task" rule** counts every open `call` task on the bitim — the missed-call task and the "Keyinroq
   dedi" task included. The "Keyinroq dedi" task is the seller's own promise: not closed when the bitim leaves the
   stage (only tasks with `trigger_run_id` are).
6. **Duplicates in Eskiz:** templates are grouped by whitespace-normalised text; the event tag and "one text per
   bitim" apply to the group, not to a single row id.
7. **Price per SMS:** the picker shows characters, parts and Servis/Reklama; the price shows only if an admin
   fills the per-part price for each kind (two numbers in Integratsiyalar → SMS). Eskiz's API gives no price.
8. **"Apply to current bitimlar" in a dialog stage** queues only bitimlar whose latest answer for the current
   entry is `no_answer`; the confirmation count says so.

## Left to the builder

Exact SQL shapes, indexes, the worker module layout (`amo-sync/src/triggers/`), the photos code generator, feed
wording, how the history list pages (20 rows, `Pager`).
