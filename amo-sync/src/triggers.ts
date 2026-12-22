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

export interface StaffNote { chats?: string[]; text: string; lead: string; stage: string; pipeline: string; lead_id: string }
type Outcome = { status: string; result: Partial<StaffNote> | null }
type SendStaff = (chat: string, text: string) => Promise<void>

const esc = (v: string) => v.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
export const staffText = (n: StaffNote) =>
  `⚡ <b>${esc(n.text)}</b>\n\n👤 ${esc(n.lead)}\n${esc(n.pipeline)} · ${esc(n.stage)}\n\n<a href="https://app.fikryetakchilari.uz/sotuv/bitim/${n.lead_id}">Bitimni ochish</a>`

async function botSend(chat: string, text: string): Promise<void> {
  const token = process.env.TELEGRAM_BOT_TOKEN
  if (!token) throw new Error("Telegram bot o'chiq")
  const res = await fetch(`https://api.telegram.org/bot${token}/sendMessage`, {
    method: "POST", headers: { "Content-Type": "application/json" }, signal: AbortSignal.timeout(15_000),
    body: JSON.stringify({ chat_id: chat, text, parse_mode: "HTML", disable_web_page_preview: true }),
  })
  if (!res.ok) throw new Error(`Telegram ${res.status}: ${(await res.text()).slice(0, 200)}`)
}

/** One tick: find what came due (overdue tasks, event dates — 122), then execute the due runs. A staff message goes out
 *  after its run committed, so a crash in between loses one message rather than sending it twice. */
export async function runTriggers(sql: Sql, limit = 20, sms: SmsSettings = smsSettings(process.env), send: SendStaff = botSend): Promise<{ executed: number }> {
  // a scan's error must not hold back the runs that are already due
  await sql`select crm_trigger_scan()`.catch((e) => console.error(`[triggers] scan: ${e instanceof Error ? e.message : e}`))
  const notes = await sql<{ n: { chats: string[]; text: string }[] }[]>`select crm_photos_scan() as n`.then((r) => r[0]?.n ?? [],   // 123: "no photos link yet"
    (e) => { console.error(`[triggers] rasmlar: ${e instanceof Error ? e.message : e}`); return [] })
  for (const n of notes) for (const chat of n.chats) {
    await send(chat, `📷 ${esc(n.text)}`).catch((e) => console.error(`[triggers] xabar ${chat}: ${e instanceof Error ? e.message : e}`))
  }
  const ids = await sql<{ id: string }[]>`select crm_trigger_claim as id from crm_trigger_claim(${limit})`
  let executed = 0
  for (const { id } of ids) {
    try {
      const [{ r }] = await sql<{ r: Outcome }[]>`select crm_trigger_execute(${id}, ${sms.dryRun}, ${sms.testPhones}::text[]) as r`
      executed++
      if (r.status === "done" && r.result?.chats?.length) await notify(sql, id, r.result as StaffNote, send)
    } catch (e) {
      // the run stays 'running'; the claim hands it out again after its 10-minute lease (3 tries)
      console.error(`[triggers] run ${id}: ${e instanceof Error ? e.message : e}`)
    }
  }
  return { executed }
}

async function notify(sql: Sql, id: string, n: StaffNote, send: SendStaff): Promise<void> {
  let reached = 0, error = ""
  for (const chat of n.chats ?? []) {
    try { await send(chat, staffText(n)); reached++ }
    catch (e) { error = e instanceof Error ? e.message : String(e); console.error(`[triggers] xabar ${chat}: ${error}`) }
  }
  // the chat ids were only for this send: the history is readable to the whole Sotuv module
  if (reached) await sql`update crm_trigger_runs set result = result - 'chats' where id = ${id}`
  else await sql`update crm_trigger_runs set status = 'failed', reason = ${error.slice(0, 300)}, result = result - 'chats' where id = ${id}`
}

let running = false, again = false
export async function startTriggers(sql: Sql): Promise<void> {
  const s = smsSettings(process.env)
  if (s.dryRun) console.log(`[triggers] SMS sinov rejimi (haqiqiy SMS faqat ${s.testPhones.length} ta sinov raqamiga)`)
  const tick = () => {
    if (running) { again = true; return }
    running = true
    runTriggers(sql)
      .then(({ executed }) => { if (executed > 0) console.log(`[triggers] ${executed} bajarildi`) })
      .catch((e) => console.error(`[triggers] ${e instanceof Error ? e.message : e}`))
      .finally(() => { running = false; if (again) { again = false; tick() } })
  }
  setInterval(tick, 30_000)
  await sql.listen("crm_triggers", tick)   // 126: a run that is due at once doesn't wait for the tick
}

