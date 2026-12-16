// The SMS queue against the throwaway stand (TEST_DATABASE_URL with 124): who goes at which hour, and failure marking.
// Eskiz is a stub here — nothing leaves the machine.
import { afterAll, afterEach, beforeAll, beforeEach, expect, test } from "bun:test"
import { testSql as sql } from "./mcp/testdb"
import { drain, EskizUnsure, markFailure, selectDue } from "./sms"

const run = sql ? test : test.skip
process.env.JWT_SECRET ||= "test"   // signs the callback address
const [AD, PAY, TRIG] = [crypto.randomUUID(), crypto.randomUUID(), crypto.randomUUID()]
let ad = 0, pay = 0, trig = 0, lead = "", other = ""

const real = globalThis.fetch
let sent: string[] = [], texts: string[] = []
let refuse = ""
beforeEach(() => {
  sent = []; texts = []; refuse = ""
  globalThis.fetch = (async (url: string | URL | Request, init?: RequestInit) => {
    if (String(url).endsWith("/auth/login")) return Response.json({ data: { token: "t" } })
    if (refuse) return Response.json({ message: refuse }, { status: 400 })
    sent.push(String((init!.body as FormData).get("mobile_phone")))
    texts.push(String((init!.body as FormData).get("message")))
    return Response.json({ id: `e${sent.length}` })
  }) as unknown as typeof fetch
})
afterEach(() => { globalThis.fetch = real })

/** "HH:MM" Tashkent on a day after tomorrow (0) or later */
const at = (time: string, day = 0) => `${new Date(Date.now() + (2 + day) * 86_400_000 + 5 * 3_600_000).toISOString().slice(0, 10)}T${time}:00+05:00`
/** Everything queued again, the two sends made at `time`, the trigger's SMS held from the evening before */
async function reset(time: string): Promise<void> {
  await sql!`update sms_messages set status = 'queued', attempts = 0, sent_at = null, error = null where id in (${ad}, ${pay}, ${trig})`
  await sql!`update sms_campaigns set created_at = ${at(time)}::timestamptz, send_at = ${at(time)}::timestamptz where id in (${AD}, ${PAY})`
  await sql!`update sms_campaigns set created_at = ${at("20:00", -1)}::timestamptz, send_at = ${at("20:00", -1)}::timestamptz where id = ${TRIG}`
}
const AD_PHONE = "998900000001", PAY_PHONE = "998900000002", TRIG_PHONE = "998900000003"

beforeAll(async () => {
  if (!sql) return
  await sql`update sms_messages set status = 'cancelled' where status = 'queued'`   // nothing else of the stand's
  const [p] = await sql<{ id: string }[]>`insert into crm_pipelines (name) values ('SMS T') returning id`
  const [s] = await sql<{ id: string }[]>`insert into crm_stages (pipeline_id, name, sort_order) values (${p.id}, 'S', 0) returning id`
  ;[{ id: other }] = await sql<{ id: string }[]>`insert into crm_stages (pipeline_id, name, sort_order) values (${p.id}, 'S2', 1) returning id`
  const [l] = await sql<{ id: string }[]>`insert into crm_leads (name, pipeline_id, stage_id) values ('x', ${p.id}, ${s.id}) returning id`
  lead = l.id
  const [t] = await sql<{ id: string }[]>`insert into crm_triggers (pipeline_id, stage_id, name, event, action, enabled) values (${p.id}, ${s.id}, 'x', 'stage_enter', 'sms', true) returning id`
  const [r] = await sql<{ id: string }[]>`insert into crm_trigger_runs (trigger_id, lead_id, entry_id, event_key, due_at, status)
    values (${t.id}, ${l.id}, (select max(id) from crm_lead_stage_entries where lead_id = ${l.id}), ${"k" + TRIG}, now(), 'done') returning id`
  await sql`insert into sms_campaigns (id, kind, text) values (${AD}, 'promo', 'reklama')`
  await sql`insert into sms_campaigns (id, kind, text) values (${PAY}, 'reminder', 'to''lov')`
  await sql`insert into sms_campaigns (id, kind, text, any_hour, trigger_run_id) values (${TRIG}, 'promo', 'trigger', true, ${r.id})`
  ;[{ id: ad }] = await sql<{ id: number }[]>`insert into sms_messages (campaign_id, phone, text) values (${AD}, ${"+" + AD_PHONE}, 'reklama') returning id`
  ;[{ id: pay }] = await sql<{ id: number }[]>`insert into sms_messages (campaign_id, phone, text) values (${PAY}, ${"+" + PAY_PHONE}, 'to''lov') returning id`
  ;[{ id: trig }] = await sql<{ id: number }[]>`insert into sms_messages (campaign_id, phone, text) values (${TRIG}, ${"+" + TRIG_PHONE}, 'trigger') returning id`
})
afterAll(async () => {
  if (!sql) return
  await sql`delete from sms_campaigns where id in (${AD}, ${PAY}, ${TRIG})`
  await sql`delete from crm_leads where pipeline_id in (select id from crm_pipelines where name = 'SMS T')`
  await sql`delete from crm_triggers where pipeline_id in (select id from crm_pipelines where name = 'SMS T')`
  await sql`delete from crm_stages where pipeline_id in (select id from crm_pipelines where name = 'SMS T')`
  await sql`delete from crm_pipelines where name = 'SMS T'`
})

