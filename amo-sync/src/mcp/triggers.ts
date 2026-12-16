// CRM triggers through the connector (125): list, build, edit, switch on / off. No delete tool on purpose: off is enough.
// RLS lets the Sotuv module write crm_triggers, the database's own guards (event settings, photo triggers) hold here too,
// and every change lands in activity_log by the table's trigger. What only the web form checked is checked in `settle`.
import * as z from "zod"
import type { UserSql } from "./db"
import { tool, ToolError, uuid } from "./def"
import type { ToolDef } from "./def"

const EVENTS = ["stage_enter", "stage_create", "stage_enter_or_create", "pay_partial", "pay_full", "task_overdue", "no_open_tasks", "owner_changed", "repeat_request", "event_before", "event_after", "at_datetime"] as const
const ANY_STAGE: string[] = ["pay_partial", "pay_full", "task_overdue", "no_open_tasks", "event_before", "event_after", "at_datetime"]
const ACTIONS = ["sms", "task_open", "tasks_close", "stage_set", "owner_set", "notify_staff"] as const
const TIME: string[] = ["event_before", "event_after", "at_datetime"]
const hhmm = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, "must be HH:MM")

const FIELDS = {
  name: z.string().trim().min(1).max(120).optional(),
  stage_id: uuid.nullable().optional(),
  event: z.enum(EVENTS).optional(),
  event_days: z.number().int().min(0).max(365).optional(),
  event_time: hhmm.optional(),
  event_datetime: z.string().regex(/^\d{4}-\d{2}-\d{2}T([01]\d|2[0-3]):[0-5]\d$/, "must be YYYY-MM-DDTHH:MM").optional(),
  audience: z.enum(["leads", "participants"]).optional(),
  delay_amount: z.number().int().min(0).max(999).optional(),
  delay_unit: z.enum(["min", "hour", "day"]).optional(),
  action: z.enum(ACTIONS).optional(),
  sms_template_id: uuid.optional(),
  sms_important: z.boolean().optional(),
  task_text: z.string().trim().min(1).max(300).optional(),
  task_kind: z.enum(["call", "meeting", "email", "other"]).optional(),
  task_due_amount: z.number().int().min(0).max(999).optional(),
  task_due_unit: z.enum(["min", "hour", "day"]).optional(),
  task_assignee_id: uuid.nullable().optional(),
  close_scope: z.enum(["all", "trigger"]).optional(),
  to_stage_id: uuid.optional(),
  loss_reason: z.string().trim().min(1).max(100).optional(),
  staff_ids: z.array(uuid).max(20).optional(),
  message: z.string().trim().min(1).max(500).optional(),
}
/** For another event's or an untagged text: only after the user has seen it and agreed */
const CONFIRM = z.boolean().optional()
type Args = z.infer<z.ZodObject<typeof FIELDS>>

const FIELDS_DOC = `event: stage_enter (a bitim moves into the stage), stage_create (made in it), stage_enter_or_create, pay_partial / pay_full (a payment at the voronka's event), task_overdue, no_open_tasks, owner_changed, repeat_request, event_before / event_after (event_days days before the event's first / after its last day at event_time, Tashkent), at_datetime (event_datetime, Tashkent). stage_id null = every open stage, only for payment, task and time events. delay_amount + delay_unit (min / hour / day) = when after the event it acts, 0 = at once; time events have no delay. action and its fields: sms — sms_template_id (from list_triggers → sms_texts), sms_important (true = outside the daily limit: payment confirmations, reminders), and audience "participants" to send an event_before / event_after SMS to the event's paying participants instead of the voronka's bitimlar; task_open — task_text, task_kind (default call), task_due_amount + task_due_unit (default at once), task_assignee_id (default and null = the bitim's owner); tasks_close — close_scope all / trigger; stage_set — to_stage_id, and loss_reason when that stage is the lost one; owner_set — staff_ids, taken in turn; notify_staff — message, staff_ids (omitted = the bitim's owner), through the Telegram bot.`

interface Row { id: string; pipeline_id: string; stage_id: string | null; name: string; event: string; event_cfg: Record<string, unknown>; delay_amount: number; delay_unit: string; action: string; action_cfg: Record<string, unknown>; enabled: boolean }
const cols = (tx: UserSql) => tx`id, pipeline_id, stage_id, name, event, event_cfg, delay_amount, delay_unit, action, action_cfg, enabled`

interface Text { id: string; text: string; kind: string; scope: string; ids: string[] }
const texts = (tx: UserSql, pipeline: string) => tx<Text[]>`select id, text, kind, scope, ids from public.trigger_sms_templates(${pipeline}::uuid)`

