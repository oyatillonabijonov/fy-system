// The alert pass against the throwaway stand (TEST_DATABASE_URL); skipped without it.
// Bug of 2026-12-21: one refused request was reported again every 30 minutes, because the "seen" marker
// lost its microseconds on the way back into the query and the row stayed newer than it.
import { afterAll, beforeEach, describe, expect, test } from "bun:test"
import { testSql as sql } from "./mcp/testdb"
import { tick } from "./intakeAlert"

const run = sql ? test : test.skip
const SRC = "alert-db-test"
let sent: string[] = []
const send = async (t: string) => { sent.push(t) }
const fail = (error = "name va phone majburiy") =>
  sql!`insert into webhook_logs (source, raw_body, processed, error) values (${SRC}, ${sql!.json({ name: " " })}, false, ${error})`
// as if 30 minutes have passed since the last message
const later = () => sql!`delete from amo_sync_state where key = 'intake_alert_sent'`

beforeEach(async () => {
  if (!sql) return
  sent = []
  await sql`delete from webhook_logs where source = ${SRC}`
  await sql`insert into amo_sync_state (key, value) values ('intake_alert_seen', ${new Date().toISOString()})
            on conflict (key) do update set value = excluded.value`
  await later()
})
afterAll(async () => {
  if (!sql) return
  await sql`delete from webhook_logs where source = ${SRC}`
  await sql`delete from amo_sync_state where key in ('intake_alert_seen', 'intake_alert_sent')`
})

describe("intake alert pass", () => {
  run("one refused request is reported once, not again 30 and 60 minutes later", async () => {
    await fail()
    await tick(sql!, send)
    expect(sent).toHaveLength(1)
    expect(sent[0]).toContain("1 ta so'rov")
    await later(); await tick(sql!, send)
    await later(); await tick(sql!, send)
    expect(sent).toHaveLength(1)
  })

  run("a new refused request after that is reported on its own", async () => {
    await fail()
    await tick(sql!, send)
    await later()
    await fail("unknown source or token")
    await tick(sql!, send)
    expect(sent).toHaveLength(2)
    expect(sent[1]).toContain("1 ta so'rov")
    expect(sent[1]).toContain("unknown source or token")
  })

  run("within 30 minutes of a message nothing is sent, and the request waits for the next one", async () => {
    await fail()
    await tick(sql!, send)
    await fail()
    await tick(sql!, send)
    expect(sent).toHaveLength(1)
    await later(); await tick(sql!, send)
    expect(sent).toHaveLength(2)
    expect(sent[1]).toContain("1 ta so'rov")
  })
})
