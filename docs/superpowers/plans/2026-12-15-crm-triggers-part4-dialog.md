# CRM triggers — Part 4: the "Qayta aloqa" dialog — Implementation Plan

> REQUIRED SUB-SKILL: superpowers:executing-plans. Spec: owner's §6.3; design "The Qayta aloqa dialog".

**Goal:** moving a bitim into a stage that asks for the call result opens a dialog that can't be dismissed; the answer, the move and the task are one transaction.

## Decisions
- Migration 121: `crm_stages.ask_call_result` (new non-legacy voronka: a stage inserted as "Qayta aloqa" → true); `crm_call_results (lead_id, entry_id, answer no_answer|later, next_call_at, note, task_id, created_by, created_at)`; `entries.via` + `dialog`; `crm_notes.kind` + `call_result`.
- In such a stage a move queues no enter-triggers until `no_answer` is saved; created-in-stage triggers still run. Runs queued by an answer are keyed `entry:<entry>:<result>` (an answer can repeat).
- RPCs (DEFINER, `sotuv-crmn`): `move_lead_with_call_result(lead, stage, answer, next_call_at, note)`, `record_call_result(lead, answer, next_call_at, note)`. Transitions = spec's table; plus (call): later → no_answer closes the "keyinroq" task (the call was just made), otherwise the trigger's own call task would be refused as a duplicate.
- `crm_trigger_execute` re-check: latest answer `later` → skipped "Mijoz keyinroq dedi"; asked stage, not created there, no answer → skipped "Qo'ng'iroq natijasi yo'q". `crm_trigger_apply_existing` in such a stage: only bitimlar whose latest answer is `no_answer`.
- Web: `lib/callResult.ts` `askCallResult()` + `CallResultHost` (no Esc / backdrop / X), used by the Kanban drop, the bitim page (desktop + mobile) and the voronka select; "Qo'ng'iroq natijasi" button on the card and the bitim page; a toggle in Voronka sozlamalari.