async function pipelineOf(tx: UserSql, id: string) {
  const [p] = await tx<{ id: string; name: string; triggers_enabled: boolean; event: string | null }[]>`
    select p.id, p.name, p.triggers_enabled, e.name as event from public.crm_pipelines p left join public.events e on e.id = p.event_id where p.id = ${id}`
  if (!p) throw new ToolError("Voronka topilmadi")
  return p
}

/** The given fields over what is there, then everything the web form would refuse. Switching the event or the action drops the old one's settings. */
async function settle(tx: UserSql, old: Omit<Row, "id">, a: Args): Promise<Omit<Row, "id">> {
  const t = { ...old, name: a.name ?? old.name, stage_id: a.stage_id === undefined ? old.stage_id : a.stage_id, event: a.event ?? old.event, action: a.action ?? old.action,
    delay_amount: a.delay_amount ?? old.delay_amount, delay_unit: a.delay_unit ?? old.delay_unit }
  const e: Record<string, unknown> = t.event === old.event ? { ...old.event_cfg } : {}
  const c: Record<string, unknown> = t.action === old.action ? { ...old.action_cfg } : {}

  if (t.event === "event_before" || t.event === "event_after") {
    e.days = a.event_days ?? e.days ?? 1; e.at = a.event_time ?? e.at ?? "11:00"; e.audience = a.audience ?? e.audience ?? "leads"
    if (e.audience === "participants" && t.action !== "sms") throw new ToolError("Tadbir ishtirokchilariga faqat SMS yuboriladi")
  } else if (t.event === "at_datetime") {
    e.at = a.event_datetime ?? e.at
    if (!e.at) throw new ToolError("event_datetime kerak")
    if (a.event_datetime && new Date(`${a.event_datetime}:00+05:00`).getTime() <= Date.now()) throw new ToolError("Bu sana va soat o'tib ketgan")
  }
  if (TIME.includes(t.event)) { t.delay_amount = 0; t.delay_unit = "min" }
  if (!t.stage_id && !ANY_STAGE.includes(t.event)) throw new ToolError("Bu voqea uchun stage_id kerak")

  const stages = await tx<{ id: string; is_lost: boolean }[]>`select id, is_lost from public.crm_stages where pipeline_id = ${t.pipeline_id}`
  if (t.stage_id && !stages.some((s) => s.id === t.stage_id)) throw new ToolError("Bosqich bu voronkaga tegishli emas")

  const people = async (ids: string[]) => {
    const [r] = await tx<{ n: number }[]>`select count(*)::int as n from public.profiles where id = any(${tx.array(ids)}::uuid[]) and is_active is distinct from false`
    if (r!.n !== new Set(ids).size) throw new ToolError("Xodim topilmadi yoki nofaol")
  }
  switch (t.action) {
    case "sms":
      if (a.sms_template_id) c.template_id = a.sms_template_id
      if (a.sms_important !== undefined) c.important = a.sms_important
      if (a.sms_template_id && !(await texts(tx, t.pipeline_id)).some((x) => x.ids.includes(a.sms_template_id!)))
        throw new ToolError("Bu SMS matni yaroqsiz: list_triggers → sms_texts ro'yxatidan tanlang")
      break
    case "task_open": {
      c.text = a.task_text ?? c.text; c.kind = a.task_kind ?? c.kind ?? "call"
      if (a.task_due_amount !== undefined || a.task_due_unit !== undefined || !c.due) c.due = { type: "after", amount: a.task_due_amount ?? 0, unit: a.task_due_unit ?? "min" }
      if (a.task_assignee_id !== undefined || !c.assignee) c.assignee = a.task_assignee_id ?? "owner"
      if (a.task_assignee_id) await people([a.task_assignee_id])
      if (!c.text) throw new ToolError("task_text kerak")
      break
    }
    case "tasks_close": c.scope = a.close_scope ?? c.scope ?? "all"; break
    case "stage_set": {
      if (a.to_stage_id && a.to_stage_id !== c.stage_id) { c.stage_id = a.to_stage_id; delete c.loss_reason }
      if (a.loss_reason) c.loss_reason = a.loss_reason
      const to = stages.find((s) => s.id === c.stage_id)
      if (!to) throw new ToolError("to_stage_id shu voronkaning bosqichi bo'lishi kerak")
      if (to.id === t.stage_id) throw new ToolError("Boshqa bosqich tanlang")
      if (!to.is_lost) delete c.loss_reason
      else {
        const [r] = await tx<{ ok: boolean; all: string }[]>`select ${(c.loss_reason as string) ?? ""} = any(public.crm_loss_reasons()) as ok, array_to_string(public.crm_loss_reasons(), ', ') as all`
        if (!r!.ok) throw new ToolError(`loss_reason kerak: ${r!.all}`)
      }
      break
    }
    case "owner_set":
      if (a.staff_ids) { await people(a.staff_ids); c.users = a.staff_ids }
      c.mode ??= "round_robin"
      if (!(c.users as string[] | undefined)?.length) throw new ToolError("staff_ids kerak")
      break
    case "notify_staff":
      c.text = a.message ?? c.text
      if (a.staff_ids) { await people(a.staff_ids); c.users = a.staff_ids; c.to = a.staff_ids.length ? "users" : "owner" }
      c.to ??= "owner"
      if (!c.text) throw new ToolError("message kerak")
  }
  return { ...t, event_cfg: e, action_cfg: c }
}

