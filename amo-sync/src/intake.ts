// Lead intake (migration 073): form webhooks → Sotuv bo'limi.
//   POST /hooks/lead/<source>?token=…   Tilda / Framer / any site form (JSON, urlencoded or multipart)
//   GET  /hooks/lead/meta?hub.…         Meta webhook verification (verify token = the source token)
//   POST /hooks/lead/meta?token=…       Meta lead ads: leadgen ids → Graph API → the form's answers
//   POST /hooks/fb-lead?voronka=…       Facebook / Instagram lead forms posted by Make.com (header X-FY-Secret)
// The gateway routes /hooks/ here. Everything is decided in intake_lead() (token, on/off,
// voronka, one open deal per phone); this file only turns a request into name/phone/details.

import type { Sql } from "postgres"
import { createHash, timingSafeEqual } from "node:crypto"
import { clientMeta, noBusiness, scoreLead, splitCapi, type Capi } from "./leadScore"
import { META_LEAD_FIELDS, metaAttribution, splitAttribution } from "./attribution"
import type { Attribution, MetaLead } from "./attribution"
import { handleConnector, isConnectorPath } from "./mcp"
import { handleTg } from "./tguser/http"
import { handlePbx, pbxSyncedAt } from "./pbx"
import { handleSms } from "./sms"
import { handleTriggers } from "./triggers"
import { handlePhotoLink, handlePhotosCheck } from "./photos"
import { handleFy } from "./fyApp"

const PORT = Number(process.env.INTAKE_PORT ?? 8787)
const GRAPH = "https://graph.facebook.com/v19.0"
const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Methods": "POST, OPTIONS", "Access-Control-Allow-Headers": "Content-Type" }
// the browser keeps the preflight a day instead of asking before every application
const PREFLIGHT = { ...CORS, "Access-Control-Max-Age": "86400" }

const NAME_KEYS = ["name", "full_name", "fullname", "ism", "ismingiz", "firstname", "first_name", "fio", "имя", "input_name", "inputname"]
const PHONE_KEYS = ["phone", "phone_number", "telefon", "tel", "telefon raqamingiz", "raqam", "телефон", "input_phone", "inputphone"]
const SKIP_KEYS = new Set(["tranid", "cookies", "token", "test", "formid", "last_name", "lastname"])

export interface ParsedLead { name: string; phone: string; details: string; fields: { k: string; v: string }[] }

/** Any form's fields → name, phone and the rest as the deal's fields + "Savol: javob" lines for the feed */
export function parseLead(fields: Record<string, string>): ParsedLead {
  const entries = Object.entries(fields).map(([k, v]) => [k.trim(), String(v ?? "").trim()] as const).filter(([, v]) => v)
  const find = (keys: string[]) => entries.find(([k]) => keys.includes(k.toLowerCase()))
  const nameE = find(NAME_KEYS)
  // No phone field by name → the first value that looks like a phone number
  const phoneE = find(PHONE_KEYS) ?? entries.find(([, v]) => /^\+?[\d\s()-]{9,18}$/.test(v) && v.replace(/\D/g, "").length >= 9)
  const last = entries.find(([k]) => ["last_name", "lastname"].includes(k.toLowerCase()))?.[1]
  const name = [nameE?.[1], last].filter(Boolean).join(" ")
  const answers = entries
    .filter(([k]) => k !== nameE?.[0] && k !== phoneE?.[0] && !SKIP_KEYS.has(k.toLowerCase()))
    .map(([k, v]) => ({ k: k.replace(/_/g, " "), v }))
  const details = answers.map((f) => `${f.k}: ${f.v}`).join("\n")
  return { name, phone: phoneE?.[1] ?? "", details, fields: answers }
}

