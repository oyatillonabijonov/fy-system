// The SMS queue's selection and failure marking against the throwaway stand (TEST_DATABASE_URL with 119).
import { afterAll, beforeAll, expect, test } from "bun:test"
import { testSql as sql } from "./mcp/testdb"
import { EskizUnsure, markFailure, selectDue } from "./sms"

const run = sql ? test : test.skip
const [MANUAL, TRIG] = [crypto.randomUUID(), crypto.randomUUID()]
let manualMsg = 0, trigMsg = 0

beforeAll(async () => {
  if (!sql) return
  await sql`update sms_messages set status = 'cancelled' where status = 'queued'`   // nothing else of the stand's
  const [p] = await sql<{ id: string }[]>`insert into crm_pipelines (name) values ('SMS T') returning id`
  const [s] = await sql<{ id: string }[]>`insert into crm_stages (pipeline_id, name, sort_order) values (${p.id}, 'S', 0) returning id`
  const [l] = await sql<{ id: string }[]>`insert into crm_leads (name, pipeline_id, stage_id) values ('x', ${p.id}, ${s.id}) returning id`
  const [t] = await sql<{ id: string }[]>`insert into crm_triggers (pipeline_id, stage_id, name, event, action) values (${p.id}, ${s.id}, 'x', 'stage_enter', 'sms') returning id`
  const [r] = await sql<{ id: string }[]>`insert into crm_trigger_runs (trigger_id, lead_id, event_key, due_at, status) values (${t.id}, ${l.id}, ${"k" + TRIG}, now(), 'done') returning id`
  await sql`insert into sms_campaigns (id, kind, text) values (${MANUAL}, 'reminder', 'qo''lda')`
  await sql`insert into sms_campaigns (id, kind, text, any_hour, trigger_run_id) values (${TRIG}, 'reminder', 'trigger', true, ${r.id})`
  ;[{ id: manualMsg }] = await sql<{ id: number }[]>`insert into sms_messages (campaign_id, phone, text) values (${MANUAL}, '+998900000001', 'qo''lda') returning id`
  ;[{ id: trigMsg }] = await sql<{ id: number }[]>`insert into sms_messages (campaign_id, phone, text) values (${TRIG}, '+998900000002', 'trigger') returning id`
})
afterAll(async () => {
  if (!sql) return
  await sql`delete from sms_campaigns where id in (${MANUAL}, ${TRIG})`
  await sql`delete from crm_leads where pipeline_id in (select id from crm_pipelines where name = 'SMS T')`
  await sql`delete from crm_triggers where pipeline_id in (select id from crm_pipelines where name = 'SMS T')`
  await sql`delete from crm_stages where pipeline_id in (select id from crm_pipelines where name = 'SMS T')`
  await sql`delete from crm_pipelines where name = 'SMS T'`
})

run("outside 9–21 only trigger (any-hour) messages are due; inside, both", async () => {
  expect((await selectDue(sql!, true)).map((m) => m.id)).toEqual([trigMsg])
  expect((await selectDue(sql!, false)).map((m) => m.id).sort()).toEqual([manualMsg, trigMsg].sort())
})

run("an unsure Eskiz call on a trigger message is 'check' (never resent); a manual one retries", async () => {
  await markFailure(sql!, manualMsg, new EskizUnsure("fetch failed"))
  await markFailure(sql!, trigMsg, new Error("Eskiz 400: bad"))
  const rows = await sql!<{ id: number; status: string; attempts: number }[]>`select id, status, attempts from sms_messages where id in (${manualMsg}, ${trigMsg}) order by id`
  expect([...rows]).toEqual([{ id: manualMsg, status: "queued", attempts: 1 }, { id: trigMsg, status: "queued", attempts: 1 }])
  await markFailure(sql!, trigMsg, new EskizUnsure("fetch failed"))
  const [t] = await sql!<{ status: string }[]>`select status from sms_messages where id = ${trigMsg}`
  expect(t.status).toBe("check")
  expect((await selectDue(sql!, false)).map((m) => m.id)).toEqual([manualMsg])
})

// PP-265 (2026): Eskiz refuses what it takes for advertising between 18:00 and 09:00 — wait for the morning, don't burn the tries
run("an SMS refused for the hour waits for 09:05 Tashkent with its tries kept", async () => {
  const before = await sql!<{ attempts: number }[]>`select attempts from sms_messages where id = ${manualMsg}`
  for (let i = 0; i < 4; i++) await markFailure(sql!, manualMsg, new Error("Eskiz 400: Рекламные SMS можно отправлять только с 09:00 до 18:00 по ташкентскому времени (ПП-265 от 15.07.2026)."))
  const [m] = await sql!<{ status: string; attempts: number; at: string; ahead: boolean }[]>`
    select m.status, m.attempts, to_char(c.send_at at time zone 'Asia/Tashkent', 'HH24:MI') as at,
           c.send_at > now() and c.send_at <= now() + interval '24 hours 5 minutes' as ahead
    from sms_messages m join sms_campaigns c on c.id = m.campaign_id where m.id = ${manualMsg}`
  expect(m).toEqual({ status: "queued", attempts: before[0].attempts, at: "09:05", ahead: true })
  expect((await selectDue(sql!, false)).map((x) => x.id)).not.toContain(manualMsg)
})
