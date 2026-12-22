import { afterAll, beforeAll, expect, test } from "bun:test"
import { makeAsUser } from "./db"
import { handleMcp } from "./server"
import { openConnection } from "./store"
import { staff, testSql } from "./testdb"
import { callTool } from "./tools"

const asUser = makeAsUser(process.env.TEST_DATABASE_URL ?? "postgres://unused")
const created: string[] = []
const id = () => crypto.randomUUID()
const [pipeSrc, pipeDst, pipeAuto] = [id(), id(), id()]
const [stSrcOpen, stSrcWon, stDstFirst, stDstSecond, stDstLost, stAutoOpen] = [id(), id(), id(), id(), id(), id()]
const [c1, c2, c3] = [id(), id(), id()]
const [l1, l2, l3, lNoClient, lExisting] = [id(), id(), id(), id(), id()]

let admin = "", sellerA = "", sellerB = "", regular = "", inactive = ""

beforeAll(async () => {
  if (!testSql) return
  admin = await staff(testSql, { role: "admin" }); created.push(admin)
  sellerA = await staff(testSql, { modules: ["sotuv-crmn", "dashboard"], department: "sotuv", seesAll: true }); created.push(sellerA)
  sellerB = await staff(testSql, { modules: ["sotuv-crmn"], department: "sotuv", seesAll: true }); created.push(sellerB)
  regular = await staff(testSql, { modules: ["tadbirlar"] }); created.push(regular)
  inactive = await staff(testSql, { active: false, department: "sotuv" }); created.push(inactive)

  await testSql`insert into public.crm_pipelines (id, name, sort_order, auto_assign) values
    (${pipeSrc}, 'Copy Src', 100, false),
    (${pipeDst}, 'Copy Dst', 101, false),
    (${pipeAuto}, 'Auto Pipe', 102, true)`

  await testSql`insert into public.crm_stages (id, pipeline_id, name, sort_order, is_won, is_lost) values
    (${stSrcOpen}, ${pipeSrc}, 'Yangi', 0, false, false),
    (${stSrcWon}, ${pipeSrc}, 'Yutildi', 1, true, false),
    (${stDstFirst}, ${pipeDst}, 'Birinchi', 0, false, false),
    (${stDstSecond}, ${pipeDst}, 'Ikkinchi', 1, false, false),
    (${stDstLost}, ${pipeDst}, 'Yutqazildi', 2, false, true),
    (${stAutoOpen}, ${pipeAuto}, 'Yangi', 0, false, false)`

  await testSql`insert into public.clients (id, full_name, phone) values
    (${c1}, 'Ali Copy', '+998901141001'),
    (${c2}, 'Vali Copy', '+998901141002'),
    (${c3}, 'Gani Copy', '+998901141003')`

  await testSql`insert into public.crm_leads (id, pipeline_id, stage_id, client_id, name, price, source, responsible_user_id, fields, attribution, lead_score, qualified, capi) values
    (${l1}, ${pipeSrc}, ${stSrcWon}, ${c1}, 'Ali Bitim', 3000000, 'sayt', ${sellerA},
      '[{"k":"Lavozim","v":"Asoschi"}]'::jsonb, '{"utm_source":"ig","utm_campaign":"cmp"}'::jsonb, 6, true, '{"event_id":"ev-copy-1"}'::jsonb),
    (${l2}, ${pipeSrc}, ${stSrcOpen}, ${c2}, 'Vali Bitim', 500000, 'tilda', null,
      '[{"k":"Kompaniya","v":"Beta"}]'::jsonb, '{"utm_source":"tg"}'::jsonb, 3, false, null),
    (${l3}, ${pipeSrc}, ${stSrcOpen}, ${c3}, 'Gani Src', 100000, 'manual', ${sellerA}, '[]'::jsonb, '{}'::jsonb, null, null, null),
    (${lNoClient}, ${pipeSrc}, ${stSrcOpen}, null, 'Mijozsiz', 0, 'manual', ${sellerA}, '[]'::jsonb, '{}'::jsonb, null, null, null),
    (${lExisting}, ${pipeDst}, ${stDstFirst}, ${c3}, 'Gani Already Open', 200000, 'manual', ${sellerB}, '[]'::jsonb, '{}'::jsonb, null, null, null)`

  await testSql`insert into public.crm_notes (lead_id, kind, text, created_by) values (${l1}, 'note', 'asl izoh', ${sellerA})`
})

