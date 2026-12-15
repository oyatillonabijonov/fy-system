// Event photos (migration 123). GET /r/<code> — the short address clients get by SMS: on to the photos, or "they're being
// prepared". POST /hooks/photos/check — does the photos' address open to a stranger (no sign-in)?
import { lookup } from "node:dns/promises"
import type { Sql } from "postgres"
import { verifyJwt } from "./pbx"

const NO_STORE = { "Cache-Control": "no-store", "X-Robots-Tag": "noindex" }
const esc = (v: string) => v.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;")

export async function handlePhotoLink(req: Request, sql: Sql, code: string): Promise<Response> {
  if (req.method !== "GET" && req.method !== "HEAD") return new Response("method not allowed", { status: 405 })
  const html = (status: number, title: string, text: string) => new Response(page(title, text), { status, headers: { ...NO_STORE, "Content-Type": "text/html; charset=utf-8" } })
  try {
    const [row] = /^[a-z0-9][a-z0-9-]{1,29}$/.test(code)
      ? await sql<{ p: { url: string | null } | null }[]>`select event_photos_open(${code}, ${req.method === "GET"}) as p` : []
    const p = row?.p
    // through URL: an address with Cyrillic or odd characters is not a valid header as typed
    if (p?.url) return new Response(null, { status: 302, headers: { ...NO_STORE, Location: new URL(p.url).href } })
    return p ? html(200, "Rasmlar tayyorlanmoqda", "Tadbir rasmlari tez orada shu havolada paydo bo'ladi. Birozdan keyin qayta oching.")
      : html(404, "Havola topilmadi", "Havolani SMS'dagidek to'liq yozganingizni tekshiring.")
  } catch (e) {
    console.error(`[photos] /r/${code}: ${e instanceof Error ? e.message : e}`)
    return html(503, "Birozdan keyin urinib ko'ring", "Havola hozir ochilmadi.")
  }
}

const page = (title: string, text: string) => `<!doctype html><html lang="uz"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${esc(title)}</title>
<style>:root{color-scheme:light dark}body{margin:0;min-height:100dvh;display:grid;place-items:center;padding:24px;box-sizing:border-box;background:#f1f1f1;color:#1a1a1a;font:17px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif}
main{max-width:360px;text-align:center}h1{font-size:22px;line-height:1.3;font-weight:600;margin:0 0 8px}p{margin:0;color:#6b6b6b}@media(prefers-color-scheme:dark){body{background:#0b0b0c;color:#f2f2f2}p{color:#a0a0a0}}</style></head>
<body><main><h1>${esc(title)}</h1><p>${esc(text)}</p></main></body></html>`

// ─── The check ───

/** Loopback, private, link-local (cloud metadata), carrier NAT, multicast, reserved — and their IPv6 kin */
export function isPrivateIp(ip: string): boolean {
  const v4 = ip.toLowerCase().replace(/^::ffff:/, "")
  if (/^\d+\.\d+\.\d+\.\d+$/.test(v4)) {
    const [a, b] = v4.split(".").map(Number) as [number, number]
    return a === 0 || a === 10 || a === 127 || a >= 224 || (a === 100 && b >= 64 && b < 128) || (a === 169 && b === 254) || (a === 172 && b >= 16 && b < 32) || (a === 192 && b === 168) || (a === 198 && (b === 18 || b === 19))
  }
  // public IPv6 is 2000::/3, less the kinds that wrap an IPv4 address (6to4, Teredo)
  return !/^[23]/.test(v4) || /^2002:|^2001:0{0,4}:/.test(v4)
}

export type LinkCheck = { ok: true } | { ok: false; reason: "login" | "http" | "address" | "network"; detail: string }
export function judge(finalUrl: string, status: number): LinkCheck {
  const u = new URL(finalUrl)
  if ((/(^|\.)t\.me$/.test(u.hostname) && /^\/c\//.test(u.pathname)) || /^(accounts|login|passport|signin)\./.test(u.hostname) || /\/(login|signin|servicelogin|auth)(\/|$|\?)/i.test(u.pathname) || status === 401 || status === 403)
    return { ok: false, reason: "login", detail: "Havola begona odamga ochilmaydi: kirish so'rayapti yoki yopiq. Ulashishni «havolasi bor hamma»ga oching." }
  if (status >= 400) return { ok: false, reason: "http", detail: `Havola ochilmadi (${status}).` }
  return { ok: true }
}

const resolve = async (host: string) => (await lookup(host, { all: true })).map((a) => a.address)
const bad = (detail: string): LinkCheck => ({ ok: false, reason: "address", detail })

export async function checkLink(input: string, get: typeof fetch = fetch, ips: (host: string) => Promise<string[]> = resolve): Promise<LinkCheck> {
  let url: URL
  try { url = new URL(input) } catch { return bad("Bu internet manzili emas.") }
  const signal = AbortSignal.timeout(15_000)   // for the whole chain of redirects
  for (let hop = 0; hop < 8; hop++) {
    if (!/^https?:$/.test(url.protocol) || url.username || url.password || (url.port && !/^(80|443)$/.test(url.port))) return bad("Bu internet manzili emas.")
    try {
      const host = url.hostname.replace(/^\[|\]$/g, "")
      const all = /^[\d.]+$|:/.test(host) ? [host] : await ips(host)
      if (!all.length || all.some(isPrivateIp)) return bad("Bu manzil tashqaridan ochilmaydi.")
      const res = await get(url.toString(), { redirect: "manual", signal, headers: { "User-Agent": "Mozilla/5.0 (compatible; LinkCheck/1.0)", Accept: "text/html,*/*" } })
      await res.body?.cancel()
      const next = res.status >= 300 && res.status < 400 ? res.headers.get("location") : null
      if (!next) return judge(url.toString(), res.status)
      url = new URL(next, url)
    } catch (e) {
      return { ok: false, reason: "network", detail: `Havola ochilmadi: ${e instanceof Error ? e.message.slice(0, 120) : "xato"}` }
    }
  }
  return { ok: false, reason: "http", detail: "Havola o'zini o'ziga qaytaraveradi." }
}

const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Methods": "POST, OPTIONS", "Access-Control-Allow-Headers": "Authorization, Content-Type" }
/** POST /hooks/photos/check {url} — the browser's session, Tadbirlar module */
export async function handlePhotosCheck(req: Request, sql: Sql): Promise<Response> {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS })
  if (req.method !== "POST") return new Response("method not allowed", { status: 405, headers: CORS })
  const uid = await verifyJwt((req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, ""))
  const [me] = uid ? await sql<{ ok: boolean }[]>`select public.has_permission(${uid}, 'tadbirlar') as ok` : []
  if (!me?.ok) return Response.json({ error: "Ruxsat yo'q" }, { status: 403, headers: CORS })
  const b = (await req.json().catch(() => null)) as { url?: unknown } | null
  if (typeof b?.url !== "string" || b.url.length > 2000) return Response.json({ error: "Havolani kiriting" }, { status: 400, headers: CORS })
  return Response.json(await checkLink(b.url.trim()), { headers: CORS })
}
