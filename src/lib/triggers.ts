// CRM triggers (118–120): what the screen builds and shows. Pure — the queries are in lib/supabase/queries/triggers.ts.
// A new event or action = one line in EVENTS / ACTIONS (and its form block in TriggerForm); what isn't ready isn't listed.

export type TriggerEvent = "stage_enter" | "stage_create" | "stage_enter_or_create" | "pay_partial" | "pay_full" | "task_overdue" | "no_open_tasks"
  | "owner_changed" | "repeat_request" | "event_before" | "event_after" | "at_datetime"
export type TriggerAction = "sms" | "task_open" | "tasks_close" | "stage_set" | "owner_set" | "notify_staff"
/** Time events: how many days from the event and at what Tashkent time, or an exact date-time; who gets it */
export interface EventCfg { days?: number; at?: string; audience?: "leads" | "participants"; photos?: boolean }   // photos: waits for the event's photos link (123)
export type DelayUnit = "min" | "hour" | "day"

export interface TaskDue { type: "after" | "next_workday" | "work_hours"; amount?: number; unit?: DelayUnit; at?: string }
export interface ActionCfg {
  template_id?: string; important?: boolean                                   // sms
  text?: string; kind?: "call" | "meeting" | "email" | "other"; due?: TaskDue; assignee?: string   // task_open ('owner' or a profile id)
  scope?: "all" | "trigger"                                                   // tasks_close
  stage_id?: string; loss_reason?: string                                     // stage_set
  mode?: "user" | "round_robin"; users?: string[]                             // owner_set (users: notify_staff too)
  to?: "owner" | "users"                                                      // notify_staff (text above)
}

export interface TriggerDraft {
  id?: string
  enabled?: boolean   // an existing one's state
  stage_id: string | null   // null = "Hamma ochiq bosqichlar"
  name: string
  event: TriggerEvent
  event_cfg: EventCfg
  delay_amount: number
  delay_unit: DelayUnit
  action: TriggerAction
  action_cfg: ActionCfg
}
export interface Trigger extends TriggerDraft { id: string; pipeline_id: string; enabled: boolean; position: number }

/** `all`: may stand in the "Hamma ochiq bosqichlar" column; `time`: has its own clock instead of a delay */
export const EVENTS: { id: TriggerEvent; group: string; label: string; all?: boolean; time?: boolean }[] = [
  { id: "stage_enter", group: "Bosqich", label: "Bosqichga o'tganda" },
  { id: "stage_create", group: "Bosqich", label: "Bosqichda yaratilganda" },
  { id: "stage_enter_or_create", group: "Bosqich", label: "O'tganda yoki yaratilganda" },
  { id: "pay_partial", group: "To'lov", label: "Qisman to'lov kiritilganda", all: true },
  { id: "pay_full", group: "To'lov", label: "To'liq to'langanda", all: true },
  { id: "task_overdue", group: "Vazifa", label: "Vazifa muddati o'tganda", all: true },
  { id: "no_open_tasks", group: "Vazifa", label: "Ochiq vazifa qolmaganda", all: true },
  { id: "owner_changed", group: "Bitim", label: "Mas'ul o'zgarganda" },
  { id: "repeat_request", group: "Bitim", label: "Mijoz qayta ariza qoldirganda" },
  { id: "event_before", group: "Vaqt", label: "Tadbirdan oldin", all: true, time: true },
  { id: "event_after", group: "Vaqt", label: "Tadbirdan keyin", all: true, time: true },
  { id: "at_datetime", group: "Vaqt", label: "Aniq sana va soatda", all: true, time: true },
]
export const eventOf = (id: TriggerEvent) => EVENTS.find((e) => e.id === id)!
export const defaultEventCfg = (id: TriggerEvent): EventCfg =>
  id === "event_before" ? { days: 1, at: "11:00", audience: "leads" } : id === "event_after" ? { days: 1, at: "11:00", audience: "participants" } : {}