/** An SMS trigger may be on only with a text that can go out; another event's or an untagged one asks first (the web form's rules) */
async function assertReady(tx: UserSql, t: Omit<Row, "id">, confirmed: boolean | undefined): Promise<void> {
  if (t.action !== "sms") return
  const x = (await texts(tx, t.pipeline_id)).find((x) => x.ids.includes(String(t.action_cfg.template_id ?? "")))
  if (!x) throw new ToolError("Avval yaroqli SMS matnini tanlang (sms_template_id)")
  if ((x.scope === "other" || x.scope === "untagged") && !confirmed)
    throw new ToolError(`${x.scope === "other" ? "Bu SMS matni boshqa tadbirga belgilangan" : "Bu SMS matniga tadbir belgisi qo'yilmagan, unda boshqa tadbirning sanasi yoki nomi bo'lishi mumkin"}. Matnni foydalanuvchiga ko'rsating: «${x.text}». U rozi bo'lsa, confirm_text: true bilan qayta chaqiring`)
}

/** What the caller must know beside the trigger itself */
async function notes(tx: UserSql, t: Row): Promise<string[]> {
  const p = await pipelineOf(tx, t.pipeline_id)
  const out: string[] = []
  if (!t.enabled) out.push("Trigger o'chiq: yoqish uchun toggle_trigger")
  if (!p.triggers_enabled) out.push("Voronkaning umumiy triggerlar tugmasi o'chiq: yoqilmaguncha hech bir trigger ishlamaydi (platformada yoqiladi)")
  if (!p.event && (t.event.startsWith("pay_") || t.event.startsWith("event_"))) out.push("Voronka tadbirga bog'lanmagan: bu voqea ishlamaydi")
  if (t.action === "sms") {
    const x = (await texts(tx, t.pipeline_id)).find((x) => x.ids.includes(String(t.action_cfg.template_id ?? "")))
    if (!x) out.push("SMS matni tanlanmagan yoki yaroqsiz")
    else if (x.scope === "other") out.push("Diqqat: SMS matni boshqa tadbirga belgilangan")
    else if (x.scope === "untagged") out.push("SMS matnida tadbir belgisi yo'q: matnda boshqa tadbirning sanasi yoki nomi yo'qligini tekshiring")
  }
  return out
}

async function locked(tx: UserSql, id: string): Promise<Row> {
  const [t] = await tx<Row[]>`select ${cols(tx)} from public.crm_triggers where id = ${id} and archived_at is null for update`
  if (!t) throw new ToolError("Trigger topilmadi")
  return t
}
const waiting = async (tx: UserSql, id: string) => (await tx<{ n: number }[]>`select count(*)::int as n from public.crm_trigger_runs where trigger_id = ${id} and status = 'pending'`)[0]!.n

