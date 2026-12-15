// CRM triggers (migration 118): the database queues runs when a bitim enters a stage; this worker hands the due
// ones out (crm_trigger_claim, SKIP LOCKED — two workers never share a run) and executes each in its own
// transaction (crm_trigger_execute re-checks, acts and closes the run together, so a run happens once).
// SMS (119): dry run unless TRIGGER_SMS_DRY_RUN=off; numbers in TRIGGER_SMS_TEST_PHONES get real SMS even then.
import type { Sql } from "postgres"

export type SmsSettings = { dryRun: boolean; testPhones: string[] }

export function smsSettings(env: Record<string, string | undefined>): SmsSettings {
  const dryRun = !["off", "false", "0"].includes((env.TRIGGER_SMS_DRY_RUN ?? "").trim().toLowerCase())
  const testPhones = (env.TRIGGER_SMS_TEST_PHONES ?? "").split(",").flatMap((p) => {
    const d = p.replace(/\D/g, "")
    return d.length === 9 ? [`+998${d}`] : d.length === 12 && d.startsWith("998") ? [`+${d}`] : []
  })
  return { dryRun, testPhones }
}

export async function runTriggers(sql: Sql, limit = 20, sms: SmsSettings = smsSettings(process.env)): Promise<{ executed: number }> {
  const ids = await sql<{ id: string }[]>`select crm_trigger_claim as id from crm_trigger_claim(${limit})`
  let executed = 0
  for (const { id } of ids) {
    try {
      await sql`select crm_trigger_execute(${id}, ${sms.dryRun}, ${sms.testPhones}::text[])`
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
  const s = smsSettings(process.env)
  if (s.dryRun) console.log(`[triggers] SMS sinov rejimi (haqiqiy SMS faqat ${s.testPhones.length} ta sinov raqamiga)`)
  setInterval(() => {
    if (running) return
    running = true
    runTriggers(sql)
      .then(({ executed }) => { if (executed > 0) console.log(`[triggers] ${executed} bajarildi`) })
      .catch((e) => console.error(`[triggers] ${e instanceof Error ? e.message : e}`))
      .finally(() => { running = false })
  }, 30_000)
}