export const ACTIONS: { id: TriggerAction; label: string; verb: string }[] = [
  { id: "sms", label: "SMS", verb: "SMS yuborish" },
  { id: "task_open", label: "Vazifa", verb: "Vazifa ochish" },
  { id: "tasks_close", label: "Vazifa", verb: "Vazifalarni yopish" },
  { id: "stage_set", label: "Bosqich", verb: "Bosqichni o'zgartirish" },
  { id: "owner_set", label: "Mas'ul", verb: "Mas'ulni o'zgartirish" },
  { id: "notify_staff", label: "Xodimga xabar", verb: "Xodimga xabar" },
]
export const actionOf = (id: TriggerAction) => ACTIONS.find((a) => a.id === id)!
export const UNITS: { id: DelayUnit; label: string }[] = [{ id: "min", label: "daqiqa" }, { id: "hour", label: "soat" }, { id: "day", label: "kun" }]

const FROM: Record<DelayUnit, string> = { min: "daqiqadan", hour: "soatdan", day: "kundan" }
export const whenLabel = (amount: number, unit: DelayUnit) => (amount === 0 ? "darhol" : `${amount} ${FROM[unit]} keyin`)

const MONTHS = ["yan", "fev", "mar", "apr", "may", "iyn", "iyl", "avg", "sen", "okt", "noy", "dek"]
/** The card's time line: "5 daqiqadan keyin", "To'liq to'langanda · darhol", "1 kun oldin, 11:00", "20-dek, 10:00" */
export function cardWhen(t: Pick<TriggerDraft, "event" | "event_cfg" | "delay_amount" | "delay_unit">): string {
  const { days, at } = t.event_cfg
  if (t.event === "event_before") return days === 0 ? `tadbir kuni, ${at}` : `${days} kun oldin, ${at}`
  if (t.event === "event_after") return days === 0 ? `tadbir tugagan kuni, ${at}` : `${days} kun keyin, ${at}`
  if (t.event === "at_datetime") { const [d = "", h = ""] = (at ?? "").split("T"); return `${Number(d.slice(8))}-${MONTHS[Number(d.slice(5, 7)) - 1] ?? ""}, ${h}` }
  const when = whenLabel(t.delay_amount, t.delay_unit)
  return t.event.startsWith("stage_") ? when : `${eventOf(t.event).label} · ${when}`
}

export const emptyDraft = (stageId: string | null): TriggerDraft =>
  ({ stage_id: stageId, name: "", event: stageId ? "stage_enter" : "pay_full", event_cfg: {}, delay_amount: 0, delay_unit: "min", action: "sms", action_cfg: {} })

export type Preset = Pick<TriggerDraft, "name" | "event" | "event_cfg" | "delay_amount" | "delay_unit" | "action" | "action_cfg">
const p = (name: string, event: TriggerEvent, delay_amount: number, delay_unit: DelayUnit, action: TriggerAction, action_cfg: ActionCfg = {}, event_cfg: EventCfg = {}): Preset =>
  ({ name, event, event_cfg, delay_amount, delay_unit, action, action_cfg })
/** The owner's ready-made set (spec §11) — only those whose event and action exist; an SMS text is always picked by hand */
export const PRESETS: Preset[] = [
  p("Bog'lana olmadik", "stage_enter", 5, "min", "sms"),
  p("Ikkinchi urinish", "stage_enter", 2, "day", "sms"),
  p("O'ylab turganga eslatma", "stage_enter", 20, "hour", "sms"),
  p("O'ylab turganga qo'ng'iroq", "stage_enter", 2, "day", "task_open", { text: "O'ylab ko'radi — qo'ng'iroq qiling", kind: "call", due: { type: "after", amount: 0, unit: "min" }, assignee: "owner" }),
  p("To'lov tasdig'i", "stage_enter", 5, "min", "sms", { important: true }),
  p("Tadbir eslatmasi", "event_before", 0, "min", "sms", { important: true }, { days: 1, at: "11:00", audience: "leads" }),
  p("Tadbir suratlari", "event_after", 0, "min", "sms", { important: true }, { days: 4, at: "11:00", audience: "participants", photos: true }),
  p("Yangi lidga qo'ng'iroq", "stage_create", 0, "min", "task_open", { text: "Yangi lid — qo'ng'iroq qiling", kind: "call", due: { type: "work_hours", amount: 1 }, assignee: "owner" }),
  p("Qayta qo'ng'iroq", "stage_enter", 0, "min", "task_open", { text: "Qayta qo'ng'iroq qiling", kind: "call", due: { type: "next_workday", at: "11:00" }, assignee: "owner" }),
  p("Bitim qotib qoldi", "stage_enter", 4, "day", "notify_staff", { to: "owner", text: "Bitim 4 kundan beri shu bosqichda turibdi" }),
  p("Muvaffaqiyatsizga eslatma", "stage_enter", 14, "day", "sms"),
  p("Yopilganda tozalash", "stage_enter", 0, "min", "tasks_close", { scope: "all" }),
]
/** The stage stays, unless the preset's event can't stand in "Hamma ochiq bosqichlar" (then the first stage) */
export const applyPreset = (d: TriggerDraft, x: Preset, firstStage?: string): TriggerDraft =>
  ({ ...d, ...x, stage_id: d.stage_id ?? (eventOf(x.event).all ? null : firstStage ?? null), event_cfg: { ...x.event_cfg }, action_cfg: structuredClone(x.action_cfg) })

