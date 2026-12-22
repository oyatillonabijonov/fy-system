// 126 through the worker: the connector's tools and the endpoints that use the owner's login show a seller only their own
// bitimlar (TEST_DATABASE_URL stand only)
import { afterAll, beforeAll, expect, test } from "bun:test"
import { staff, testSql as sql } from "./mcp/testdb"
import { makeAsUser } from "./mcp/db"
import { callTool } from "./mcp/tools"
import { canRead } from "./pbx"

const pipe = crypto.randomUUID(), stage = crypto.randomUUID(), cA = crypto.randomUUID(), cB = crypto.randomUUID(), lA = crypto.randomUUID(), lB = crypto.randomUUID()
const call = `own-${crypto.randomUUID()}`
let a = "", b = "", head = ""

beforeAll(async () => {
  if (!sql) return
  a = await staff(sql, { role: "manager", modules: ["sotuv-crmn", "dashboard"], department: "sotuv" })
  b = await staff(sql, { role: "manager", modules: ["sotuv-crmn", "dashboard"], department: "sotuv" })
  head = await staff(sql, { role: "manager", modules: ["sotuv-crmn", "dashboard"], department: "sotuv", seesAll: true })
  await sql`insert into crm_pipelines (id, name) values (${pipe}, 'Own 126')`
  await sql`insert into crm_stages (id, pipeline_id, name, sort_order) values (${stage}, ${pipe}, 'Yangi', 0)`
  await sql`insert into clients (id, full_name, phone, source) values (${cA}, 'A lid', '+998901267001', 'sotuv'), (${cB}, 'B lid', '+998901267002', 'sotuv')`
  await sql`insert into crm_leads (id, name, pipeline_id, stage_id, client_id, responsible_user_id) values (${lA}, 'A bitim', ${pipe}, ${stage}, ${cA}, ${a}), (${lB}, 'B bitim', ${pipe}, ${stage}, ${cB}, ${b})`
  await sql`insert into crm_calls (uuid, direction, phone, started_at, lead_id, client_id, staff_id) values (${call}, 'out', '+998901267002', now(), ${lB}, ${cB}, ${b})`
})
afterAll(async () => {
  if (!sql) return
  await sql`delete from crm_calls where uuid = ${call}`
  await sql`delete from crm_leads where pipeline_id = ${pipe}`
  await sql`delete from crm_pipelines where id = ${pipe}`
  await sql`delete from clients where id in ${sql([cA, cB])}`
  await sql`delete from auth.users where id in ${sql([a, b, head])}`
})

test.skipIf(!sql)("the connector: leads_list and sales_stats", async () => {
  const asUser = makeAsUser(process.env.TEST_DATABASE_URL!)
  const from = new Date(Date.now() - 864e5).toISOString().slice(0, 10), to = new Date(Date.now() + 864e5).toISOString().slice(0, 10)
  const names = async (uid: string) => {
    const r = await callTool(asUser, uid, "leads_list", { from, to, pipeline_id: pipe })
    if (!r.ok) throw new Error(r.error)
    return (r.data as { leads: { name: string }[] }).leads.map((l) => l.name).sort()
  }
  expect(await names(a)).toEqual(["A bitim"])
  expect(await names(b)).toEqual(["B bitim"])
  expect(await names(head)).toEqual(["A bitim", "B bitim"])
  await asUser.end()
})

test.skipIf(!sql)("canRead: recordings and Telegram ask the caller's own access", async () => {
  expect(await canRead(sql!, a, "crm_leads", lA)).toBe(true)
  expect(await canRead(sql!, a, "crm_leads", lB)).toBe(false)
  expect(await canRead(sql!, a, "clients", cB)).toBe(false)
  expect(await canRead(sql!, a, "crm_calls", call)).toBe(false)
  expect(await canRead(sql!, b, "crm_calls", call)).toBe(true)
  expect(await canRead(sql!, head, "crm_calls", call)).toBe(true)
})