/** Nested JSON (Framer, custom sites) flattened to strings */
function flatten(o: unknown, prefix = "", out: Record<string, string> = {}): Record<string, string> {
  if (o && typeof o === "object" && !Array.isArray(o)) {
    for (const [k, v] of Object.entries(o)) flatten(v, prefix ? `${prefix}.${k}` : k, out)
  } else if (Array.isArray(o)) out[prefix] = o.map((x) => (typeof x === "object" ? JSON.stringify(x) : String(x))).join(", ")
  else if (o !== null && o !== undefined) out[prefix] = String(o)
  return out
}

async function readBody(req: Request): Promise<Record<string, string>> {
  const type = req.headers.get("content-type") ?? ""
  if (type.includes("application/json")) return flatten(await req.json())
  if (type.includes("form")) {
    const out: Record<string, string> = {}
    for (const [k, v] of (await req.formData()).entries()) if (typeof v === "string") out[k] = v
    return out
  }
  const text = await req.text()
  try { return flatten(JSON.parse(text)) } catch { return Object.fromEntries(new URLSearchParams(text)) }
}

async function intake(sql: Sql, source: string, token: string, p: ParsedLead, raw: Record<string, string>, voronka: string | null = null, attribution: Attribution = {}) {
  const [{ r }] = await sql<{ r: { ok: boolean; lead_id?: string; duplicate?: boolean; skipped?: boolean } }[]>`
    select public.intake_lead(${source}, ${token}, ${p.name}, ${p.phone}, ${p.details}, ${sql.json(raw)}, ${sql.json(p.fields)}, ${voronka}, ${sql.json(attribution)}) as r`
  console.log(`[intake] ${source}: ${r.skipped ? "manba o'chiq, faqat log" : r.duplicate ? "qayta murojaat" : "yangi sdelka"} ${r.lead_id ?? ""}`)
  return r
}

/** One leadgen node from Graph; if it refuses the ad fields (token rights) ask again for the answers only */
export async function fetchMetaLead(leadgenId: string, pageToken: string, fetchFn: typeof fetch = fetch): Promise<MetaLead> {
  const get = (fields: string) => fetchFn(`${GRAPH}/${leadgenId}?fields=${fields}&access_token=${encodeURIComponent(pageToken)}`)
  let res = await get(META_LEAD_FIELDS)
  const first = res.ok ? 0 : res.status
  if (first) res = await get("field_data,form_id")
  if (!res.ok) throw new Error(`Graph ${res.status}: ${(await res.text()).slice(0, 200)}`)
  if (first) console.error(`[intake] meta: reklama maydonlari berilmadi (Graph ${first}, token huquqi?) — lid ularsiz olindi`)
  return (await res.json()) as MetaLead
}

/** Meta sends only leadgen ids; the answers come from the Graph API with the page token */
async function metaLeads(sql: Sql, token: string, body: unknown) {
  const pageToken = process.env.META_PAGE_ACCESS_TOKEN
  const entries = (body as { entry?: { changes?: { field: string; value: { leadgen_id?: string; form_id?: string } }[] }[] }).entry ?? []
  for (const ch of entries.flatMap((e) => e.changes ?? [])) {
    if (ch.field !== "leadgen" || !ch.value.leadgen_id) continue
    if (!pageToken) { console.error("[intake] meta: META_PAGE_ACCESS_TOKEN yo'q — lid olinmadi", ch.value.leadgen_id); continue }
    try {
      const lead = await fetchMetaLead(ch.value.leadgen_id, pageToken)
      const fields: Record<string, string> = Object.fromEntries((lead.field_data ?? []).map((f) => [f.name, f.values.join(", ")]))
      const attribution = metaAttribution({ ...lead, form_id: lead.form_id ?? ch.value.form_id }, ch.value.leadgen_id)
      await intake(sql, "meta", token, parseLead(fields), { ...fields, ...attribution }, null, attribution)
    } catch (e) {
      console.error(`[intake] meta ${ch.value.leadgen_id}: ${e instanceof Error ? e.message : e}`)
    }
  }
}

/** Uptime check (GitHub Actions, daily): DB reachable, call history ≤ 5 min old (when the PBX is
 *  configured), a backup in the last 26 h. 503 if anything is off. */