afterAll(async () => {
  await asUser.end()
  if (!testSql) return
  await testSql`delete from public.crm_calls where phone like '+998901141%'`
  await testSql`delete from public.crm_leads where pipeline_id in (${pipeSrc}, ${pipeDst}, ${pipeAuto})`
  await testSql`delete from public.crm_pipelines where id in (${pipeSrc}, ${pipeDst}, ${pipeAuto})`
  await testSql`delete from public.clients where id in (${c1}, ${c2}, ${c3}) or phone like '+998901141%'`
  if (created.length) {
    await testSql`delete from public.mcp_calls where user_id in ${testSql(created)}`
    await testSql`delete from public.profiles where id in ${testSql(created)}`
    await testSql`delete from auth.users where id in ${testSql(created)}`
  }
})

const call = <D = unknown>(uid: string, name: string, args: object) => callTool(asUser, uid, name, args) as Promise<{ ok: true; data: D } | { ok: false; error: string }>

test.skipIf(!testSql)("copy_leads: copies leads cleanly, skips duplicates/missing/no-client, leaves originals untouched, logs caller", async () => {
  const missingId = crypto.randomUUID()
  // User without sotuv-crmn is refused
  const denied = await call(regular, "copy_leads", { lead_ids: [l1], to_pipeline_id: pipeDst })
  expect(denied).toEqual({ ok: false, error: "«Sotuv bo'limi» bo'limiga ruxsatingiz yo'q" })

  // Seller copies l1, l2, l3 (already open in pipeDst), lNoClient, missingId, and duplicate l1
  const r = await call<{
    to_pipeline_id: string
    to_stage_id: string
    created_count: number
    skipped_count: number
    created: { source_lead_id: string; lead_id: string; client_id: string; client_name: string; responsible_user_id: string | null }[]
    skipped: { lead_id: string; reason: string; existing_lead_id?: string }[]
  }>(sellerB, "copy_leads", {
    lead_ids: [l1, l2, l3, lNoClient, missingId, l1],
    to_pipeline_id: pipeDst,
    note: "Qayta taklif",
  })
  expect(r.ok).toBe(true)
  if (!r.ok) return

  expect(r.data.to_pipeline_id).toBe(pipeDst)
  expect(r.data.to_stage_id).toBe(stDstFirst)
  expect(r.data.created_count).toBe(2)
  expect(r.data.skipped_count).toBe(4)
  expect(r.data.created.map((x) => x.source_lead_id)).toEqual([l1, l2])
  expect(r.data.created[0]!.responsible_user_id).toBe(sellerA)
  expect(r.data.created[1]!.responsible_user_id).toBeNull()

  expect(r.data.skipped).toEqual([
    expect.objectContaining({ lead_id: l3, existing_lead_id: lExisting, reason: "Mijozda bu voronkada ochiq bitim bor" }),
    { lead_id: lNoClient, reason: "Mijoz biriktirilmagan" },
    { lead_id: missingId, reason: "Bitim topilmadi" },
    { lead_id: l1, reason: "Takroriy lead_id" },
  ])

  const newL1Id = r.data.created[0]!.lead_id
  const [newL1] = await testSql!`select *, price::int as price_int from public.crm_leads where id = ${newL1Id}`
  expect(newL1).toMatchObject({
    pipeline_id: pipeDst, stage_id: stDstFirst, client_id: c1, name: "Ali Bitim",
    price_int: 0, source: "sayt", responsible_user_id: sellerA, created_by: sellerB,
    lead_score: 6, qualified: true, capi: null, is_won: false, is_lost: false,
  })
  expect(newL1!.fields).toEqual([{ k: "Lavozim", v: "Asoschi" }])
  expect(newL1!.attribution).toEqual({ utm_source: "ig", utm_campaign: "cmp" })

  // Feed on copied lead: created + note, both signed by sellerB
  const newNotes = await testSql!`select kind, text, created_by from public.crm_notes where lead_id = ${newL1Id} order by created_at`
  expect(newNotes.map((n) => [n.kind, n.text, n.created_by])).toEqual([
    ["created", "Bitim yaratildi", sellerB],
    ["note", "Qayta taklif", sellerB],
  ])

  // Original l1 untouched
  const [origL1] = await testSql!`select pipeline_id, stage_id, price::int as price_int from public.crm_leads where id = ${l1}`
  expect(origL1).toMatchObject({ pipeline_id: pipeSrc, stage_id: stSrcWon, price_int: 3000000 })
  const origNotes = await testSql!`select kind, text from public.crm_notes where lead_id = ${l1} order by created_at`
  expect(origNotes.map((n) => [n.kind, n.text])).toEqual([
    ["created", "Bitim yaratildi"],
    ["note", "asl izoh"],
  ])

  // No Meta event queued for copied lead
  const capiRows = await testSql!`select 1 from public.meta_events_log where lead_id = ${newL1Id}`
  expect(capiRows).toHaveLength(0)

  // Copying with explicit stage + assignee overrides into pipeAuto
  const r2 = await call<{ created: { lead_id: string; responsible_user_id: string | null }[] }>(sellerA, "copy_leads", {
    lead_ids: [l2],
    to_pipeline_id: pipeAuto,
    to_stage_id: stAutoOpen,
    assignee_id: sellerB,
  })
  expect(r2.ok).toBe(true)
  if (r2.ok) {
    expect(r2.data.created).toHaveLength(1)
    expect(r2.data.created[0]!.responsible_user_id).toBe(sellerB)
  }

  // Second copy of l1 into pipeDst is now skipped because c1 has an open deal there
  const again = await call<{ created_count: number; skipped: { lead_id: string; existing_lead_id?: string }[] }>(sellerA, "copy_leads", {
    lead_ids: [l1],
    to_pipeline_id: pipeDst,
    to_stage_id: stDstSecond,
  })
  expect(again.ok).toBe(true)
  if (again.ok) {
    expect(again.data.created_count).toBe(0)
    expect(again.data.skipped[0]!.existing_lead_id).toBe(newL1Id)
  }
})

