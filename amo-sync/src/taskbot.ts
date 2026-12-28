// Vazifalar from the team chat: a staff member writes in the group
//   "@fymoliyabot Amirsoy Resort to'lovlarini qilish, ma'sul @jahongir, ertagacha"
// and the bot turns it into task(s) — Gemini reads the free text (Latin or
// Cyrillic Uzbek, several tasks per message, relative dates), we resolve the
// owner / event against the DB, insert, and reply with a confirmation carrying a
// "Bekor qilish" button per task (the author or an admin may undo).
// Only messages that mention the bot, in a group whose "task_bot" switch is on
// (telegram_groups, migration 070), are read; the rest of the chat is ignored and
// never sent to AI. The same loop lists a group in telegram_groups when the bot
// is added to it (my_chat_member), so it shows up in Sozlamalar → Integratsiyalar.
// Long polling (getUpdates) — this is the bot's only update consumer.
// Off until TELEGRAM_BOT_TOKEN is set; without GEMINI_API_KEY only groups are listed.

import type { Sql } from "postgres"
import { chatsFor, registerChat } from "./groups"
import { doneJoke, FIVE_JOKE, NOW_JOKE } from "./humor"

const TOKEN = process.env.TELEGRAM_BOT_TOKEN ?? ""
const GEMINI_KEY = process.env.GEMINI_API_KEY ?? ""
// Free-tier models are often "high demand" (503): try them in order
const MODELS = (process.env.GEMINI_MODELS ?? "gemini-3.5-flash-lite,gemini-2.5-flash-lite,gemini-flash-lite-latest,gemini-2.5-flash").split(",")
const APP_URL = "https://app.fikryetakchilari.uz/vazifalar"
const MAX_TASKS = 5

const WEEKDAYS = ["yakshanba", "dushanba", "seshanba", "chorshanba", "payshanba", "juma", "shanba"]
const MONTHS = ["yanvar", "fevral", "mart", "aprel", "may", "iyun", "iyul", "avgust", "sentyabr", "oktyabr", "noyabr", "dekabr"]
const dayLabel = (d: string) => `${Number(d.slice(8, 10))}-${MONTHS[Number(d.slice(5, 7)) - 1]}`
const esc = (s: string) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
const handle = (u: string | null | undefined) => (u ?? "").trim().replace(/^@/, "").toLowerCase()

// ─── Telegram ────────────────────────────────────────────────────────────────

interface TgUser { id: number; username?: string; first_name?: string }
interface TgFile { file_id: string; duration: number; mime_type?: string }
interface TgMessage { message_id: number; date: number; chat: { id: number }; from?: TgUser; text?: string; caption?: string; voice?: TgFile; audio?: TgFile; reply_to_message?: TgMessage; reply_markup?: { inline_keyboard: Button[][] } }
interface TgCallback { id: string; from: TgUser; data?: string; message?: TgMessage }
interface TgMemberUpdate { chat: { id: number; title?: string }; new_chat_member: { status: string } }
interface TgUpdate { update_id: number; message?: TgMessage; callback_query?: TgCallback; my_chat_member?: TgMemberUpdate }
type Button = { text: string; callback_data?: string; url?: string }

async function tg<T>(method: string, body: Record<string, unknown>): Promise<T> {
  const res = await fetch(`https://api.telegram.org/bot${TOKEN}/${method}`, {
    method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body),
  })
  const j = (await res.json()) as { ok: boolean; result: T; description?: string }
  if (!j.ok) throw new Error(`Telegram ${method}: ${j.description}`)
  return j.result
}
const reply = (to: TgMessage, text: string, buttons?: Button[][]) =>
  tg("sendMessage", {
    chat_id: to.chat.id, text, parse_mode: "HTML", disable_web_page_preview: true,
    reply_parameters: { message_id: to.message_id, allow_sending_without_reply: true },
    ...(buttons ? { reply_markup: { inline_keyboard: buttons } } : {}),
  })

// ─── Gemini ──────────────────────────────────────────────────────────────────

export interface Parsed {
  tasks: { title: string; assignee_username?: string | null; assignee_name?: string | null; due_date?: string | null; due_time?: string | null; event?: string | null; section?: string | null }[]
  question?: string | null
  transcript?: string | null   // a voice message: what the model heard
}
interface Staff { id: string; full_name: string; telegram: string | null; role: string | null }
// A task's home the model can name: an event, or a project (085, Podcast …) — kind says which column it fills
interface EventCtx { id: string; name: string; start: string | null; end: string | null; sections: string[] | null; kind?: "event" | "project" }

const SCHEMA = {
  type: "OBJECT",
  properties: {
    tasks: { type: "ARRAY", items: { type: "OBJECT", properties: {
      title: { type: "STRING" },
      assignee_username: { type: "STRING", nullable: true },
      assignee_name: { type: "STRING", nullable: true },
      due_date: { type: "STRING", nullable: true },
      due_time: { type: "STRING", nullable: true },
      event: { type: "STRING", nullable: true },
      section: { type: "STRING", nullable: true },
    }, required: ["title"] } },
    question: { type: "STRING", nullable: true },
    transcript: { type: "STRING", nullable: true },
  },
  required: ["tasks"],
}

