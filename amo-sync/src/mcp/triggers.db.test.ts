// The connector's trigger tools on the throwaway stand (TEST_DATABASE_URL with 125).
import { afterAll, beforeAll, expect, test } from "bun:test"
import { makeAsUser } from "./db"
import { staff, testSql as sql } from "./testdb"
import { callTool, toolsFor } from "./tools"

const run = sql ? test : test.skip
const asUser = makeAsUser(process.env.TEST_DATABASE_URL ?? "postgres://unused")
const id = () => crypto.randomUUID()
const [pipe, other, s1, s2, lost, foreign, lead, tpl, coded] = [id(), id(), id(), id(), id(), id(), id(), id(), id()]
let seller = "", outsider = ""
type T = { trigger: { id: string; enabled: boolean; stage_id: string | null; event_cfg: Record<string, unknown>; action_cfg: Record<string, unknown>; delay_amount: number }; cancelled: number; notes: string[] }
const call = async (tool: string, args: unknown, who = seller) => callTool(asUser, who, tool, args)
const ok = async (tool: string, args: unknown) => { const r = await call(tool, args); if (!r.ok) throw new Error(r.error); return r.data as T }
const no = async (tool: string, args: unknown) => { const r = await call(tool, args); return r.ok ? "OK" : r.error }

beforeAll(async () => {
  if (!sql) return
  seller = await staff(sql, { modules: ["sotuv-crmn"], seesAll: true })
  outsider = await staff(sql, { modules: ["tadbirlar"] })
  await sql`insert into crm_pipelines (id, name) values (${pipe}, 'MCP T'), (${other}, 'MCP T2')`
  await sql`insert into crm_stages (id, pipeline_id, name, sort_order, is_lost) values (${s1}, ${pipe}, 'A', 0, false), (${s2}, ${pipe}, 'B', 1, false), (${lost}, ${pipe}, 'L', 2, true), (${foreign}, ${other}, 'X', 0, false)`
  await sql`insert into crm_leads (id, name, pipeline_id, stage_id) values (${lead}, 'x', ${pipe}, ${s1})`
  await sql`insert into sms_templates (id, title, text, pattern, status, kind) values (${tpl}, 'a', ${`MCP {tolangan_summa} ${tpl}`}, ${`MCP %w{1,10} ${tpl}`}, 'approved', 'reminder'), (${coded}, 'b', ${`{matn1} ${coded}`}, ${`%w ${coded}`}, 'approved', 'reminder')`
})
afterAll(async () => {
  if (sql) {
    await sql`delete from crm_leads where pipeline_id = ${pipe}`
    await sql`delete from crm_pipelines where id in (${pipe}, ${other})`
    await sql`delete from sms_templates where id in (${tpl}, ${coded})`
  }
  await asUser.end()
})

run("a new trigger is off; toggling it on works, and every step is in the activity log under the caller", async () => {
  const c = await ok("create_trigger", { pipeline_id: pipe, stage_id: s2, name: "To'lov SMS", event: "stage_enter", delay_amount: 5, delay_unit: "min", action: "sms", sms_template_id: tpl, sms_important: true })
  expect(c.trigger).toMatchObject({ enabled: false, stage_id: s2, delay_amount: 5, action_cfg: { template_id: tpl, important: true } })
  expect(c.notes.join()).toContain("o'chiq")
  expect(await no("toggle_trigger", { id: c.trigger.id, enabled: true })).toContain("confirm_text")   // the text has no event tag
  expect((await ok("toggle_trigger", { id: c.trigger.id, enabled: true, confirm_text: true })).trigger.enabled).toBe(true)
  await sql!`update crm_leads set stage_id = ${s2} where id = ${lead}`   // one run waits 5 minutes
  expect((await ok("update_trigger", { id: c.trigger.id, name: "Yangi nom" })).cancelled).toBe(0)
  const l = (await ok("list_triggers", { pipeline_id: pipe })) as unknown as { triggers: { id: string; name: string; waiting: number }[]; sms_texts: { id: string; text: string }[] }
  expect(l.triggers.find((x) => x.id === c.trigger.id)).toMatchObject({ name: "Yangi nom", waiting: 1 })
  expect(l.sms_texts.find((x) => x.id === tpl)!.text).toContain("{tolangan_summa}")
  expect(l.sms_texts.some((x) => x.id === coded)).toBe(false)
  expect((await ok("toggle_trigger", { id: c.trigger.id, enabled: false })).cancelled).toBe(1)
  const log = await sql!<{ action: string; actor_id: string }[]>`select action, actor_id from activity_log where entity_id = ${c.trigger.id} order by created_at`
  expect(log.map((x) => x.action)).toEqual(["created", "updated", "updated", "updated"])
  expect(log.every((x) => x.actor_id === seller)).toBe(true)
})