test.skipIf(!testSql)("copy_leads: validates stage, pipeline, assignee, list size", async () => {
  expect(await call(sellerA, "copy_leads", { lead_ids: [l1], to_pipeline_id: pipeDst, to_stage_id: stDstLost })).toEqual({ ok: false, error: "Faqat ochiq bosqichga nusxalash mumkin" })
  expect(await call(sellerA, "copy_leads", { lead_ids: [l1], to_pipeline_id: pipeDst, to_stage_id: stSrcOpen })).toEqual({ ok: false, error: "Bosqich bu voronkaga tegishli emas" })
  expect(await call(sellerA, "copy_leads", { lead_ids: [l1], to_pipeline_id: pipeDst, assignee_id: inactive })).toEqual({ ok: false, error: "Xodim topilmadi (assignee_id)" })
  expect((await call(sellerA, "copy_leads", { lead_ids: Array.from({ length: 201 }, () => l1), to_pipeline_id: pipeDst })).ok).toBe(false)
})

test.skipIf(!testSql)("set_pipeline_default_assignee: admin-only, sets/clears any active staff, and auto-assigns incoming leads", async () => {
  // Non-admin seller is refused
  const denied = await call(sellerA, "set_pipeline_default_assignee", { pipeline_id: pipeDst, staff_id: sellerB })
  expect(denied).toEqual({ ok: false, error: "Bu amalni faqat admin bajara oladi" })

  // Inactive staff refused
  const badStaff = await call(admin, "set_pipeline_default_assignee", { pipeline_id: pipeDst, staff_id: inactive })
  expect(badStaff).toEqual({ ok: false, error: "Xodim topilmadi yoki nofaol" })

  // Admin can assign any active staff member (even outside sotuv department)
  const setRes = await call<{ pipeline: { id: string; auto_assign: boolean }; default_assignee: { id: string; name: string } | null }>(admin, "set_pipeline_default_assignee", {
    pipeline_id: pipeDst, staff_id: regular,
  })
  expect(setRes.ok).toBe(true)
  if (setRes.ok) {
    expect(setRes.data.pipeline.id).toBe(pipeDst)
    expect(setRes.data.default_assignee!.id).toBe(regular)
  }
  const [pRow] = await testSql!`select default_assignee_id, updated_by from public.crm_pipelines where id = ${pipeDst}`
  expect(pRow).toMatchObject({ default_assignee_id: regular, updated_by: admin })

  // Incoming site lead to pipeDst gets default_assignee_id
  await testSql!`insert into public.crm_lead_sources (id, label, token, enabled, pipeline_id)
    values ('sayt', 'Sayt', 'tok-114', true, ${pipeDst})
    on conflict (id) do update set enabled = true, pipeline_id = excluded.pipeline_id`
  const [{ token }] = await testSql!`select token from public.crm_lead_sources where id = 'sayt'`
  const [{ r }] = await testSql!`select public.intake_lead('sayt', ${token}, 'Incoming 114', '+998901141099', null, '{}', '[]', ${pipeDst}) as r`
  const [incLead] = await testSql!`select responsible_user_id from public.crm_leads where id = ${(r as { lead_id: string }).lead_id}`
  expect(incLead!.responsible_user_id).toBe(regular)

  // Clear default_assignee_id with null
  const cleared = await call<{ default_assignee: null }>(admin, "set_pipeline_default_assignee", { pipeline_id: pipeDst, staff_id: null })
  expect(cleared.ok).toBe(true)
  if (cleared.ok) expect(cleared.data.default_assignee).toBeNull()
})