export function buildPrompt(text: string, context: string | null, author: string, today: string, clock: string, staff: Staff[], events: EventCtx[], sections: string[] = []): string {
  const weekday = WEEKDAYS[new Date(`${today}T00:00:00Z`).getUTCDay()]
  return `Sen "Fikr Yetakchilari" jamoasining Telegram guruhidagi vazifa yordamchisisan. Xabardan vazifa(lar)ni ajrat.
Bugun: ${today} (${weekday}), hozir soat ${clock}, Toshkent vaqti. Xabar muallifi: ${author}.
Hodimlar (ism — telegram): ${staff.map((s) => `${s.full_name} — ${s.telegram ?? "yo'q"}`).join("; ")}
Tadbirlar va loyihalar: ${JSON.stringify(events.map((e) => ({ name: e.name, start: e.start, end: e.end, sections: e.sections ?? [] })))}
Barcha bo'limlar (vazifa turlari): ${JSON.stringify(sections)}
Qoidalar:
- title: qisqa, aniq, harakat shaklida (masalan "Resort to'lovlarini qilish"), o'zbek lotinida — kirillda yozilgan bo'lsa lotinga o'gir. Muddat va mas'ulni title'ga yozma.
- assignee_username: mas'ul hodimlar ro'yxatida bo'lsa (xabardagi @username yoki ismi bo'yicha) — ro'yxatdagi username (@ bilan). Hodimning username'i "yo'q" bo'lsa yoki mas'ul tashqi odam bo'lsa — assignee_name ga to'liq ism. "Men"/"o'zim" — xabar muallifi. Mas'ul aytilmasa ikkalasi null.
- due_date: YYYY-MM-DD. "bugun" = bugun, "ertaga/ertagacha" = +1 kun, "indinga/indingacha" = +2, hafta kuni = eng yaqin kelayotgan o'sha kun (bugun bo'lsa — bugun), "hafta oxirigacha" = yakshanba, "oy oxirigacha" = oyning oxirgi kuni, "3-oktabrgacha" = o'sha sana. Aytilmasa null.
- due_time: aniq soat aytilsa "HH:MM" (24 soatlik: "soat 14:00 da" = "14:00", "ertalab 9 da" = "09:00", "kechki 7 da" = "19:00"), aytilmasa null. Soat aytilib kun aytilmasa — soat hali o'tmagan bo'lsa bugun, o'tgan bo'lsa ertaga (due_date ga yoz). Soatni title'ga yozma.
- event: xabar tadbir yoki loyihalardan biriga taalluqli bo'lsa (tadbir yoki joy nomi, masalan resort nomi; loyiha nomi, masalan Podcast) — ro'yxatdagi aniq nom; aks holda null.
- section (vazifa turi): har doim tanlashga harakat qil. Tadbir aniq va uning bo'limlari bo'lsa — o'sha bo'limlardan eng mosi; aks holda (tadbir null yoki bo'limi yo'q) — "Barcha bo'limlar"dan eng mosi. Faqat ro'yxatdagi aniq nom; hech biri mos kelmasa null (yangi nom o'ylab topma).
- Bir nechta vazifa bo'lsa — har birini alohida (ko'pi bilan ${MAX_TASKS} ta).
- Xabar vazifa bo'lmasa (salomlashish, savol, hazil) — tasks bo'sh, question'ga qisqa o'zbekcha izoh.
- transcript: xabar ovozli bo'lsa (audio ilova qilingan) — eshitganingni o'zbek lotinida, qisqa va aniq yoz; aks holda null.
${context ? `Javob berilgan xabar (kontekst):\n"""${context}"""\n` : ""}Xabar:
"""${text}"""`
}