// ─── "Sinov SMS" (the trigger form): the approved text to a colleague's own phone ───

const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Methods": "POST, OPTIONS", "Access-Control-Allow-Headers": "Authorization, Content-Type" }
type TestSms = { template_id?: string; staff_id?: string; pipeline_id?: string }
type Answer = { status: number; body: Record<string, unknown> }
const UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i
const TEST_PER_HOUR = 5   // every SMS costs money, and a colleague can write any number into their profile

export async function sendTestSms(sql: Sql, uid: string, b: TestSms, sms: SmsSettings = smsSettings(process.env)): Promise<Answer> {
  const no = (status: number, error: string): Answer => ({ status, body: { error } })
  const [me] = await sql<{ ok: boolean }[]>`select public.has_permission(${uid}, 'sotuv-crmn') as ok`
  if (!me?.ok) return no(403, "Ruxsat yo'q")
  if (!UUID.test(b?.template_id ?? "") || !UUID.test(b?.staff_id ?? "")) return no(400, "Matn va xodimni tanlang")
  const [t] = await sql<{ id: string; kind: string }[]>`
    select id, kind from sms_templates
    where id = ${b.template_id!} and status = 'approved' and not hidden and kind is not null and crm_sms_usable(text, pattern)`
  if (!t) return no(400, "Shablon yaroqsiz")
  // 125: exactly the form's "Namuna" (a real bitim of the voronka in the blanks); it reads as the person asking
  const text = await sql.begin(async (tx) => {
    await tx`select set_config('request.jwt.claim.sub', ${uid}, true), set_config('request.jwt.claims', ${JSON.stringify({ sub: uid })}, true)`
    const [r] = await tx<{ text: string }[]>`select trigger_sms_preview(${UUID.test(b.pipeline_id ?? "") ? b.pipeline_id! : null}, ${t.id}) ->> 'text' as text`
    return r.text
  })
  const [p] = await sql<{ phone: string | null }[]>`select phone from profiles where id = ${b.staff_id!} and is_active`
  const phone = smsSettings({ TRIGGER_SMS_TEST_PHONES: p?.phone ?? "" }).testPhones[0]   // the same +998 clean-up
  if (!phone) return no(400, "Xodimning telefon raqami yo'q")
  const dry = sms.dryRun && !sms.testPhones.includes(phone)
  let sendAt: string | null = null   // set when an advertising text waits for 09:00
  if (!dry) {
    const ok = await sql.begin(async (tx) => {
      await tx`select pg_advisory_xact_lock(hashtext(${"test_sms:" + uid}))`
      const [{ n }] = await tx<{ n: number }[]>`
        select count(*)::int as n from sms_campaigns where created_by = ${uid} and any_hour and trigger_run_id is null and created_at > now() - interval '1 hour'`
      if (n >= TEST_PER_HOUR) return false
      const [c] = await tx<{ id: string; at: string | null }[]>`insert into sms_campaigns (kind, text, created_by, template_id, any_hour) values (${t.kind}, ${text}, ${uid}, ${t.id}, true)
        returning id, case when send_at > now() then to_json(send_at) #>> '{}' end as at`
      sendAt = c.at
      await tx`insert into sms_messages (campaign_id, phone, text) values (${c.id}, ${phone}, ${text})`
      await tx`select pg_notify('sms_outbox', ${c.id})`
      return true
    })
    if (!ok) return no(429, `Soatiga ko'pi bilan ${TEST_PER_HOUR} ta sinov SMS`)
  }
  return { status: 200, body: { ok: true, dry, phone, send_at: sendAt } }
}

/** POST /hooks/triggers/test-sms {template_id, staff_id, pipeline_id} — the browser's session */
export async function handleTriggers(req: Request, sql: Sql): Promise<Response> {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS })
  if (req.method !== "POST") return new Response("method not allowed", { status: 405, headers: CORS })
  const uid = await verifyJwt((req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, ""))
  if (!uid) return Response.json({ error: "Qaytadan kiring" }, { status: 401, headers: CORS })
  const body = (await req.json().catch(() => ({}))) as TestSms
  const a = await sendTestSms(sql, uid, body)
  return Response.json(a.body, { status: a.status, headers: CORS })
}
