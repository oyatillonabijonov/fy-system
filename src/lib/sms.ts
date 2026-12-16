// SMS text helpers (083): length in SMS parts, the Eskiz template check, and the hour an SMS goes (124).
import { tashkentClock, tashkentToday } from "@/lib/period"

/** GSM-7 text: 160 chars in one SMS, 153 per part when longer; anything else (Cyrillic, ʻ) 70 / 67 */
const GSM = /^[A-Za-z0-9 \r\n@£$¥èéùìòÇØøÅå_ÆæßÉ!"#¤%&'()*+,\-./:;<=>?¡ÄÖÑÜ§¿äöñüà^{}\\[~\]|€]*$/
export function smsParts(text: string): { parts: number; gsm: boolean } {
  if (!text) return { parts: 0, gsm: true }
  const gsm = GSM.test(text)
  const len = gsm ? text.length + (text.match(/[\^{}\\[~\]|€]/g)?.length ?? 0) : text.length
  const [one, many] = gsm ? [160, 153] : [70, 67]
  return { parts: len <= one ? 1 : Math.ceil(len / many), gsm }
}

const squash = (s: string) => s.replace(/\s+/g, " ").trim()

/** Eskiz template → RegExp. `%w` = a word, `%d` = a number; `{a,b}` = a to b of them
 *  (Eskiz counts words: "%w{1,15}" matched "23-25 oktabrdagi Tog' safari"). Spacing is ignored.
 *  ponytail: Eskiz doesn't publish its exact matcher — this mirrors its examples */
export function templateRegex(template: string): RegExp {
  const parts = squash(template).split(/(%[wd](?:\{\d+,\d+\})?)/)
  const body = parts.map((p) => {
    const m = p.match(/^%([wd])(?:\{(\d+),(\d+)\})?$/)
    if (!m) return p.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
    const tok = m[1] === "w" ? "\\S+" : "\\S*\\d\\S*"
    const [a, b] = m[2] ? [Number(m[2]), Number(m[3])] : [1, 1]
    return b > 1 ? `${tok}(?: ${tok}){${Math.max(a - 1, 0)},${b - 1}}` : tok
  }).join("")
  return new RegExp(`^${body}$`)
}

/** Does the text (with {ism} filled in) fit one of the approved templates? */
export const fitsTemplate = (text: string, templates: string[]): boolean => {
  const t = squash(text.replace(/\{ism\}/g, "Ali"))
  return templates.some((tpl) => templateRegex(tpl).test(t))
}

// ─── Templates written in the platform (095) ───────────────────────────────────
// A template is plain text with blanks in braces: {ism} = the recipient's first name, any other {nom}
// is filled once per send. Eskiz approves the pattern: {ism} → %w, other blanks → %w{1,10}
// (amo-sync's toPattern is the same rule).

const BLANK = /\{([^{}\s]+)\}/g

export function blanks(text: string): string[] {
  return [...new Set([...text.matchAll(BLANK)].map((m) => m[1]).filter((k) => k !== "ism"))]
}

export function fillTemplate(text: string, values: Record<string, string>, fullName: string | null): string {
  const first = fullName?.trim().split(/\s+/)[0] ?? ""
  return text.replace(BLANK, (all, k: string) => (k === "ism" ? first : values[k]?.trim() ?? all))
}

/** Blanks a trigger fills by itself (125: crm_sms_vals) */
export const CLIENT_BLANKS: Record<string, string> = {
  ism: "mijoz ismi", tadbir: "tadbir nomi", tadbir_sana: "tadbir sanasi", tolangan_summa: "jami to'lagan summasi", qoldiq_summa: "qolgan qarzi",
}

export const toPattern = (text: string): string => text.replace(BLANK, (_, k: string) => (k === "ism" ? "%w" : "%w{1,10}"))

// ─── When it goes (124) ────────────────────────────────────────────────────────

type Kind = "promo" | "reminder"
const HOUR = 3_600_000, DAY = 24 * HOUR

/** The database's sms_next_send: advertising only 09:00–18:00 Tashkent, later → the next 09:00; a reminder at any hour */
export function nextSend(kind: Kind, at: Date): Date {
  const local = at.getTime() + 5 * HOUR, time = local % DAY
  if (kind === "reminder" || (time >= 9 * HOUR && time < 18 * HOUR)) return at
  return new Date(local - time + (time < 9 * HOUR ? 0 : DAY) + 9 * HOUR - 5 * HOUR)
}

/** "09:00", "ertaga 09:00", "18.12 09:00" — as seen at `now` */
function clockFrom(at: Date, now: Date): string {
  const day = tashkentToday(at)
  const d = day === tashkentToday(now) ? "" : day === tashkentToday(new Date(now.getTime() + DAY)) ? "ertaga " : `${day.slice(8)}.${day.slice(5, 7)} `
  return d + tashkentClock(at)
}

/** Put off to a later hour or day (a queued one that goes right now isn't) */
export const waits = (kind: Kind, sendAt: string, now = new Date()): boolean =>
  nextSend(kind, new Date(Math.max(Date.parse(sendAt), now.getTime()))) > now

/** A waiting SMS: "Navbatda, ertaga 09:00 da ketadi" */
export function queuedLabel(kind: Kind, sendAt: string, now = new Date()): string {
  const at = nextSend(kind, new Date(Math.max(Date.parse(sendAt), now.getTime())))
  return at > now ? `Navbatda, ${clockFrom(at, now)} da ketadi` : "Navbatda, hozir ketadi"
}

/** The line under a send form; `at` = the picked time, or now */
export function sendNote(kind: Kind | null, at: Date, now = new Date()): string {
  if (!kind) return "Reklama SMS faqat 09:00–18:00 da ketadi, eslatma istalgan soatda."
  if (kind === "reminder") return "Eslatma SMS istalgan soatda ketadi."
  const go = nextSend(kind, at)
  return `Reklama SMS faqat 09:00–18:00 da ketadi.${go.getTime() === at.getTime() ? "" : ` Bu SMS ${clockFrom(go, now)} da ketadi.`}`
}
