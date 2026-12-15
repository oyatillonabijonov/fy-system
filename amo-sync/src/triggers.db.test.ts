// The CRM trigger worker against the throwaway stand (TEST_DATABASE_URL with 118); skipped without it.
import { afterAll, beforeAll, describe, expect, test } from "bun:test"
import { testSql as sql } from "./mcp/testdb"
import { runTriggers } from "./triggers"

const run = sql ? test : test.skip
const id = () => crypto.randomUUID()
const [P, A, B, C, LOST] = [id(), id(), id(), id(), id()]

async function lead(stage = A): Promise<string> {
  const l = id()
  await sql!`insert into crm_leads (id, name, pipeline_id, stage_id) values (${l}, 'w', ${P}, ${stage})`
  return l
}
const move = (l: string, stage: string) => sql!`update crm_leads set stage_id = ${stage} where id = ${l}`
const tasks = async (l: string) => (await sql!<{ n: number }[]>`select count(*)::int as n from crm_tasks where lead_id = ${l} and trigger_run_id is not null`)[0].n

beforeAll(async () => {
  if (!sql) return
  await sql`update crm_trigger_runs set status = 'cancelled' where status in ('pending', 'running')`   // nothing else of the stand's
  await sql`insert into crm_pipelines (id, name) values (${P}, 'Worker T')`
  await sql`insert into crm_stages (id, pipeline_id, name, sort_order, is_lost) values
    (${A}, ${P}, 'A', 0, false), (${B}, ${P}, 'B', 1, false), (${C}, ${P}, 'C', 2, false), (${LOST}, ${P}, 'LOST', 3, true)`
  await sql`insert into crm_triggers (pipeline_id, stage_id, name, event, action, action_cfg, enabled) values
    (${P}, ${B}, 'Qo''ng''iroq', 'stage_enter', 'task_open', '{"text":"Qo''ng''iroq qiling"}', true),
    (${P}, ${C}, 'Yutqaz', 'stage_enter', 'stage_set', ${sql.json({ stage_id: LOST })}, true),
    (${P}, ${C}, 'Vazifa', 'stage_enter', 'task_open', '{"text":"x","kind":"other"}', true)`
})
afterAll(async () => {
  if (!sql) return
  await sql`delete from crm_leads where pipeline_id = ${P}`
  await sql`delete from crm_triggers where pipeline_id = ${P}`
  await sql`delete from crm_stages where pipeline_id = ${P}`
  await sql`delete from crm_pipelines where id = ${P}`
})

describe("runTriggers on a real database", () => {
  run("due run executes once", async () => {
    const l = await lead()
    await move(l, B)
    await runTriggers(sql!)
    expect(await tasks(l)).toBe(1)
    await runTriggers(sql!)
    expect(await tasks(l)).toBe(1)
  })

  run("two concurrent ticks: a claim never waits for or shares another's runs", async () => {
    const ls = [await lead(), await lead(), await lead()]
    for (const l of ls) await move(l, B)
    const a = await sql!.reserve()   // worker 1, its claim not committed yet
    try {
      await a`begin`
      const mine = await a<{ id: string }[]>`select crm_trigger_claim as id from crm_trigger_claim(20)`
      expect(mine.length).toBe(3)
      const late = new Promise<"blocked">((r) => setTimeout(() => r("blocked"), 2000))
      const other = await Promise.race([sql!`select crm_trigger_claim as id from crm_trigger_claim(20)`, late])   // worker 2
      expect(other === "blocked" ? other : other.length).toBe(0)
      await a`rollback`
    } finally { a.release() }
    await runTriggers(sql!)
    for (const l of ls) expect(await tasks(l)).toBe(1)
  })

  run("a seller's move in flight wins over a run already handed out", async () => {
    const l = await lead()
    await move(l, B)
    const [run] = await sql!<{ id: string }[]>`select crm_trigger_claim as id from crm_trigger_claim(20)`
    const seller = await sql!.reserve()
    try {
      await seller`begin`
      await seller`update crm_leads set stage_id = ${A} where id = ${l}`   // not committed yet
      // .then() sends it now (postgres.js queries are lazy); it must reach the lead before the seller commits
      const exec = sql!<{ r: { status: string; reason: string } }[]>`select crm_trigger_execute(${run.id}) as r`.then((rows) => rows)
      await new Promise((r) => setTimeout(r, 300))
      await seller`commit`
      const [{ r }] = await exec
      expect(r).toEqual({ status: "skipped", reason: "Bitim bosqichdan chiqqan", result: null } as never)
    } finally { seller.release() }
    const open = await sql!<{ n: number }[]>`select count(*)::int as n from crm_tasks where lead_id = ${l} and not is_done`
    expect(open[0].n).toBe(0)
  })

  run("a failing run doesn't stop others", async () => {
    const l = await lead()
    await move(l, C)   // stage_set to a lost stage without a reason fails; the task still opens
    await runTriggers(sql!)
    const st = await sql!<{ action: string; status: string }[]>`
      select t.action, r.status from crm_trigger_runs r join crm_triggers t on t.id = r.trigger_id where r.lead_id = ${l} order by t.action`
    expect([...st]).toEqual([{ action: "stage_set", status: "failed" }, { action: "task_open", status: "done" }])
  })
})
