// The tick on the throwaway stand (TEST_DATABASE_URL with 122): overdue tasks are found, the owner is messaged.
import { afterAll, beforeAll, expect, test } from "bun:test"
import { staff, testSql as sql } from "./mcp/testdb"
import { runTriggers, staffText } from "./triggers"

const run = sql ? test : test.skip
const P = crypto.randomUUID(), A = crypto.randomUUID(), L = crypto.randomUUID(), T = crypto.randomUUID()
const dry = { dryRun: true, testPhones: [] as string[] }

beforeAll(async () => {
  if (!sql) return
  await sql`update crm_trigger_runs set status = 'cancelled' where status in ('pending', 'running')`
  const owner = await staff(sql, { modules: ["sotuv-crmn"] })
  await sql`update profiles set telegram_chat_id = 777001 where id = ${owner}`
  await sql`insert into crm_pipelines (id, name) values (${P}, 'Staff <T>')`
  await sql`insert into crm_stages (id, pipeline_id, name, sort_order) values (${A}, ${P}, 'A', 0)`
  await sql`insert into crm_leads (id, name, pipeline_id, stage_id, responsible_user_id) values (${L}, 'Aziz & Co', ${P}, ${A}, ${owner})`
  await sql`insert into crm_triggers (id, pipeline_id, name, event, action, action_cfg, enabled, enabled_at) values
    (${T}, ${P}, 'Muddat', 'task_overdue', 'notify_staff', ${sql.json({ to: "owner", text: "Vazifa muddati o'tdi" })}, true, now() - interval '1 day')`
  await sql`update crm_pipelines set triggers_on_at = now() - interval '1 day' where id = ${P}`
})
afterAll(async () => {
  if (!sql) return
  await sql`delete from crm_leads where pipeline_id = ${P}`
  await sql`delete from crm_triggers where pipeline_id = ${P}`
  await sql`delete from crm_stages where pipeline_id = ${P}`
  await sql`delete from crm_pipelines where id = ${P}`
})
const task = () => sql!`insert into crm_tasks (lead_id, kind, text, due_date) values (${L}, 'call', 'x', now() - interval '1 minute')`
const last = async () => (await sql!<{ status: string; reason: string | null }[]>`select status, reason from crm_trigger_runs where trigger_id = ${T} order by id desc limit 1`)[0]

run("an overdue task is found by the tick and its owner is messaged once", async () => {
  await task()
  const sent: [string, string][] = []
  const send = async (chat: string, text: string) => { sent.push([chat, text]) }
  await runTriggers(sql!, 20, dry, send)
  await runTriggers(sql!, 20, dry, send)
  expect(sent).toHaveLength(1)
  expect(sent[0]![0]).toBe("777001")
  expect(sent[0]![1]).toContain(`<a href="https://app.fikryetakchilari.uz/sotuv/bitim/${L}">`)
  expect((await last())!.status).toBe("done")
  expect((await sql!<{ has: boolean }[]>`select bool_or(result ? 'chats') as has from crm_trigger_runs where trigger_id = ${T}`)[0]!.has).toBe(false)   // no chat ids left behind
})

run("Telegram refused everyone: the run says so instead of «bajarildi»", async () => {
  await task()
  await runTriggers(sql!, 20, dry, async () => { throw new Error("Telegram 403: blocked") })
  expect(await last()).toEqual({ status: "failed", reason: "Telegram 403: blocked" })
})

test("the message: names are escaped, the bitim is a link", () => {
  expect(staffText({ text: "To'lov <tushdi>", lead: "Aziz & Co", stage: "To'lov", pipeline: "BN13", lead_id: "x" }))
    .toBe("⚡ <b>To'lov &lt;tushdi&gt;</b>\n\n👤 Aziz &amp; Co\nBN13 · To'lov\n\n<a href=\"https://app.fikryetakchilari.uz/sotuv/bitim/x\">Bitimni ochish</a>")
})