export async function health(sql: Sql): Promise<Response> {
  const checks: Record<string, boolean | string> = {}
  try {
    const rows = await sql<{ key: string; age: number }[]>`
      select key, extract(epoch from now() - coalesce(value::timestamptz, updated_at))::int as age
      from amo_sync_state where key = 'backup_last_ok'`
    checks.db = true
    checks.backup = (rows[0]?.age ?? Infinity) < 26 * 3600
  } catch (e) {
    checks.db = `${e instanceof Error ? e.message : e}`.slice(0, 120)
  }
  if (process.env.ONLINEPBX_KEY) checks.calls = Date.now() - pbxSyncedAt < 5 * 60_000
  const ok = Object.values(checks).every((v) => v === true)
  return Response.json({ ok, checks }, { status: ok ? 200 : 503 })
}

/** A refused or failed request is logged with its reason, so the lead can be restored by hand (094) */
async function logFailure(sql: Sql, source: string, body: Record<string, string> | null, text: string, error: string): Promise<void> {
  await sql`insert into webhook_logs (source, raw_body, processed, error)
            values (${source}, ${sql.json(body ?? { _raw: text.slice(0, 100_000) })}, false, ${error.slice(0, 500)})`
    .catch((e) => console.error(`[intake] ${source}: log yozilmadi: ${e instanceof Error ? e.message : e}`))
}

/** A form with the new fields (093) gets a score; older forms are left as they were (undefined). The bitim
 *  already exists: a failure here must not turn into "not sent". `capi` = the site's Meta fields (none for
 *  lead forms — no browser event to pair with, so the Conversions API queue stays out of it). */
async function scoreBitim(sql: Sql, source: string, leadId: string, fields: Record<string, string>, capi?: Capi): Promise<boolean | undefined> {
  const score = scoreLead(fields)
  if (score === null) return undefined
  try {
    const [row] = await sql<{ qualified: boolean }[]>`
      update crm_leads l set lead_score = ${score}, qualified = ${!noBusiness(fields)} and ${score} >= p.lead_threshold,
             capi = coalesce(${capi ? sql.json(capi) : null}::jsonb, l.capi)
      from crm_pipelines p where p.id = l.pipeline_id and l.id = ${leadId} returning l.qualified`
    console.log(`[intake] ${source}: ball ${score}, ${row?.qualified ? "sifatli" : "sifatsiz"}`)
    return row?.qualified
  } catch (e) {
    console.error(`[intake] ${source}: ball yozilmadi: ${e instanceof Error ? e.message : e}`)
    return undefined
  }
}

const sameSecret = (a: string, b: string) =>
  timingSafeEqual(createHash("sha256").update(a).digest(), createHash("sha256").update(b).digest())

/** Facebook / Instagram lead forms, posted one by one by Make.com (2026-11-13). Opened exactly like a site
 *  application — source 'sayt', the voronka from ?voronka=, the same scoring — with the ad fields as UTM +
 *  ad_id + leadgen_id. The same leadgen_id again (Make retries) answers with the bitim it already opened. */