run("every action and event takes its own fields; changing the event drops the old settings", async () => {
  const t = (await ok("create_trigger", { pipeline_id: pipe, stage_id: s1, name: "v", event: "stage_enter", action: "task_open", task_text: "Qo'ng'iroq" })).trigger
  expect(t.action_cfg).toEqual({ text: "Qo'ng'iroq", kind: "call", due: { type: "after", amount: 0, unit: "min" }, assignee: "owner" })
  const b = (await ok("update_trigger", { id: t.id, event: "event_before", event_days: 2, stage_id: null })).trigger
  expect(b).toMatchObject({ stage_id: null, event_cfg: { days: 2, at: "11:00", audience: "leads" }, action_cfg: t.action_cfg })
  expect((await ok("update_trigger", { id: t.id, event: "stage_enter", stage_id: s1 })).trigger.event_cfg).toEqual({})
  expect((await ok("update_trigger", { id: t.id, action: "stage_set", to_stage_id: s2 })).trigger.action_cfg).toEqual({ stage_id: s2 })
  expect((await ok("update_trigger", { id: t.id, action: "owner_set", staff_ids: [seller] })).trigger.action_cfg).toEqual({ mode: "round_robin", users: [seller] })
  expect((await ok("update_trigger", { id: t.id, action: "notify_staff", message: "Qarang" })).trigger.action_cfg).toEqual({ to: "owner", text: "Qarang" })
})

run("what the form refuses is refused here", async () => {
  const base = { pipeline_id: pipe, stage_id: s1, name: "x", event: "stage_enter" }
  expect(await no("create_trigger", { ...base, stage_id: foreign, action: "tasks_close" })).toContain("tegishli emas")
  expect(await no("create_trigger", { ...base, stage_id: null, action: "tasks_close" })).toContain("stage_id kerak")
  expect(await no("create_trigger", { ...base, action: "task_open" })).toContain("task_text kerak")
  expect(await no("create_trigger", { ...base, action: "sms", sms_template_id: coded })).toContain("yaroqsiz")
  expect(await no("create_trigger", { ...base, action: "stage_set", to_stage_id: s1 })).toContain("Boshqa bosqich")
  expect(await no("create_trigger", { ...base, action: "stage_set", to_stage_id: foreign })).toContain("shu voronkaning")
  expect(await no("create_trigger", { ...base, action: "stage_set", to_stage_id: lost })).toContain("loss_reason kerak")
  expect(await no("create_trigger", { ...base, action: "owner_set", staff_ids: [id()] })).toContain("Xodim topilmadi")
  expect(await no("create_trigger", { ...base, event: "event_after", audience: "participants", action: "tasks_close" })).toContain("faqat SMS")
  expect(await no("create_trigger", { ...base, event: "at_datetime", event_datetime: "2020-01-01T10:00", action: "tasks_close" })).toContain("o'tib ketgan")
  const e = (await ok("create_trigger", { ...base, action: "sms" })).trigger
  expect(await no("toggle_trigger", { id: e.id, enabled: true })).toContain("SMS matnini tanlang")
  expect(await no("update_trigger", { id: e.id })).toContain("hech narsa berilmadi")
  expect(await no("toggle_trigger", { id: id(), enabled: true })).toContain("topilmadi")
})

run("only with the Sotuv module, and there is no delete tool", async () => {
  const r = await call("list_triggers", { pipeline_id: pipe }, outsider)
  expect(r).toEqual({ ok: false, error: "«Sotuv bo'limi» bo'limiga ruxsatingiz yo'q" })
  const names = toolsFor({ id: seller, name: "", role: "xodim", isAdmin: false, modules: ["sotuv-crmn"] }).map((t) => t.name).filter((n) => n.includes("trigger"))
  expect(names).toEqual(["list_triggers", "create_trigger", "update_trigger", "toggle_trigger"])
})
