# CRM triggers — Part 3: the screen — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. Layouts (owner, 2026-12-15): BOTH A (Ustunlar) and B (Ro'yxat), a switch on top, the choice kept per person in `localStorage.fy_triggers_view`; a phone opens on Ro'yxat.

**Goal:** `/sotuv/triggerlar?p=<voronka>` — see, build, switch, drag, copy, archive triggers, and read their history.

**Spec:** `docs/superpowers/specs/2026-12-15-crm-triggers-design.md` (Screens, SMS text picker), owner's spec §6.1, §6.2, §7, §11.

## Global constraints

Uzbek copy; tokens/utilities of CLAUDE.md §6 (no hex, no shadows, fields rounded-control, buttons pills, confirmAction, toast via mutation meta); new trigger saved OFF; legacy voronka: switch admin-only, banner says so; no native confirm; tables/types untyped client (stale-types workaround).

## Tasks

### 1. Migration 120 + test
- `crm_trigger_apply_existing(p_trigger uuid, p_commit boolean) RETURNS jsonb {leads, sms}` SECURITY DEFINER, `sotuv-crmn`: bitimlar now in the trigger's stage whose current entry has no run of this trigger; commit needs the trigger on and the voronka switch on (else raises `Avval triggerni yoqing`), inserts runs `entry:<id>`, `due_at = greatest(now(), entered_at + delay)`; `sms` = leads when the action is sms. Event must include entering (`stage_enter`/`stage_enter_or_create`), else leads = 0.
- `crm_triggers` added to publication `supabase_realtime`.
- Test: preview counts without writing; commit queues with due = now for overdue entries and later for fresh ones; a second commit adds nothing; off trigger refused; outsider refused.
### 2. Worker: "Sinov SMS"
- `POST /hooks/triggers/test-sms` (session JWT, `sotuv-crmn`) `{template_id, staff_id}` → staff phone (`profiles.phone`) → if dry run and not a test number: `{ok:true, dry:true}`; else campaign (any_hour, created_by) + message with the Eskiz pattern. Test: handler on the stand with injected settings.
### 3. Web
- `src/lib/triggers.ts`: presets (§11, those whose event+action exist), `whenLabel(amount, unit)` ("darhol", "5 daqiqadan keyin"), `actionLabel`, pure; bun tests.
- queries/hooks `triggers.ts` / `useTriggers.ts`; page `SotuvTriggerlar.tsx` (columns, dnd, switch, menu: nusxalash / arxivlash / hozirgi bitimlarga), `TriggerForm.tsx` (sheet: preset chips → bosqich, voqea, qachon, amal + its settings; SMS picker with Shu tadbir / Umumiy / Hammasi, search, Yangilash, other-event warning, Muhim SMS, Sinov SMS; "Hozirgi bitimlarga ham qo'llash" → count → confirm → switch on + apply), `TriggerHistory.tsx` (runs, paged 20).
- Entry: button "Triggerlar" in Voronka sozlamalari and in the voronka toolbar; LiveSync TOUCHES crm_triggers; PAGE_META.
- Look at it in the browser with fixtures (desktop + phone), then commit.
### 4. Final review (fresh reviewer), fix pass, commit.
