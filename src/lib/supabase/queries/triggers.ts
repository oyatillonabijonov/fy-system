import type { SupabaseClient } from "@supabase/supabase-js"
import { supabase } from "../client"
import type { Trigger, TriggerDraft } from "@/lib/triggers"

// ponytail: untyped client until `bun run gen:types` picks up migrations 118–120
const db = supabase as unknown as SupabaseClient
const COLS = "id, pipeline_id, stage_id, name, event, event_cfg, delay_amount, delay_unit, action, action_cfg, enabled, position"

export async function getTriggers(pipelineId: string): Promise<Trigger[]> {
  const { data, error } = await db.from("crm_triggers").select(COLS).eq("pipeline_id", pipelineId).is("archived_at", null).order("position").order("created_at")
  if (error) throw error
  return data as Trigger[]
}

/** New triggers are saved off (118's default); returns the id */
export async function saveTrigger(d: TriggerDraft & { pipeline_id: string }): Promise<string> {
  const row = { pipeline_id: d.pipeline_id, stage_id: d.stage_id, name: d.name.trim(), event: d.event, event_cfg: d.event_cfg, delay_amount: d.delay_amount, delay_unit: d.delay_unit, action: d.action, action_cfg: d.action_cfg }
  const q = d.id ? db.from("crm_triggers").update(row).eq("id", d.id) : db.from("crm_triggers").insert(row)
  const { data, error } = await q.select("id").single()
  if (error) throw error
  return (data as { id: string }).id
}

export async function patchTrigger(id: string, patch: Partial<{ enabled: boolean; stage_id: string | null; archived_at: string }>): Promise<void> {
  const { error } = await db.from("crm_triggers").update(patch).eq("id", id)
  if (error) throw error
}

/** The voronka switch; a legacy voronka is switched on only by an admin (the database refuses others) */
export async function setPipelineTriggers(id: string, on: boolean): Promise<void> {
  const { error } = await db.rpc("set_pipeline_triggers", { p_pipeline: id, p_on: on })
  if (error) throw error
}

/** "Hozirgi bitimlarga ham qo'llash": commit=false only counts */
export async function applyToExisting(id: string, commit: boolean): Promise<{ leads: number; sms: number }> {
  const { data, error } = await db.rpc("crm_trigger_apply_existing", { p_trigger: id, p_commit: commit })
  if (error) throw error
  return data as { leads: number; sms: number }
}

export type TextScope = "this" | "general" | "other" | "untagged"
export interface TriggerText { id: string; text: string; eskiz_id: number | null; kind: "promo" | "reminder"; event_id: string | null; is_general: boolean; scope: TextScope; ids: string[] }   // ids: every copy of the text in Eskiz
export async function getTriggerTexts(pipelineId: string): Promise<TriggerText[]> {
  const { data, error } = await db.rpc("trigger_sms_templates", { p_pipeline: pipelineId })
  if (error) throw error
  return data as TriggerText[]
}

/** "Namuna" (125): the text with a real bitim's data in its blanks; examples = the blanks that bitim has nothing for */
export interface SmsPreview { text: string; lead: string | null; examples: string[] }
export async function getSmsPreview(pipelineId: string, templateId: string): Promise<SmsPreview> {
  const { data, error } = await db.rpc("trigger_sms_preview", { p_pipeline: pipelineId, p_template: templateId })
  if (error) throw error
  return data as SmsPreview
}

/** "Sinov SMS": the text to a colleague's own phone; dry = the worker is in test mode and this number isn't on its list;
 *  send_at = an advertising text waits for 09:00 (124) */
export async function sendTestSms(v: { templateId: string; staffId: string; pipelineId: string }): Promise<{ dry: boolean; phone: string; send_at: string | null }> {
  const { data: { session } } = await supabase.auth.getSession()
  const res = await fetch(`${(import.meta.env.VITE_SUPABASE_URL as string).replace(/\/$/, "")}/hooks/triggers/test-sms`, {
    method: "POST", headers: { Authorization: `Bearer ${session?.access_token ?? ""}`, "Content-Type": "application/json" },
    body: JSON.stringify({ template_id: v.templateId, staff_id: v.staffId, pipeline_id: v.pipelineId }),
  })
  const j = (await res.json().catch(() => ({}))) as { error?: string; dry?: boolean; phone?: string; send_at?: string | null }
  if (!res.ok) throw new Error(j.error ?? `HTTP ${res.status}`)
  return { dry: !!j.dry, phone: j.phone ?? "", send_at: j.send_at ?? null }
}

export type RunStatus = "pending" | "running" | "done" | "skipped" | "cancelled" | "failed" | "check"
export interface TriggerRun {
  id: number; status: RunStatus; reason: string | null; due_at: string; finished_at: string | null; result: { dry_run?: boolean; send_at?: string } | null
  trigger: { name: string; action: Trigger["action"] }; lead: { id: string; name: string } | null; participant: { full_name: string } | null
}
export const RUNS_PAGE = 20
export async function getTriggerRuns(pipelineId: string, page: number): Promise<{ rows: TriggerRun[]; total: number }> {
  const { data, error, count } = await db.from("crm_trigger_runs")
    .select("id, status, reason, due_at, finished_at, result, trigger:crm_triggers!inner(name, action, pipeline_id), lead:crm_leads(id, name), participant:event_participants(full_name)", { count: "exact" })
    .eq("trigger.pipeline_id", pipelineId).order("id", { ascending: false }).range(page * RUNS_PAGE, page * RUNS_PAGE + RUNS_PAGE - 1)
  if (error) throw error
  return { rows: data as unknown as TriggerRun[], total: count ?? 0 }
}