async function askGemini(prompt: string, audio: { mime: string; data: string } | null = null): Promise<Parsed> {
  let last = ""
  for (let round = 0; round < 3; round++) {
    for (const model of MODELS) {
      try {
        const res = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`, {
          method: "POST",
          headers: { "Content-Type": "application/json", "x-goog-api-key": GEMINI_KEY },
          body: JSON.stringify({
            contents: [{ role: "user", parts: [{ text: prompt }, ...(audio ? [{ inline_data: { mime_type: audio.mime, data: audio.data } }] : [])] }],
            generationConfig: { temperature: 0, responseMimeType: "application/json", responseSchema: SCHEMA },
          }),
          signal: AbortSignal.timeout(45_000),
        })
        const j = (await res.json()) as { candidates?: { content?: { parts?: { text?: string }[] } }[]; error?: { code: number; message: string } }
        const out = j.candidates?.[0]?.content?.parts?.[0]?.text
        if (out) return JSON.parse(out) as Parsed
        last = `${model}: ${j.error?.code ?? res.status} ${j.error?.message?.slice(0, 80) ?? ""}`
      } catch (err) {
        last = `${model}: ${err instanceof Error ? err.message : String(err)}`
      }
    }
    await new Promise((r) => setTimeout(r, 5_000 * (round + 1)))
  }
  throw new Error(last)
}

// ─── Resolve → insert ────────────────────────────────────────────────────────

export interface Resolved { title: string; assignee_id: string | null; assignee_name: string | null; due_date: string | null; due_time: string | null; event: EventCtx | null; section: string | null; owner_label: string | null }

/** Maps the model's names onto real rows; anything unknown becomes plain text or null.
 *  A section must be a known one: the event's own when it has them, otherwise any known
 *  section (all tasks) — so an Umumiy task gets a type too; the name is kept canonical.
 *  `home`: the group's own project (085) — every task from that group goes there. */
export function resolveTasks(parsed: Parsed, staff: Staff[], events: EventCtx[], sections: string[] = [], home: EventCtx | null = null): Resolved[] {
  return parsed.tasks.slice(0, MAX_TASKS).filter((t) => t.title?.trim()).map((t) => {
    const byHandle = t.assignee_username ? staff.find((s) => handle(s.telegram) === handle(t.assignee_username)) : undefined
    const byName = !byHandle && t.assignee_name ? staff.find((s) => s.full_name.toLowerCase() === t.assignee_name!.trim().toLowerCase()) : undefined
    const person = byHandle ?? byName
    const outside = !person ? (t.assignee_name?.trim() || (t.assignee_username ? `@${handle(t.assignee_username)}` : null)) : null
    const event = home ?? (t.event ? events.find((e) => e.name === t.event) ?? null : null)
    const allowed = event?.sections?.length ? event.sections : sections
    const section = t.section?.trim() ? allowed.find((s) => s.toLowerCase() === t.section!.trim().toLowerCase()) ?? null : null
    const due = t.due_date && /^\d{4}-\d{2}-\d{2}$/.test(t.due_date) && !Number.isNaN(Date.parse(t.due_date)) ? t.due_date : null
    return {
      title: t.title.trim().slice(0, 300),
      assignee_id: person?.id ?? null,
      assignee_name: outside,
      due_date: due,
      due_time: due && t.due_time && /^([01]\d|2[0-3]):[0-5]\d$/.test(t.due_time) ? t.due_time : null,
      event,
      section,
      owner_label: person ? (person.telegram ? (person.telegram.startsWith("@") ? person.telegram : `@${person.telegram}`) : person.full_name) : outside,
    }
  })
}

export function confirmation(tasks: Resolved[], heard: string | null = null): string {
  const line = (t: Resolved) =>
    [t.owner_label ? `👤 ${esc(t.owner_label)}` : "👤 mas'ul belgilanmagan", t.due_date ? `📅 ${dayLabel(t.due_date)}${t.due_time ? `, ${t.due_time}` : ""}` : "📅 muddatsiz",
     `📌 ${esc((t.event ? t.event.name : "Umumiy") + (t.section ? ` › ${t.section}` : ""))}`].join(" · ")
  const head = heard ? `🎙 <i>${esc(heard)}</i>\n\n` : ""
  if (tasks.length === 1) return `${head}✅ <b>Vazifa qo'shildi</b>\n${esc(tasks[0].title)}\n${line(tasks[0])}`
  return `${head}✅ <b>${tasks.length} ta vazifa qo'shildi</b>\n` + tasks.map((t, i) => `\n${i + 1}. ${esc(t.title)}\n${line(t)}`).join("\n")
}

/** The task text when the message is for us — "/task …" (bare or "/task@bot"), "/vazifa@bot …"
 *  or a plain "@bot …" mention; null otherwise. A bare "/vazifa" is left to another bot in
 *  the group (it owns that command), so tasks aren't doubled; "/task@otherbot" isn't ours. */
export function taskText(raw: string, botUsername: string): string | null {
  const cmd = new RegExp(`^/(?:vazifa@${botUsername}\\b|task(?:@${botUsername}\\b|(?![@\\w])))`, "i")
  const mention = new RegExp(`@${botUsername}\\b`, "gi")
  if (cmd.test(raw)) return raw.replace(cmd, "").replace(mention, "").trim()
  if (/^\//.test(raw)) return null   // someone else's command
  return mention.test(raw) ? raw.replace(mention, "").trim() : null
}

const VOICE_MAX_S = 300   // a 5-minute voice note at most (Gemini takes inline audio up to 20 MB)

/** The voice note or audio file on a message, if any */
export function voiceOf(m: TgMessage | undefined): { file_id: string; duration: number; mime: string } | null {
  const f = m?.voice ?? m?.audio
  return f ? { file_id: f.file_id, duration: f.duration, mime: f.mime_type ?? (m?.voice ? "audio/ogg" : "audio/mpeg") } : null
}

async function downloadVoice(v: { file_id: string; mime: string }): Promise<{ mime: string; data: string }> {
  const file = await tg<{ file_path: string }>("getFile", { file_id: v.file_id })
  const res = await fetch(`https://api.telegram.org/file/bot${TOKEN}/${file.file_path}`)
  if (!res.ok) throw new Error(`Telegram file ${res.status}`)
  return { mime: v.mime, data: Buffer.from(await res.arrayBuffer()).toString("base64") }
}

/** A bare "/task" sent as a reply turns the replied message into the task; with its own text,
 *  the replied message is only context for the model */
export function taskInput(text: string, replied: string | null): { text: string; context: string | null } {
  return text ? { text, context: replied } : { text: replied?.trim() ?? "", context: null }
}

// "Bo'ldim" / "qiboganman" / "done" / ✅ … as the team really writes: any apostrophe or none, Latin or Cyrillic.
const CYR: Record<string, string> = { а: "a", б: "b", в: "v", г: "g", д: "d", е: "e", ё: "yo", ж: "j", з: "z", и: "i", й: "y", к: "k", л: "l", м: "m", н: "n", о: "o", п: "p", р: "r", с: "s", т: "t", у: "u", ф: "f", х: "x", ц: "ts", ч: "ch", ш: "sh", щ: "sh", ъ: "", ы: "i", ь: "", э: "e", ю: "yu", я: "ya", ў: "o", қ: "q", ғ: "g", ҳ: "h" }
const plain = (text: string) => text.toLowerCase().replace(/[а-яёўқғҳ]/g, (c) => CYR[c] ?? c).replace(/['`ʻʼ‘’]/g, "")
const words = (text: string) => plain(text).match(/[\p{L}\p{N}]+/gu) ?? []

// bo'ldi(m), bo'lgan(man), bo'ganman — also glued to the verb: qiboldim, qiboganman, qilibo'lganman
const DONE_WORD = /^(?:(?:qi|bajari|tugati|yakunla)\w*)?bol?(?:dim?|gan(?:man|miz)?)$|^qil(?:di[mk]|indi|ingan|gan(?:man|miz)|vor?dim)$|^qivor?dim$|^bajar(?:di[mk]|ildi|ilgan|gan(?:man|miz))$|^yakunla(?:di[mk]|ndi|ngan|gan(?:man|miz))$|^tuga(?:di|gan|tdi[mk]|tildi|tilgan|tgan(?:man|miz))$|^(?:tayyor|done|gotovo|sdelal|sdelala|sdelano|vipolnil|vipolneno)$/
// …but not when it's a "not yet", a promise or "enough!": tayyor emas, ertaga qilib bo'laman, bo'ldi qil
const NOT_DONE = /^(?:emas|yoq|hali|ertaga|indinga|keyin|qachon|deyarli|yarmi|qisman|qil|bas|yetar|ne|net|bol(?:sa|sin|adi)|\w+(?:aman|yman|amiz|ymiz|yapman|yabman|yapmiz|yapti|yabdi|moqchiman|moqchimiz))$/
const FILLER = /^(?:men|man|biz|buni|bunisi|shuni|uni|bu|shu|ham|aka|akalar|allaqachon|endi|bugun|kecha|ha|xa|hammasi|hammasini|vazifa|vazifani|ishni|ish|qilib|bajarib|tugatib|yakunlab|qib)$/

/** Says the work is finished; a question ("bajarildimi?") isn't a report */
export const isDoneReply = (text: string): boolean => {
  if (text.includes("?")) return false
  const w = words(text)
  return !w.some((x) => NOT_DONE.test(x)) && (/[✅☑✔]/u.test(text) || w.some((x) => DONE_WORD.test(x)))
}
/** The same with nothing else said — the only kind read as a report when it isn't a reply to the bot */
export const isDoneAlone = (text: string): boolean => isDoneReply(text) && words(text).every((x) => DONE_WORD.test(x) || FILLER.test(x))

/** "Hozir qilaman" / a bare "hozir" */
export const isNowReply = (text: string): boolean => {
  const w = words(text)
  return !text.includes("?") && w.some((x) => /^[hx]oz(?:ir|r)?(?:oq)?$/.test(x)) && (w.length === 1 || w.some((x) => /^\w+(?:aman|yman|amiz|ymiz)$/.test(x)))
}
/** One of our messages about tasks: a reminder, the report, a new task */
const aboutTasks = (text: string | undefined) => /muddat|vazifa/i.test(text ?? "")

/** The tasks a confirmation still carries — its "Bekor qilish" buttons hold their ids */
export const taskIdsFrom = (markup: { inline_keyboard: Button[][] } | undefined): string[] =>
  (markup?.inline_keyboard ?? []).flat().map((b) => b.callback_data).filter((d): d is string => !!d?.startsWith("u:")).map((d) => d.slice(2))

/** Whether one of our messages lists a task by this title: alone on its line, or followed by " · when" / " — who" */
export const listsTask = (message: string, title: string): boolean => message.split("\n").some((line) => {
  const at = line.indexOf(title)
  return at >= 0 && !/\p{L}/u.test(line.slice(0, at)) && /^\s*($| · | — )/.test(line.slice(at + title.length))
})

const isConfirmation = (text: string) => /^(?:🎙[^]*\n)?✅ (?:\d+ ta v|V)azifa qo'shildi/u.test(text)

interface Person { id: string; full_name: string; admin: boolean }
interface OpenTask { id: string; title: string; mine: boolean }
const findStaff = async (sql: Sql, username: string | undefined) => (await sql<Person[]>`
  select id, full_name, role = 'admin' as admin from profiles
  where coalesce(is_active, true) and ${handle(username)} <> '' and lower(ltrim(btrim(telegram), '@')) = ${handle(username)}`)[0]

const PICK_MAX = 10   // buttons under "which one?"
const RECENT = "2 hours"   // a bare "bo'ldim" answers a reminder at most this old

/** Marks tasks done, answers with a joke or the status, and a way back */
async function closeTasks(sql: Sql, msg: TgMessage, who: Person, ids: string[]): Promise<void> {
  const day = new Date(Date.now() + 5 * 3600_000).toISOString().slice(0, 10)
  const done = await sql<{ id: string; title: string; early: boolean | null }[]>`
    update tasks set status = 'done', completed_by = ${who.id} where id in ${sql(ids)} and status <> 'done'
    returning id, title, (due_date + coalesce(due_time, '23:59')) > (now() at time zone 'Asia/Tashkent') as early`
  if (!done.length) return void (await reply(msg, "Bu vazifa tizimda allaqachon bajarilgan yoki o'chirilgan."))
  const [{ today }] = await sql<{ today: number }[]>`
    select count(*)::int as today from tasks where status = 'done' and completed_by = ${who.id}
      and (completed_at at time zone 'Asia/Tashkent')::date = ${day}::date`
  const joke = today >= 5 && today - done.length < 5 ? FIVE_JOKE : doneJoke(esc(who.full_name.split(" ")[0]), done[0].early, day, done[0].title)
  // A joke stands alone, without the status text (the owner's choice); the button still says the task was closed
  await reply(msg, joke ?? `✅ <b>Bajarildi deb belgilandi</b>\n${done.map((t) => esc(t.title)).join("\n")}`,
    done.map((t, i) => [{ text: done.length === 1 ? "↩️ Hali bajarilmagan" : `↩️ ${i + 1}-si hali bajarilmagan`, callback_data: `tu:${t.id}` }]))
  console.log(`[taskbot] ${who.full_name}: bajarildi — ${done.map((t) => t.title).join(", ")}`)
}

/** Several tasks fit: one button each (callback td:, handleTaskDone) */
const askWhich = (msg: TgMessage, tasks: OpenTask[]) =>
  reply(msg, `👏 Zo'r! Qaysi biri bo'ldi?${tasks.length > PICK_MAX ? `\n<i>Eng eski ${PICK_MAX} tasi ko'rsatildi.</i>` : ""}`,
    tasks.slice(0, PICK_MAX).map((t) => [{ text: `✅ ${t.title.length > 55 ? `${t.title.slice(0, 54)}…` : t.title}`, callback_data: `td:${t.id}` }]))

/** "Bo'ldim" in reply to any of our messages that name tasks: a new task, a reminder, the morning report.
 *  One task fits → closed; several → asked. A reminder's task is closed by its people or an admin; a just-added one by any staff. */
async function doneByReply(sql: Sql, msg: TgMessage, ours: TgMessage): Promise<void> {
  const text = ours.text ?? ""
  const fresh = isConfirmation(text)
  const ids = taskIdsFrom(ours.reply_markup)
  const who = await findStaff(sql, msg.from?.username)
  const found = ids.length ? [] : (await sql<(OpenTask & { status: string })[]>`
    select t.id, t.title, t.status, exists(select 1 from task_assignees a where a.task_id = t.id and a.staff_id = ${who?.id ?? null}) as mine
    from tasks t where btrim(t.title) <> '' and position(btrim(t.title) in ${text}) > 0
    order by t.due_date nulls last, t.created_at desc`).filter((t) => listsTask(text, t.title.trim()))
  if (!ids.length && !found.length) return   // not about a task, or every task in it was deleted
  if (!who) return void (await reply(msg, "Sizni tizimda topa olmadim. Sozlamalar → Profilim'da Telegram username'ingizni kiriting."))
  if (ids.length) return closeTasks(sql, msg, who, ids)

  const open = found.filter((t) => t.status === "todo" || t.status === "in_progress")
  if (!open.length) return void (await reply(msg, "Bu vazifa tizimda allaqachon yopilgan 👌"))
  if (fresh) return closeTasks(sql, msg, who, [...new Map([...open].reverse().map((t) => [t.title, t.id])).values()])
  const mine = open.filter((t) => t.mine)
  const fit = mine.length ? mine : who.admin ? open : []
  if (!fit.length) return void (await reply(msg, "Bu vazifa sizga biriktirilmagan. Uni mas'uli yoki admin yopadi."))
  if (fit.length === 1) return closeTasks(sql, msg, who, [fit[0].id])
  await askWhich(msg, fit)
}

/** A bare "bo'ldim", not a reply: the author's own task(s) reminded about in the last two hours.
 *  In the private chat, with no such reminder, it asks which of the due ones; in a group it stays quiet. */
async function doneAlone(sql: Sql, msg: TgMessage, isPrivate: boolean): Promise<void> {
  const who = await findStaff(sql, msg.from?.username)
  if (!who) return
  const recent = await sql<OpenTask[]>`
    select t.id, t.title, true as mine from tasks t join task_assignees a on a.task_id = t.id and a.staff_id = ${who.id}
    where t.status in ('todo', 'in_progress')
      and exists (select 1 from task_reminders r where r.task_id = t.id and r.sent_at > now() - ${RECENT}::interval)
    order by t.due_date, t.due_time`
  if (recent.length === 1) return closeTasks(sql, msg, who, [recent[0].id])
  if (recent.length) return void (await askWhich(msg, recent))
  if (!isPrivate) return
  const due = await sql<OpenTask[]>`
    select t.id, t.title, true as mine from tasks t join task_assignees a on a.task_id = t.id and a.staff_id = ${who.id}
    where t.status in ('todo', 'in_progress') and t.due_date <= (now() at time zone 'Asia/Tashkent')::date
    order by t.due_date, t.due_time nulls last`
  if (due.length) await askWhich(msg, due)
  else await reply(msg, "Muddati kelgan ochiq vazifangiz yo'q. Bemalol dam oling 😎")
}

/** Groups that hear about tasks at all — a "bo'ldim" there is for us */
const taskChats = async (sql: Sql) =>
  (await Promise.all((["task_bot", "task_reminders", "task_digest"] as const).map((r) => chatsFor(sql, r)))).flat()

export async function handleMessage(sql: Sql, msg: TgMessage, botUsername: string): Promise<void> {
  const raw = (msg.text ?? msg.caption ?? "").trim()
  const replied = msg.reply_to_message
  const asked = taskText(raw, botUsername)
  if (asked === null) {
    const toUs = replied?.from?.username?.toLowerCase() === botUsername.toLowerCase()
    const now = toUs && isNowReply(raw) && aboutTasks(replied?.text)
    if (!now && !(toUs ? isDoneReply(raw) : !replied && isDoneAlone(raw))) return
    if (!(await taskChats(sql)).includes(String(msg.chat.id))) return
    if (now) return void (await reply(msg, NOW_JOKE))
    return toUs ? doneByReply(sql, msg, replied!) : doneAlone(sql, msg, false)
  }
  const { text, context } = taskInput(asked, msg.reply_to_message?.text ?? msg.reply_to_message?.caption ?? null)
  // A bare "/task" in reply to a voice note: the model listens to it
  const voice = text ? null : voiceOf(msg.reply_to_message)
  if (!GEMINI_KEY) return
  if (!(await chatsFor(sql, "task_bot")).includes(String(msg.chat.id))) {
    await reply(msg, "Bu guruhda vazifa qabul qilish o'chirilgan. Yoqish: tizimda Sozlamalar → Integratsiyalar.")
    return
  }

  const staff = await sql<Staff[]>`select id, full_name, nullif(btrim(telegram), '') as telegram, role from profiles where coalesce(is_active, true)`
  const author = staff.find((s) => msg.from?.username && handle(s.telegram) === handle(msg.from.username))
  if (!author) {
    await reply(msg, "Sizni tizimda topa olmadim. Sozlamalar → Profilim'da Telegram username'ingizni kiriting, keyin qayta yozing.")
    return
  }
  if (voice && voice.duration > VOICE_MAX_S) {
    await reply(msg, "🎙 Ovozli xabar 5 daqiqadan uzun. Qisqaroq yuboring yoki vazifani yozib bering.")
    return
  }
  if (!text && !voice) {
    await reply(msg, `Vazifani yozing yoki vazifa yozilgan (yoki ovozli) xabarga javob qilib /task deb yuboring, masalan:\n<i>/vazifa@${botUsername} Resort to'lovlarini qilish, mas'ul @username, ertagacha</i>`)
    return
  }

  const now = new Date(Date.now() + 5 * 3600_000).toISOString()
  const today = now.slice(0, 10)
  const events = await sql<EventCtx[]>`
    select e.id, e.name, (e.date at time zone 'Asia/Tashkent')::date::text as start,
           (e.end_date at time zone 'Asia/Tashkent')::date::text as "end",
           (select array_agg(distinct t.section) from tasks t where t.event_id = e.id and t.section is not null) as sections
    from events e
    where e.date is null or (coalesce(e.end_date, e.date) at time zone 'Asia/Tashkent')::date >= ${today}::date
    order by e.date nulls last`
  const projects = await sql<EventCtx[]>`
    select p.id, p.name, null as start, null as "end", 'project' as kind,
           (select array_agg(distinct t.section) from tasks t where t.project_id = p.id and t.section is not null) as sections
    from task_projects p order by p.name`
  const [group] = await sql<{ project_id: string | null }[]>`select project_id from telegram_groups where chat_id = ${msg.chat.id}`
  const home = projects.find((p) => p.id === group?.project_id) ?? null
  const [{ sections }] = await sql<{ sections: string[] }[]>`
    select coalesce(array_agg(distinct section order by section), '{}') as sections from tasks where section is not null`

  let parsed: Parsed
  try {
    const audio = voice ? await downloadVoice(voice) : null
    parsed = await askGemini(buildPrompt(text || "(ovozli xabar — audio ilova qilingan: eshitib, vazifalarni ajrat)", context, author.full_name, today, now.slice(11, 16), staff, [...events, ...projects], sections), audio)
  } catch (err) {
    console.error(`[taskbot] AI: ${err instanceof Error ? err.message : String(err)}`)
    await reply(msg, "⏳ AI hozir band, vazifani qo'sha olmadim. Bir daqiqadan so'ng qayta yuboring.")
    return
  }

  const tasks = resolveTasks(parsed, staff, [...events, ...projects], sections, home)
  if (!tasks.length) {
    await reply(msg, `🤔 ${esc(parsed.question || "Xabardan vazifani tushuna olmadim.")}\nVazifani aniqroq yozing: nima qilish kerak, kim va qachongacha.`)
    return
  }

  const ids: string[] = []
  await sql.begin(async (tx) => {
    for (const t of tasks) {
      const ev = t.event && t.event.kind !== "project" ? t.event.id : null
      const pr = t.event?.kind === "project" ? t.event.id : null
      const [row] = await tx<{ id: string }[]>`
        insert into tasks (event_id, project_id, section, title, assignee_id, assignee_name, due_date, due_time, created_by, sort_order)
        values (${ev}, ${pr}, ${t.section}, ${t.title}, ${t.assignee_id}, ${t.assignee_name}, ${t.due_date}, ${t.due_time}, ${author.id},
                (select coalesce(max(sort_order), 0) + 1 from tasks where event_id is not distinct from ${ev} and project_id is not distinct from ${pr}))
        returning id`
      ids.push(row.id)
    }
  })

  const undo: Button[][] = ids.map((id, i) => [{ text: ids.length === 1 ? "↩️ Bekor qilish" : `↩️ ${i + 1}-ni bekor qilish`, callback_data: `u:${id}` }])
  const open = tasks[0].event ? `${APP_URL}?event=${tasks[0].event.id}` : `${APP_URL}?event=umumiy`
  await reply(msg, confirmation(tasks, voice ? parsed.transcript?.trim() || null : null), [...undo, [{ text: "Vazifalarni ochish", url: open }]])
  console.log(`[taskbot] ${author.full_name}: ${ids.length} ta vazifa qo'shildi`)
}

async function handleCallback(sql: Sql, cb: TgCallback): Promise<void> {
  const id = cb.data?.startsWith("u:") ? cb.data.slice(2) : null
  if (!id || !cb.message) return void (await tg("answerCallbackQuery", { callback_query_id: cb.id }))
  const [who] = await sql<{ id: string; role: string | null }[]>`
    select id, role from profiles where coalesce(is_active, true) and lower(ltrim(btrim(telegram), '@')) = ${handle(cb.from.username)}`
  const [task] = await sql<{ title: string; created_by: string | null }[]>`select title, created_by from tasks where id = ${id}`
  if (!task) return void (await tg("answerCallbackQuery", { callback_query_id: cb.id, text: "Bu vazifa allaqachon o'chirilgan" }))
  if (!who || (who.id !== task.created_by && who.role !== "admin")) {
    return void (await tg("answerCallbackQuery", { callback_query_id: cb.id, text: "Faqat vazifani qo'shgan odam yoki admin bekor qila oladi", show_alert: true }))
  }
  await sql`delete from tasks where id = ${id}`
  const kb = (cb.message as TgMessage & { reply_markup?: { inline_keyboard: Button[][] } }).reply_markup?.inline_keyboard ?? []
  const left = kb.filter((row) => row[0]?.callback_data !== `u:${id}`)
  await tg("editMessageText", {
    chat_id: cb.message.chat.id, message_id: cb.message.message_id, parse_mode: "HTML", disable_web_page_preview: true,
    text: `${esc(cb.message.text ?? "")}\n\n↩️ <s>${esc(task.title)}</s> — bekor qilindi`,
    reply_markup: { inline_keyboard: left.some((r) => r[0]?.callback_data) ? left : [] },
  })
  await tg("answerCallbackQuery", { callback_query_id: cb.id, text: "Bekor qilindi" })
}

// ─── Private chat: missed calls at once (migration 089) ──────────────────────
// No staff list to pick from (anyone could pick a seller and get clients' numbers): the
// bot knows the person by the Telegram username in Profilim. Sellers and admins only.

interface DmPerson { id: string; full_name: string; missed_dm: boolean; allowed: boolean }

const findDmPerson = async (sql: Sql, username: string | undefined) => (await sql<DmPerson[]>`
  select id, full_name, missed_dm, (role = 'admin' or department = 'sotuv') as allowed from profiles
  where coalesce(is_active, true) and ${handle(username)} <> '' and lower(ltrim(btrim(telegram), '@')) = ${handle(username)}`)[0]

export function dmStatus(name: string, on: boolean): { text: string; buttons: Button[][] } {
  return {
    text: on
      ? `Salom, ${esc(name.split(" ")[0])}.\n\n${DM_TASKS}\n\n🔔 Javobsiz qo'ng'iroqlar shu yerga <b>darhol</b> keladi, kechasi ham.`
      : `Salom, ${esc(name.split(" ")[0])}.\n\n${DM_TASKS}\n\n🔕 Javobsiz qo'ng'iroqlar haqida xabar o'chiq. Yoqsangiz, har bir javobsiz qo'ng'iroq shu yerga darhol keladi.`,
    buttons: [[on ? { text: "O'chirish", callback_data: "dm:off" } : { text: "🔔 Yoqish", callback_data: "dm:on" }]],
  }
}

const DM_UNKNOWN = "Sizni tizimda topa olmadim. Platformada Profilim'ga Telegram username'ingizni yozing, keyin shu yerga /start yuboring."
const DM_DENIED = "Javobsiz qo'ng'iroqlar xabari faqat sotuvchilar va adminlar uchun."
const DM_TASKS = "📋 Sizga biriktirilgan vazifalar (yangi vazifa va muddat eslatmalari) shu yerga keladi."

export async function handlePrivate(sql: Sql, msg: TgMessage): Promise<void> {
  const p = await findDmPerson(sql, msg.from?.username)
  if (!p) return void (await reply(msg, DM_UNKNOWN))
  // every staff member may open it for their tasks (116); the missed-call switch is only for sellers and admins
  await sql`update profiles set telegram_chat_id = ${msg.chat.id} where id = ${p.id}`
  const said = (msg.text ?? "").trim()
  if (isNowReply(said) && aboutTasks(msg.reply_to_message?.text)) return void (await reply(msg, NOW_JOKE))
  if (isDoneReply(said)) return msg.reply_to_message?.text ? doneByReply(sql, msg, msg.reply_to_message) : doneAlone(sql, msg, true)
  if (!p.allowed) return void (await reply(msg, `Salom, ${esc(p.full_name.split(" ")[0])}.\n\n${DM_TASKS}`))
  const s = dmStatus(p.full_name, p.missed_dm)
  await reply(msg, s.text, s.buttons)
}

async function handleDmToggle(sql: Sql, cb: TgCallback & { message: TgMessage }): Promise<void> {
  const p = await findDmPerson(sql, cb.from.username)
  if (!p || !p.allowed) return void (await tg("answerCallbackQuery", { callback_query_id: cb.id, text: p ? DM_DENIED : DM_UNKNOWN, show_alert: true }))
  const on = cb.data === "dm:on"
  await sql`update profiles set missed_dm = ${on}, telegram_chat_id = ${cb.message.chat.id} where id = ${p.id}`
  const s = dmStatus(p.full_name, on)
  await tg("editMessageText", { chat_id: cb.message.chat.id, message_id: cb.message.message_id, parse_mode: "HTML", text: s.text, reply_markup: { inline_keyboard: s.buttons } })
  await tg("answerCallbackQuery", { callback_query_id: cb.id, text: on ? "Yoqildi" : "O'chirildi" })
  console.log(`[taskbot] ${p.full_name}: javobsiz qo'ng'iroq xabari ${on ? "yoqildi" : "o'chirildi"}`)
}

/** "↩️ Hali bajarilmagan" under "Bajarildi deb belgilandi": opens the task again */
export async function handleTaskUndo(sql: Sql, cb: TgCallback & { message: TgMessage }): Promise<void> {
  const id = cb.data!.slice(3)
  const answer = (text: string, alert = false) => tg("answerCallbackQuery", { callback_query_id: cb.id, text, show_alert: alert })
  const who = await findStaff(sql, cb.from.username)
  if (!who) return void (await answer(DM_UNKNOWN, true))
  const [t] = await sql<{ title: string; may: boolean }[]>`
    select t.title, coalesce(t.completed_by = ${who.id}, false) or exists(select 1 from task_assignees a where a.task_id = t.id and a.staff_id = ${who.id}) as may
    from tasks t where t.id = ${id}`
  if (!t) return void (await answer("Bu vazifa o'chirilgan"))
  if (!t.may && !who.admin) return void (await answer("Faqat shu vazifaning mas'ullari yoki admin qaytara oladi", true))
  const [opened] = await sql`update tasks set status = 'todo' where id = ${id} and status = 'done' returning id`
  await tg("editMessageText", { chat_id: cb.message.chat.id, message_id: cb.message.message_id, parse_mode: "HTML", disable_web_page_preview: true,
    text: `${esc(cb.message.text ?? "")}\n\n↩️ ${esc(t.title)} — yana ochiq`, reply_markup: { inline_keyboard: without(cb) } })
  await answer(opened ? "Vazifa yana ochildi" : "O'zgarmadi")
}

/** The message's buttons minus the row just pressed — the other tasks' buttons stay */
const without = (cb: TgCallback & { message: TgMessage }): Button[][] =>
  (cb.message.reply_markup?.inline_keyboard ?? []).filter((row) => !row.some((b) => b.callback_data === cb.data))

/** "✅ Bajarildi" under a task's private message (tasks.ts) or "Qaysi biri bo'ldi?" (askWhich): any person on the task (or an admin) closes it for everyone */
export async function handleTaskDone(sql: Sql, cb: TgCallback & { message: TgMessage }): Promise<void> {
  const id = cb.data!.slice(3)
  const answer = (text: string, alert = false) => tg("answerCallbackQuery", { callback_query_id: cb.id, text, show_alert: alert })
  const [p] = await sql<{ id: string; full_name: string; admin: boolean }[]>`
    select id, full_name, role = 'admin' as admin from profiles
    where coalesce(is_active, true) and ${handle(cb.from.username)} <> '' and lower(ltrim(btrim(telegram), '@')) = ${handle(cb.from.username)}`
  if (!p) return void (await answer(DM_UNKNOWN, true))
  const [t] = await sql<{ title: string; status: string; mine: boolean; by: string | null }[]>`
    select t.title, t.status, exists(select 1 from task_assignees a where a.task_id = t.id and a.staff_id = ${p.id}) as mine, d.full_name as by
    from tasks t left join profiles d on d.id = t.completed_by where t.id = ${id}`
  if (!t) return void (await answer("Bu vazifa o'chirilgan"))
  if (!t.mine && !p.admin) return void (await answer("Faqat shu vazifaning mas'ullari belgilay oladi", true))
  const [done] = await sql<{ title: string }[]>`
    update tasks set status = 'done', completed_by = ${p.id} where id = ${id} and status in ('todo', 'in_progress') returning title`
  const line = done ? `✅ <b>Bajarildi</b> — ${esc(p.full_name)}` : t.status === "done" ? `✅ Allaqachon bajarilgan${t.by ? ` — ${esc(t.by)}` : ""}` : "Bu vazifa yopilgan"
  const kept = without(cb)
  await tg("editMessageText", { chat_id: cb.message.chat.id, message_id: cb.message.message_id, parse_mode: "HTML", disable_web_page_preview: true,
    text: `${esc(cb.message.text ?? "")}\n\n${kept.length ? `${esc(t.title)}: ` : ""}${line}`, reply_markup: { inline_keyboard: kept } })
  await answer(done ? "Bajarildi — hamma mas'ullarda yopildi" : "O'zgarmadi")
  if (done) console.log(`[taskbot] ${p.full_name}: bajarildi — ${done.title}`)
}

// ─── Loop ────────────────────────────────────────────────────────────────────

export async function startTaskBot(sql: Sql): Promise<void> {
  if (!TOKEN) {
    console.log("[taskbot] TELEGRAM_BOT_TOKEN yo'q — bot o'chiq")
    return
  }
  if (!GEMINI_KEY) console.log("[taskbot] GEMINI_API_KEY yo'q — guruhdan vazifa qo'shish o'chiq (guruhlar ro'yxatga olinadi)")
  const me = await tg<{ username: string }>("getMe", {})
  // Command menu in groups: picking it inserts "/vazifa@<bot>", which only this bot receives
  await tg("setMyCommands", { commands: [
    { command: "task", description: "Yangi vazifa qo'shish (Fikr Yetakchilari)" },
    { command: "vazifa", description: "Yangi vazifa qo'shish (Fikr Yetakchilari)" },
  ], scope: { type: "all_group_chats" } })
  // Skip whatever piled up while the bot wasn't listening — never act on old chat
  const backlog = await tg<TgUpdate[]>("getUpdates", { offset: -1, timeout: 0 })
  let offset = backlog.length ? backlog[backlog.length - 1].update_id + 1 : 0
  console.log(`[taskbot] @${me.username} guruhdan vazifa qabul qiladi`)

  void (async () => {
    for (;;) {
      try {
        const updates = await tg<TgUpdate[]>("getUpdates", { offset, timeout: 50, allowed_updates: ["message", "callback_query", "my_chat_member"] })
        for (const u of updates) {
          offset = u.update_id + 1
          try {
            if (u.my_chat_member) {
              const m = u.my_chat_member
              await registerChat(sql, m.chat.id, m.chat.title ?? "", m.new_chat_member.status)
              console.log(`[taskbot] guruh ${m.chat.id} (${m.chat.title ?? ""}): ${m.new_chat_member.status}`)
            } else if (u.message) {
              // private chats have positive ids, groups negative
              if (u.message.chat.id > 0) await handlePrivate(sql, u.message)
              else await handleMessage(sql, u.message, me.username)
            } else if (u.callback_query?.data?.startsWith("td:") && u.callback_query.message) {
              await handleTaskDone(sql, { ...u.callback_query, message: u.callback_query.message })
            } else if (u.callback_query?.data?.startsWith("tu:") && u.callback_query.message) {
              await handleTaskUndo(sql, { ...u.callback_query, message: u.callback_query.message })
            } else if (u.callback_query?.data?.startsWith("dm:") && u.callback_query.message) {
              await handleDmToggle(sql, { ...u.callback_query, message: u.callback_query.message })
            } else if (u.callback_query) await handleCallback(sql, u.callback_query)
          } catch (err) {
            console.error(`[taskbot] #${u.update_id}: ${err instanceof Error ? err.message : String(err)}`)
          }
        }
      } catch (err) {
        console.error(`[taskbot] getUpdates: ${err instanceof Error ? err.message : String(err)}`)
        await new Promise((r) => setTimeout(r, 5_000))
      }
    }
  })()
}