export const TRIGGER_TOOLS: ToolDef[] = [
  tool({ name: "list_triggers", title: "A voronka's triggers", module: "sotuv-crmn", input: { pipeline_id: uuid },
    description: "The CRM triggers (stage automation) of one voronka: { pipeline (triggers_enabled = the voronka's own switch; off = nothing runs), stages, triggers, sms_texts }. Each trigger: id, name, stage_id (null = every open stage), event + event_cfg, delay_amount / delay_unit, action + action_cfg, enabled, waiting (runs in the queue now), done_30d (times it acted in the last 30 days). sms_texts = the Eskiz-approved texts a trigger may send: id, text ({ism}, {tadbir}, {tadbir_sana}, {tolangan_summa}, {qoldiq_summa} are filled with the client's data), kind (promo = only 09:00-18:00, reminder = any hour), scope (this = this voronka's event, general, other = another event's text, untagged). Pipeline and stage ids: reference.",
    run: async (tx, a) => ({
      pipeline: await pipelineOf(tx, a.pipeline_id),
      stages: await tx`select id, name, is_won, is_lost from public.crm_stages where pipeline_id = ${a.pipeline_id} order by sort_order`,
      triggers: await tx`select ${cols(tx)},
          (select count(*)::int from public.crm_trigger_runs r where r.trigger_id = t.id and r.status = 'pending') as waiting,
          (select count(*)::int from public.crm_trigger_runs r where r.trigger_id = t.id and r.status = 'done' and r.finished_at > now() - interval '30 days') as done_30d
        from public.crm_triggers t where pipeline_id = ${a.pipeline_id} and archived_at is null order by position, created_at`,
      sms_texts: (await texts(tx, a.pipeline_id)).map((x) => ({ id: x.id, text: x.text, kind: x.kind, scope: x.scope })),
    }) }),
  tool({ name: "create_trigger", title: "Add a trigger", module: "sotuv-crmn", write: true,
    input: { pipeline_id: uuid, ...FIELDS, event: z.enum(EVENTS), action: z.enum(ACTIONS), name: FIELDS.name.unwrap() },
    description: `Adds a trigger to a voronka. It is always saved switched OFF; turn it on with toggle_trigger after showing the user what it will do. Never invent an SMS or task text: ask. ${FIELDS_DOC} Returns { trigger, notes } — pass the notes on to the user.`,
    run: async (tx, a) => {
      await pipelineOf(tx, a.pipeline_id)
      const t = await settle(tx, { pipeline_id: a.pipeline_id, stage_id: null, name: a.name, event: a.event, event_cfg: {}, delay_amount: 0, delay_unit: "min", action: a.action, action_cfg: {}, enabled: false }, a)
      const [row] = await tx<Row[]>`
        insert into public.crm_triggers (pipeline_id, stage_id, name, event, event_cfg, delay_amount, delay_unit, action, action_cfg)
        values (${t.pipeline_id}, ${t.stage_id}, ${t.name}, ${t.event}, ${tx.json(t.event_cfg as never)}, ${t.delay_amount}, ${t.delay_unit}, ${t.action}, ${tx.json(t.action_cfg as never)})
        returning ${cols(tx)}`
      return { trigger: row!, notes: await notes(tx, row!) }
    } }),
  tool({ name: "update_trigger", title: "Edit a trigger", module: "sotuv-crmn", write: true, input: { id: uuid, ...FIELDS, confirm_text: CONFIRM },
    description: `Edits a trigger; only the fields you pass change (changing event or action drops the old one's settings). It stays on or off as it was. Editing anything but the name empties the trigger's queue: cancelled = how many waiting runs were dropped; tell the user before editing a trigger that has waiting runs. ${FIELDS_DOC} Returns { trigger, cancelled, notes }.`,
    run: async (tx, { id, confirm_text, ...a }) => {
      if (Object.values(a).every((v) => v === undefined)) throw new ToolError("O'zgartirish uchun hech narsa berilmadi")
      const old = await locked(tx, id), before = await waiting(tx, id)
      const t = await settle(tx, old, a)
      if (t.enabled && (t.action !== old.action || t.action_cfg.template_id !== old.action_cfg.template_id)) await assertReady(tx, t, confirm_text)
      const [row] = await tx<Row[]>`
        update public.crm_triggers set stage_id = ${t.stage_id}, name = ${t.name}, event = ${t.event}, event_cfg = ${tx.json(t.event_cfg as never)}, delay_amount = ${t.delay_amount},
          delay_unit = ${t.delay_unit}, action = ${t.action}, action_cfg = ${tx.json(t.action_cfg as never)} where id = ${id} returning ${cols(tx)}`
      return { trigger: row!, cancelled: before - await waiting(tx, id), notes: await notes(tx, row!) }
    } }),
  tool({ name: "toggle_trigger", title: "Switch a trigger on or off", module: "sotuv-crmn", write: true, input: { id: uuid, enabled: z.boolean(), confirm_text: CONFIRM },
    description: "Switches one trigger on or off. On = it acts on what happens from now on (bitimlar already in the stage are not touched) and may send real SMS to clients, so switch on only what the user asked to. An SMS text of another event, or one with no event tag, is refused until you have shown it to the user and they agreed: then pass confirm_text: true (the same in update_trigger). Off = its waiting runs are dropped (cancelled = how many). Triggers can't be deleted here. Returns { trigger, cancelled, notes }.",
    run: async (tx, a) => {
      const old = await locked(tx, a.id), before = await waiting(tx, a.id)
      if (a.enabled && !old.enabled) await assertReady(tx, old, a.confirm_text)
      const [row] = old.enabled === a.enabled ? [old] : await tx<Row[]>`update public.crm_triggers set enabled = ${a.enabled} where id = ${a.id} returning ${cols(tx)}`
      return { trigger: row!, cancelled: before - await waiting(tx, a.id), notes: await notes(tx, row!) }
    } }),
]