export async function handleFbLead(req: Request, sql: Sql, url: URL): Promise<Response> {
  if (req.method !== "POST") return new Response("method not allowed", { status: 405 })
  const text = await req.text().catch(() => "")
  let body: Record<string, string> | null = null
  try { body = flatten(JSON.parse(text)) } catch { /* logged below */ }
  const secret = process.env.FB_LEAD_SECRET
  if (!secret || !sameSecret(req.headers.get("x-fy-secret") ?? "", secret)) {
    await logFailure(sql, "fb-lead", body, text, "fb-lead: X-FY-Secret yo'q yoki noto'g'ri")
    return Response.json({ ok: false }, { status: 401 })
  }
  try {
    if (!body) throw new Error("JSON emas")
    const v = (k: string) => (body![k] ?? "").trim()
    const leadgen = v("leadgen_id")
    if (leadgen) {
      // the bitim it opened, or the "Qayta murojaat" row it added to an open one (091 keeps attribution there)
      const [seen] = await sql<{ id: string }[]>`
        select id from crm_leads where attribution->>'leadgen_id' = ${leadgen}
        union all select lead_id from crm_notes where kind = 'lead' and meta->>'leadgen_id' = ${leadgen} limit 1`
      if (seen) {
        console.log(`[intake] fb-lead: takroriy leadgen_id ${leadgen} → ${seen.id}`)
        return Response.json({ ok: true, lead_id: seen.id, duplicate: true })
      }
    }
    const fields: Record<string, string> = { name: v("name"), phone: v("phone"), Kompaniya: v("company"), Lavozim: v("role"), "Oylik aylanma": v("turnover") }
    const attribution = Object.fromEntries(Object.entries({
      utm_source: v("platform"), utm_medium: "form", utm_campaign: v("campaign_name"), utm_term: v("adset_name"),
      utm_content: v("ad_name"), ad_id: v("ad_id"), leadgen_id: leadgen,
    }).filter(([, x]) => x))
    const [src] = await sql<{ token: string }[]>`select token from crm_lead_sources where id = 'sayt'`
    const r = await intake(sql, "sayt", src?.token ?? "", parseLead(fields), body, url.searchParams.get("voronka"), attribution)
    if (r.lead_id) await scoreBitim(sql, "fb-lead", r.lead_id, fields)
    return Response.json({ ok: !!r.lead_id, lead_id: r.lead_id ?? null })
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e)
    await logFailure(sql, "fb-lead", body, text, msg)
    console.error(`[intake] fb-lead: ${msg}`)
    return Response.json({ ok: false }, { status: 500 })
  }
}

/** A site or form-builder application. ok:true only once intake_lead() has committed the bitim; whatever
 *  follows (score, Meta queue) can fail without turning the answer into an error. */
export async function handleSiteLead(req: Request, sql: Sql, source: string, url: URL): Promise<Response> {
  const token = url.searchParams.get("token") ?? ""
  const text = await req.clone().text().catch(() => "")
  let raw: Record<string, string> | null = null
  try {
    raw = await readBody(req)
    if (Object.keys(raw).length === 1 && raw.test) return new Response("ok")   // Tilda's "check webhook" ping
    const split = splitAttribution(raw, url.searchParams)
    const { fields, capi } = splitCapi(split.fields)
    const isApp = fields.source === "ilova"
    if (isApp) delete fields.source

    // The site sends one event_id per filled form: the same id again is a retried request (the answer was
    // lost on the way), not a new application — same bitim, no second feed row, the stored verdict
    if (capi.event_id) {
      const [seen] = await sql<{ id: string; qualified: boolean | null }[]>`
        select l.id, l.qualified from crm_leads l join crm_lead_sources s on s.id = ${source} and s.token = ${token}
        where l.capi->>'event_id' = ${capi.event_id} limit 1`
      if (seen) {
        await sql`insert into webhook_logs (source, raw_body, processed, lead_id) values (${source}, ${sql.json(raw)}, true, ${seen.id})`
        console.log(`[intake] ${source}: takroriy so'rov (event_id) ${seen.id}`)
        return Response.json({ ok: true, duplicate: true, ...(seen.qualified === null ? {} : { qualified: seen.qualified }) }, { headers: CORS })
      }
    }

    // A site form always has both (an empty or half request opened a "Noma'lum" bitim); kept in the log if it says anything
    const lead = parseLead(fields)
    if (source === "sayt" && (!lead.name.trim() || lead.phone.replace(/\D/g, "").length < 9)) {
      // a wrong token is refused as such (403, logged by the catch below) before the form itself is judged
      const [src] = await sql<{ ok: boolean }[]>`select token = ${token} as ok from crm_lead_sources where id = ${source}`
      if (!src?.ok) throw new Error("unknown source or token")
      if (Object.values(raw).some((v) => v.trim())) await logFailure(sql, source, raw, text, "name va phone majburiy")
      return Response.json({ ok: false, error: "name va phone majburiy" }, { status: 400, headers: CORS })
    }
    // The FY app posts to the site's address with source=ilova (127): the bitim says "Ilova", not "Sayt"
    const [app] = source === "sayt" && isApp ? await sql<{ token: string }[]>`
      select a.token from crm_lead_sources a join crm_lead_sources s on s.id = 'sayt' and s.token = ${token} where a.id = 'ilova'` : []
    const r = await intake(sql, app ? "ilova" : source, app?.token ?? token, lead, raw, url.searchParams.get("voronka"), split.attribution)
    const qualified = r.lead_id ? await scoreBitim(sql, source, r.lead_id, fields, { ...capi, ...clientMeta(req.headers) }) : undefined
    return Response.json({ ok: true, duplicate: !!r.duplicate, ...(qualified === undefined ? {} : { qualified }) }, { headers: CORS })
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e)
    await logFailure(sql, source, raw, text, msg)
    // CORS on errors too, or the browser shows a failed site form as a network error
    if (msg.includes("unknown source or token")) return new Response("forbidden", { status: 403, headers: CORS })
    console.error(`[intake] ${source}: ${msg}`)
    return Response.json({ ok: false }, { status: 500, headers: CORS })
  }
}

