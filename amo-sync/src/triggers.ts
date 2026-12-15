// CRM triggers (migration 118): the database queues runs when a bitim enters a stage; this worker hands the due
// ones out (crm_trigger_claim, SKIP LOCKED — two workers never share a run) and executes each in its own
// transaction (crm_trigger_execute re-checks, acts and closes the run together, so a run happens once).
// SMS (119): dry run unless TRIGGER_SMS_DRY_RUN=off; numbers in TRIGGER_SMS_TEST_PHONES get real SMS even then.
import type { Sql } from "postgres"
import { verifyJwt } from "./pbx"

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

// ─── "Sinov SMS" (the trigger form): the approved text to a colleague's own phone ───

const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Methods": "POST, OPTIONS", "Access-Control-Allow-Headers": "Authorization, Content-Type" }
type TestSms = { template_id?: string; staff_id?: string }
type Answer = { status: number; body: Record<string, unknown> }

export async function sendTestSms(sql: Sql, uid: string, b: TestSms, sms: SmsSettings = smsSettings(process.env)): Promise<Answer> {
  const no = (status: number, error: string): Answer => ({ status, body: { error } })
  const [me] = await sql<{ ok: boolean }[]>`select public.has_permission(${uid}, 'sotuv-crmn') as ok`
  if (!me?.ok) return no(403, "Ruxsat yo'q")
  const [t] = await sql<{ id: string; pattern: string; kind: string }[]>`
    select id, pattern, kind from sms_templates
    where id = ${b.template_id ?? null} and status = 'approved' and not hidden and kind is not null and pattern is not null and pattern !~ '%w|%d'`
  if (!t) return no(400, "Shablon yaroqsiz")
  const [p] = await sql<{ phone: string | null }[]>`select phone from profiles where id = ${b.staff_id ?? null} and is_active`
  const phone = smsSettings({ TRIGGER_SMS_TEST_PHONES: p?.phone ?? "" }).testPhones[0]   // the same +998 clean-up
  if (!phone) return no(400, "Xodimning telefon raqami yo'q")
  const dry = sms.dryRun && !sms.testPhones.includes(phone)
  if (!dry) {
    await sql.begin(async (tx) => {
      const [c] = await tx<{ id: string }[]>`insert into sms_campaigns (kind, text, created_by, template_id, any_hour) values (${t.kind}, ${t.pattern}, ${uid}, ${t.id}, true) returning id`
      await tx`insert into sms_messages (campaign_id, phone, text) values (${c.id}, ${phone}, ${t.pattern})`
      await tx`select pg_notify('sms_outbox', ${c.id})`
    })
  }
  return { status: 200, body: { ok: true, dry, phone } }
}

/** POST /hooks/triggers/test-sms {template_id, staff_id} — the browser's session */
export async function handleTriggers(req: Request, sql: Sql): Promise<Response> {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS })
  if (req.method !== "POST") return new Response("method not allowed", { status: 405, headers: CORS })
  const uid = await verifyJwt((req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, ""))
  if (!uid) return Response.json({ error: "Qaytadan kiring" }, { status: 401, headers: CORS })
  const body = (await req.json().catch(() => ({}))) as TestSms
  const a = await sendTestSms(sql, uid, body)
  return Response.json(a.body, { status: a.status, headers: CORS })
}