test.skipIf(!testSql)("handleMcp: tools/list includes copy_leads, update_task, and set_pipeline_default_assignee and audits calls", async () => {
  const admTok = (await openConnection(testSql!, admin, "test-client")).access_token
  const selTok = (await openConnection(testSql!, sellerA, "test-client")).access_token
  const post = (tok: string, body: unknown) => handleMcp(new Request("https://x.test/mcp", {
    method: "POST",
    headers: { "content-type": "application/json", accept: "application/json, text/event-stream", authorization: `Bearer ${tok}` },
    body: JSON.stringify(body),
  }), testSql!, asUser)

  const admList = (await (await post(admTok, { jsonrpc: "2.0", id: 1, method: "tools/list" })).json()) as { result: { tools: { name: string }[] } }
  const admNames = admList.result.tools.map((t) => t.name)
  expect(admNames).toContain("copy_leads")
  expect(admNames).toContain("update_task")
  expect(admNames).toContain("set_pipeline_default_assignee")

  const selList = (await (await post(selTok, { jsonrpc: "2.0", id: 2, method: "tools/list" })).json()) as { result: { tools: { name: string }[] } }
  const selNames = selList.result.tools.map((t) => t.name)
  expect(selNames).toContain("copy_leads")
  expect(selNames).toContain("update_task")
  expect(selNames).not.toContain("set_pipeline_default_assignee")

  const auditRes = await post(admTok, { jsonrpc: "2.0", id: 3, method: "tools/call", params: { name: "set_pipeline_default_assignee", arguments: { pipeline_id: pipeDst, staff_id: sellerA } } })
  expect((await auditRes.json() as { result: { isError?: boolean } }).result.isError).toBeFalsy()
  const logs = await testSql!`select tool, ok from public.mcp_calls where user_id = ${admin} and tool = 'set_pipeline_default_assignee'`
  expect(logs.length).toBeGreaterThanOrEqual(1)
  expect(logs.some((x) => x.ok)).toBe(true)
})