for (const [time, ads] of [["08:59", false], ["09:00", true], ["17:59", true], ["18:00", false], ["20:00", false]] as const) {
  run(`${time}: the payment text goes${ads ? ", advertising too" : "; advertising waits for 09:00"}`, async () => {
    await reset(time)
    await drain(sql!, at(time))
    expect(sent).toEqual(ads ? [PAY_PHONE, AD_PHONE, TRIG_PHONE] : [PAY_PHONE])
    if (ads) return
    sent = []
    await drain(sql!, at("09:00", time < "09:00" ? 0 : 1))
    expect(sent).toEqual([AD_PHONE, TRIG_PHONE])
  })
}

run("the client paid more while the SMS waited: the new sum goes out, not the one it was queued with", async () => {
  await reset("09:00")
  const [ev] = await sql!<{ id: string }[]>`insert into events (name, date) values ('SMS T', now() + interval '60 days') returning id`
  const [cl] = await sql!<{ id: string }[]>`insert into clients (full_name, phone) values ('Ali', ${"+" + TRIG_PHONE}) returning id`
  const [tp] = await sql!<{ id: string }[]>`insert into sms_templates (title, text, pattern, status, kind) values ('s', 'Summa {tolangan_summa}', 'Summa %w{1,10}', 'approved', 'promo') returning id`
  await sql!`insert into event_participants (event_id, contact_id, full_name, price, paid) values (${ev.id}, ${cl.id}, 'Ali', 3000000, 1500000)`
  await sql!`update crm_pipelines set event_id = ${ev.id} where name = 'SMS T'`
  await sql!`update crm_leads set client_id = ${cl.id} where id = ${lead}`
  await sql!`update sms_campaigns set template_id = ${tp.id} where id = ${TRIG}`
  await sql!`update sms_messages set client_id = ${cl.id}, text = 'Summa 500 000' where id = ${trig}`
  try {
    await drain(sql!, at("09:00"))
    expect(texts).toContain("Summa 1 500 000")
    expect(texts).not.toContain("Summa 500 000")
  } finally {
    await sql!`update crm_leads set client_id = null where id = ${lead}`
    await sql!`delete from events where id = ${ev.id}`
    await sql!`delete from sms_templates where id = ${tp.id}`
    await sql!`delete from clients where id = ${cl.id}`
  }
})

run("the bitim left the stage overnight: its SMS doesn't go in the morning, the others do", async () => {
  await reset("09:00")
  await sql!`update crm_leads set stage_id = ${other} where id = ${lead}`
  await drain(sql!, at("09:00"))
  expect(sent).toEqual([PAY_PHONE, AD_PHONE])
  const [m] = await sql!<{ status: string; error: string }[]>`select status, error from sms_messages where id = ${trig}`
  expect(m).toEqual({ status: "cancelled", error: "Bitim bosqichdan chiqqan" })
})

run("an unsure Eskiz call on a trigger message is 'check' (never resent); a manual one retries", async () => {
  await reset("09:00")
  await markFailure(sql!, ad, new EskizUnsure("fetch failed"))
  await markFailure(sql!, trig, new Error("Eskiz 400: bad"))
  const rows = await sql!<{ id: number; status: string; attempts: number }[]>`select id, status, attempts from sms_messages where id in (${ad}, ${trig}) order by id`
  expect([...rows]).toEqual([{ id: ad, status: "queued", attempts: 1 }, { id: trig, status: "queued", attempts: 1 }])
  await markFailure(sql!, trig, new EskizUnsure("fetch failed"))
  expect((await selectDue(sql!, at("09:00"))).map((m) => m.id)).toEqual([pay, ad])
})

// PP-265 (2026): Eskiz refuses what IT takes for advertising at night, even a text we call a reminder — don't burn the tries
run("a reminder Eskiz refused for the hour waits for 09:05 Tashkent with its tries kept", async () => {
  await reset("20:00")
  await sql!`update sms_campaigns set send_at = now() where id = ${PAY}`
  refuse = "Рекламные SMS можно отправлять только с 09:00 до 18:00 по ташкентскому времени (ПП-265 от 15.07.2026)."
  await drain(sql!)
  const [m] = await sql!<{ status: string; attempts: number; at: string; ahead: boolean }[]>`
    select m.status, m.attempts, to_char(c.send_at at time zone 'Asia/Tashkent', 'HH24:MI') as at,
           c.send_at > now() and c.send_at <= now() + interval '24 hours 5 minutes' as ahead
    from sms_messages m join sms_campaigns c on c.id = m.campaign_id where m.id = ${pay}`
  expect(m).toEqual({ status: "queued", attempts: 0, at: "09:05", ahead: true })
})
