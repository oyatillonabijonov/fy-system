# CRM triggers — Part 5: payment / task / bitim / time events, staff message — Implementation Plan

> REQUIRED SUB-SKILL: superpowers:executing-plans. Spec: owner's §5.1–5.3, §8; design "Other events", `notify_staff`.

## Decisions
- Migration 122. Events `pay_partial, pay_full, task_overdue, no_open_tasks, owner_changed, repeat_request, event_before, event_after, at_datetime`; action `notify_staff`. `stage_id` NULL ("Hamma ochiq bosqichlar") for payment, task and time events only.
- Run kinds: stage-bound events carry the current `entry_id` (left = cancelled, as before); all-stages runs carry none — a move doesn't cancel them, the bitim must still be open when they act.
- Payment events come from `event_participants.paid/price` at COMMIT (deferred trigger: cash + cashback = one event); never for a no-show; matched to bitimlar by client + the voronka's event. `full:<participant>` once; partial once per transaction. Re-check: still partial / still paid in full.
- `no_open_tasks` at COMMIT too; re-check: still none. `task_overdue` by the worker's scan, key task + due time (a moved deadline counts again), never for the trigger's own task. `repeat_request` = intake's "Qayta murojaat" feed row. `owner_changed`: an `owner_set` trigger's own change never starts an `owner_set`.
- Time events fire once per (trigger, due time) — `crm_trigger_fires` — within 12 h of the time, never for a time before the trigger or the voronka was switched on (`enabled_at`, `triggers_on_at`). Audience: bitimlar (stage / all open) or the event's paying participants (one run per phone, SMS only).
- Every new hook swallows its own error (WARNING): a trigger must never break a payment, a task or a lead intake.
- `notify_staff {to: owner|users, users[], text}`: the function returns chats + context, the worker sends through the bot after the commit; nobody with Start → skipped "Botda Start bosilmagan".
- Web: the new events/actions in `lib/triggers.ts`, a "Hamma ochiq bosqichlar" column, event settings in the form (kun, soat, kimga, sana), presets Tadbir eslatmasi and Bitim qotib qoldi.
