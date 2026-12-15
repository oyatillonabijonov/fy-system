// CRM triggers (migration 118): the database queues runs when a bitim enters a stage; this worker hands the due
// ones out (crm_trigger_claim, SKIP LOCKED — two workers never share a run) and executes each in its own
// transaction (crm_trigger_execute re-checks, acts and closes the run together, so a run happens once).
import type { Sql } from "postgres"

export async function runTriggers(sql: Sql, limit = 20): Promise<{ executed: number }> {
  const ids = await sql<{ id: string }[]>`select crm_trigger_claim as id from crm_trigger_claim(${limit})`
  let executed = 0
  for (const { id } of ids) {
    try {
      await sql`select crm_trigger_execute(${id})`
      executed++
    } catch (e) {
      // the run stays 'running'; the claim hands it out again after its 10-minute lease (3 tries)
      console.error(`[triggers] run ${id}: ${e instanceof Error ? e.message : e}`)
    }
  }
  return { executed }
}

let running = false
export function startTriggers(sql: Sql): void {
  setInterval(() => {
    if (running) return
    running = true
    runTriggers(sql)
      .then(({ executed }) => { if (executed > 0) console.log(`[triggers] ${executed} bajarildi`) })
      .catch((e) => console.error(`[triggers] ${e instanceof Error ? e.message : e}`))
      .finally(() => { running = false })
  }, 30_000)
}
