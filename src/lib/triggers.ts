// CRM triggers (118–120): what the screen builds and shows. Pure — the queries are in lib/supabase/queries/triggers.ts.
// A new event or action = one line in EVENTS / ACTIONS (and its form block in TriggerForm); what isn't ready isn't listed.

export type TriggerEvent = "stage_enter" | "stage_create" | "stage_enter_or_create"
export type TriggerAction = "sms" | "task_open" | "tasks_close" | "stage_set" | "owner_set"
export type DelayUnit = "min" | "hour" | "day"

export interface TaskDue { type: "after" | "next_workday" | "work_hours"; amount?: number; unit?: DelayUnit; at?: string }
export interface ActionCfg {
  template_id?: string; important?: boolean                                   // sms
  text?: string; kind?: "call" | "meeting" | "email" | "other"; due?: TaskDue; assignee?: string   // task_open ('owner' or a profile id)
  scope?: "all" | "trigger"                                                   // tasks_close
  stage_id?: string; loss_reason?: string                                     // stage_set
  mode?: "user" | "round_robin"; users?: string[]                             // owner_set
}

export interface TriggerDraft {
  id?: string
  enabled?: boolean   // an existing one's state
  stage_id: string
  name: string
  event: TriggerEvent
  delay_amount: number
  delay_unit: DelayUnit
  action: TriggerAction
  action_cfg: ActionCfg
}
export interface Trigger extends TriggerDraft { id: string; pipeline_id: string; enabled: boolean; position: number }

export const EVENTS: { id: TriggerEvent; label: string }[] = [
  { id: "stage_enter", label: "Bosqichga o'tganda" },
  { id: "stage_create", label: "Bosqichda yaratilganda" },
  { id: "stage_enter_or_create", label: "O'tganda yoki yaratilganda" },
]
export const ACTIONS: { id: TriggerAction; label: string; verb: string }[] = [
  { id: "sms", label: "SMS", verb: "SMS yuborish" },
  { id: "task_open", label: "Vazifa", verb: "Vazifa ochish" },
  { id: "tasks_close", label: "Vazifa", verb: "Vazifalarni yopish" },
  { id: "stage_set", label: "Bosqich", verb: "Bosqichni o'zgartirish" },
  { id: "owner_set", label: "Mas'ul", verb: "Mas'ulni o'zgartirish" },
]
export const actionOf = (id: TriggerAction) => ACTIONS.find((a) => a.id === id)!
export const UNITS: { id: DelayUnit; label: string }[] = [{ id: "min", label: "daqiqa" }, { id: "hour", label: "soat" }, { id: "day", label: "kun" }]

const FROM: Record<DelayUnit, string> = { min: "daqiqadan", hour: "soatdan", day: "kundan" }
export const whenLabel = (amount: number, unit: DelayUnit) => (amount === 0 ? "darhol" : `${amount} ${FROM[unit]} keyin`)

export const emptyDraft = (stageId: string): TriggerDraft =>
  ({ stage_id: stageId, name: "", event: "stage_enter", delay_amount: 0, delay_unit: "min", action: "sms", action_cfg: {} })

export type Preset = Pick<TriggerDraft, "name" | "event" | "delay_amount" | "delay_unit" | "action" | "action_cfg">
const p = (name: string, event: TriggerEvent, delay_amount: number, delay_unit: DelayUnit, action: TriggerAction, action_cfg: ActionCfg = {}): Preset =>
  ({ name, event, delay_amount, delay_unit, action, action_cfg })
/** The owner's ready-made set (spec §11) — only those whose event and action exist; an SMS text is always picked by hand */
export const PRESETS: Preset[] = [
  p("Bog'lana olmadik", "stage_enter", 5, "min", "sms"),
  p("Ikkinchi urinish", "stage_enter", 2, "day", "sms"),
  p("O'ylab turganga eslatma", "stage_enter", 20, "hour", "sms"),
  p("O'ylab turganga qo'ng'iroq", "stage_enter", 2, "day", "task_open", { text: "O'ylab ko'radi — qo'ng'iroq qiling", kind: "call", due: { type: "after", amount: 0, unit: "min" }, assignee: "owner" }),
  p("To'lov tasdig'i", "stage_enter", 5, "min", "sms", { important: true }),
  p("Yangi lidga qo'ng'iroq", "stage_create", 0, "min", "task_open", { text: "Yangi lid — qo'ng'iroq qiling", kind: "call", due: { type: "work_hours", amount: 1 }, assignee: "owner" }),
  p("Qayta qo'ng'iroq", "stage_enter", 0, "min", "task_open", { text: "Qayta qo'ng'iroq qiling", kind: "call", due: { type: "next_workday", at: "11:00" }, assignee: "owner" }),
  p("Muvaffaqiyatsizga eslatma", "stage_enter", 14, "day", "sms"),
  p("Yopilganda tozalash", "stage_enter", 0, "min", "tasks_close", { scope: "all" }),
]
export const applyPreset = (d: TriggerDraft, x: Preset): TriggerDraft => ({ ...d, ...x, action_cfg: structuredClone(x.action_cfg) })

/** An SMS trigger without a chosen text may be saved but not switched on */
export const canEnable = (d: Pick<TriggerDraft, "action" | "action_cfg">) => d.action !== "sms" || !!d.action_cfg.template_id

/** 118 cancels a trigger's queued runs when anything but its name changes: the user is asked first */
export function emptiesQueue(before: TriggerDraft, after: TriggerDraft): boolean {
  const key = (d: TriggerDraft) => JSON.stringify([d.stage_id, d.event, d.delay_amount, d.delay_unit, d.action, d.action_cfg])
  return !!before.enabled && key(before) !== key(after)
}

export function draftError(d: TriggerDraft, stages: { id: string; is_lost: boolean }[]): string | null {
  const c = d.action_cfg
  if (!d.stage_id) return "Bosqichni tanlang"
  if (d.action === "task_open" && !c.text?.trim()) return "Vazifa matnini yozing"
  if (d.action === "stage_set") {
    if (!c.stage_id) return "Qaysi bosqichga o'tishini tanlang"
    if (c.stage_id === d.stage_id) return "Boshqa bosqich tanlang"
    if (stages.find((s) => s.id === c.stage_id)?.is_lost && !c.loss_reason) return "Yutqazish sababini tanlang"
  }
  if (d.action === "owner_set" && !c.users?.length) return "Xodim tanlang"
  return null
}