export function startIntake(sql: Sql): void {
  Bun.serve({
    port: PORT,
    development: false,   // its error page shows source code, and these addresses are public
    async fetch(req) {
      const url = new URL(req.url)
      if (url.pathname.startsWith("/hooks/pbx/")) return handlePbx(req, sql, url.pathname.slice("/hooks/pbx/".length))
      if (url.pathname === "/hooks/health") return health(sql)
      if (url.pathname.startsWith("/hooks/sms/")) return handleSms(req, sql, url)
      if (url.pathname.startsWith("/r/")) return handlePhotoLink(req, sql, url.pathname.slice(3).replace(/\/$/, "").toLowerCase())
      if (url.pathname === "/hooks/photos/check") return handlePhotosCheck(req, sql)
      if (url.pathname === "/hooks/triggers/test-sms") return handleTriggers(req, sql)
      if (url.pathname === "/hooks/fb-lead") return handleFbLead(req, sql, url)
      if (url.pathname.startsWith("/hooks/tg/")) return handleTg(req, sql, url.pathname.slice("/hooks/tg/".length))
      if (url.pathname.startsWith("/hooks/fy/")) return handleFy(req, sql, url.pathname.slice("/hooks/fy/".length))
      if (isConnectorPath(url.pathname)) return handleConnector(req, sql, url)
      const m = url.pathname.match(/^\/hooks\/lead\/([a-z0-9_-]+)\/?$/)
      if (!m) return new Response("not found", { status: 404 })
      const source = m[1]
      const token = url.searchParams.get("token") ?? url.searchParams.get("hub.verify_token") ?? ""

      // A site's own form may post from the browser
      if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: PREFLIGHT })
      const metaOk = async () => (await sql<{ ok: boolean }[]>`select token = ${token} as ok from crm_lead_sources where id = 'meta'`)[0]?.ok
      if (req.method === "GET" && source === "meta" && url.searchParams.get("hub.mode") === "subscribe") {
        return (await metaOk()) ? new Response(url.searchParams.get("hub.challenge") ?? "") : new Response("forbidden", { status: 403 })
      }
      if (req.method !== "POST") return new Response("method not allowed", { status: 405 })

      try {
        if (source === "meta") {
          if (!(await metaOk())) return new Response("forbidden", { status: 403 })
          const body = await req.json()
          // Answer Meta at once (it retries slow webhooks); fetch the answers after
          void metaLeads(sql, token, body)
          return Response.json({ ok: true })
        }
        return await handleSiteLead(req, sql, source, url)
      } catch (e) {
        console.error(`[intake] ${source}: ${e instanceof Error ? e.message : e}`)
        return Response.json({ ok: false }, { status: 500, headers: CORS })
      }
    },
  })
  console.log(`[intake] listening on :${PORT}`)
}