/** An SMS trigger without a chosen text may be saved but not switched on */
export const canEnable = (d: Pick<TriggerDraft, "action" | "action_cfg">) => d.action !== "sms" || !!d.action_cfg.template_id

/** 118 cancels a trigger's queued runs when anything but its name changes: the user is asked first */
export function emptiesQueue(before: TriggerDraft, after: TriggerDraft): boolean {
  const key = (d: TriggerDraft) => JSON.stringify([d.stage_id, d.event, d.event_cfg, d.delay_amount, d.delay_unit, d.action, d.action_cfg])
  return !!before.enabled && key(before) !== key(after)
}

const tashkentDay = (iso: string) => new Date(new Date(iso).getTime() + 5 * 3600_000).toISOString().slice(0, 10)
/** When a time trigger acts (122's crm_trigger_scan): days from the event's first / last Tashkent day, or the exact moment.
 *  null = not a time event, or the voronka has no event with a date */
export function fireAt(t: Pick<TriggerDraft, "event" | "event_cfg">, event?: { date: string | null; end_date: string | null } | null): Date | null {
  const { days, at } = t.event_cfg
  if (t.event === "at_datetime") return at ? new Date(`${at}:00+05:00`) : null
  const day = t.event === "event_before" ? event?.date : t.event === "event_after" ? event?.end_date ?? event?.date : null
  if (!day || !at || days === undefined) return null
  const d = new Date(`${tashkentDay(day)}T${at}:00+05:00`)
  d.setUTCDate(d.getUTCDate() + (t.event === "event_before" ? -days : days))
  return d
}

export const isPast = (d: Date, now = Date.now()) => d.getTime() <= now

export function draftError(d: TriggerDraft, stages: { id: string; is_lost: boolean }[], now = Date.now()): string | null {
  const c = d.action_cfg
  const ev = eventOf(d.event)
  if (!d.stage_id && !ev.all) return "Bu voqea uchun bosqichni tanlang"
  if (d.event === "at_datetime" && !d.event_cfg.at) return "Sana va soatni tanlang"
  if (d.event === "at_datetime" && fireAt(d)!.getTime() <= now) return "Bu sana va soat o'tib ketgan"
  if ((d.event === "event_before" || d.event === "event_after") && (!d.event_cfg.at || !Number.isInteger(d.event_cfg.days))) return "Kun va soatni kiriting"
  if (d.event_cfg.photos && d.event_cfg.days! > 14) return "Suratlar SMS'i ko'pi bilan 14 kundan keyin"
  if (d.event_cfg.audience === "participants" && d.action !== "sms") return "Tadbir ishtirokchilariga faqat SMS yuboriladi"
  if (d.action === "task_open" && !c.text?.trim()) return "Vazifa matnini yozing"
  if (d.action === "stage_set") {
    if (!c.stage_id) return "Qaysi bosqichga o'tishini tanlang"
    if (c.stage_id === d.stage_id) return "Boshqa bosqich tanlang"
    if (stages.find((s) => s.id === c.stage_id)?.is_lost && !c.loss_reason) return "Yutqazish sababini tanlang"
  }
  if (d.action === "owner_set" && !c.users?.length) return "Xodim tanlang"
  if (d.action === "notify_staff" && !c.text?.trim()) return "Xabar matnini yozing"
  if (d.action === "notify_staff" && c.to === "users" && !c.users?.length) return "Xodim tanlang"
  return null
}
