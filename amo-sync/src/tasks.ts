// Vazifalar morning report (migration 066): every day at TASKS_DIGEST_HOUR:00
// Tashkent time, one message to the team group —
//   1. per upcoming event (and "Umumiy"): progress bar + done / in progress /
//      not started / failed counts and days left,
//   2. tasks completed yesterday,
//   3. "Bugun e'tibor": open tasks overdue, due today or tomorrow, one quote
//      block per owner, staff @mentioned by profiles.telegram.
// A minute timer checks the clock; amo_sync_state.tasks_digest_date makes it once
// a day (a restart after the hour still sends that day's report).
//
// Reminders (migration 069), on the same timer, only for open tasks with a due date
// AND time: 1 h before, at the time, then once a day at that time while overdue —
// the owner @mentioned. task_reminders records each one so none repeats.
// Each goes to the groups with its switch on (telegram_groups.task_digest /
// .task_reminders, migration 070). A group tied to a project (085, e.g. Podcast)
// hears only about that project's tasks; the others hear everything. Off until
// TELEGRAM_BOT_TOKEN is set.
//
// Several people on a task (116): the morning report lists a task under each of them, a reminder @mentions all
// of them, and everyone who pressed Start in the bot's private chat (profiles.telegram_chat_id) also gets the
// reminder there — plus a "you have a new task" message once per person (task_assignees.dm_sent_at), with a
// "✅ Bajarildi" button (taskbot.ts, callback td:<task id>) that closes the task for everyone.
//
// Birthdays (2026-12-22, profiles.birth_date, set in Hodimlar): at the report's hour the bot congratulates that day's
// people in the groups that hear every project's report, and leaves them out of that day's report and reminders.

//
// Jokes (2026-12-28, humor.ts): now and then a line under an overdue reminder, and Friday evening's hero and turtle.

import type { Sql } from "postgres"
import { buildWeek, lateJoke } from "./humor"

const TOKEN = process.env.TELEGRAM_BOT_TOKEN ?? ""
const HOUR = Number(process.env.TASKS_DIGEST_HOUR ?? "9")
const WEEK_HOUR = 18      // Friday's hero and turtle
const LIMIT = 3900        // Telegram caps a message at 4096 chars
const YESTERDAY_MAX = 10  // "Kecha bajarildi" list length

export interface EventStat {
  name: string | null     // null = "Umumiy"
  start: string | null    // YYYY-MM-DD, Tashkent
  done: number; in_progress: number; todo: number; failed: number
}
export interface DoneRow { title: string; owner: string | null; telegram: string | null }
export interface DueRow { id?: string; title: string; due: string; time?: string | null; owner: string | null; telegram: string | null }

const esc = (s: string) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
const MONTHS = ["yanvar", "fevral", "mart", "aprel", "may", "iyun", "iyul", "avgust", "sentyabr", "oktyabr", "noyabr", "dekabr"]
const dayLabel = (d: string) => `${Number(d.slice(8, 10))}-${MONTHS[Number(d.slice(5, 7)) - 1]}`
const days = (from: string, to: string) => Math.round((Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / 86_400_000)
const who = (r: { owner: string | null; telegram: string | null }) =>
  r.telegram ? esc(r.telegram.startsWith("@") ? r.telegram : `@${r.telegram}`) : `<b>${esc(r.owner ?? "Mas'ul belgilanmagan")}</b>`
const bar = (done: number, total: number) => {
  const n = total ? Math.round((done / total) * 10) : 0
  return `<code>${"▰".repeat(n)}${"▱".repeat(10 - n)}</code> ${total ? Math.round((done / total) * 100) : 0}%`
}

/** Tashkent calendar day, hour and minute of day, without depending on the container's timezone */
function tashkentNow(): { day: string; hour: number; minute: number } {
  const t = new Date(Date.now() + 5 * 3600_000)
  return { day: t.toISOString().slice(0, 10), hour: t.getUTCHours(), minute: t.getUTCHours() * 60 + t.getUTCMinutes() }
}

/** The MM-DD birth dates celebrated on a day; 29 February on the 28th when the year has none */
export function birthdayKeys(day: string): string[] {
  const md = day.slice(5), leap = new Date(`${day.slice(0, 4)}-02-29T00:00:00Z`).getUTCDate() === 29
  return md === "02-28" && !leap ? [md, "02-29"] : [md]
}

export const buildBirthday = (people: { owner: string | null; telegram: string | null }[]): string =>
  `🎂 <b>Tug'ilgan kuningiz muborak</b>, ${people.map(who).join(", ")}!\n\nJamoa nomidan chin dildan tabriklaymiz 🎉\n\n` +
  `🎁 Tizimdan sovg'a: siz bugun vazifalardan <b>ozodsiz</b>, eslatma ham yubormayman.\n\n` +
  `Bugungi yagona vazifangiz: tortni kesish. Muddati: bugun, kechikish mumkin emas! 🍰`

const SOON_MIN = 60   // "muddatga oz qoldi" — this long before the due time

export type ReminderKind = "soon" | "due" | "late"
export interface Person { owner: string | null; telegram: string | null; chat?: string | null }
export interface ReminderRow { id: string; title: string; due: string; time: string; owner: string | null; telegram: string | null; event: string | null; section: string | null; project_id?: string | null; people?: Person[] }

/** Which reminder a task is due for right now (day + minute of day, Tashkent), with its once-only key */
export function reminderFor(day: string, minute: number, due: string, time: string): { kind: ReminderKind; key: string } | null {
  const at = Number(time.slice(0, 2)) * 60 + Number(time.slice(3, 5))
  const moment = `${due} ${time.slice(0, 5)}`
  const d = days(due, day)                       // days since the due day
  const left = at - minute - d * 1440            // minutes until the due moment
  if (left > 0) return left <= SOON_MIN ? { kind: "soon", key: moment } : null
  if (d === 0) return { kind: "due", key: moment }
  return minute >= at ? { kind: "late", key: day } : null
}

const HEAD: Record<ReminderKind, string> = { soon: "⏰ <b>Muddatga oz qoldi</b>", due: "🔔 <b>Vazifa vaqti keldi</b>", late: "🔴 <b>Muddati o'tgan</b>" }

/** One message per tick: a heading per kind, one quote block per task */
export function buildReminders(day: string, items: { row: ReminderRow; kind: ReminderKind }[]): string {
  const out: string[] = []
  for (const kind of ["late", "due", "soon"] as ReminderKind[]) {
    const list = items.filter((i) => i.kind === kind)
    if (!list.length) continue
    out.push(HEAD[kind])
    for (const { row: r } of list) {
      const at = r.time.slice(0, 5)
      const late = days(r.due, day)
      const when = kind === "late" ? `${dayLabel(r.due)} ${at} · ${late} kun kechikdi` : `${r.due === day ? "bugun" : dayLabel(r.due)} ${at}`
      const where = r.event ? `\n${esc(r.event)}${r.section ? ` › ${esc(r.section)}` : ""}` : ""
      out.push(`<blockquote>${r.people?.length ? r.people.map(who).join(", ") : who(r)}\n${esc(r.title)} · ${when}${where}</blockquote>`)
    }
  }
  const late = items.filter((i) => i.kind === "late").map((i) => i.row).sort((a, b) => (a.due < b.due ? -1 : 1))[0]
  const joke = late && lateJoke(days(late.due, day), day, late.title, [late.owner, ...(late.people ?? []).map((p) => p.owner)])
  if (joke) out.push(`<i>${joke}</i>`)
  if (items.some((i) => i.kind !== "soon")) out.push("Bo'lgan bo'lsa, shu xabarga javob qilib «bo'ldim» deb yozing, o'zim yopib qo'yaman.")
  return out.join("\n")
}

/** The report, split between blocks if it outgrows one message */
export function buildDigest(today: string, events: EventStat[], yesterday: DoneRow[], due: DueRow[]): string[] {
  const blocks: string[] = [`🌅 <b>Xayrli tong! Vazifalar — ${dayLabel(today)}</b>`]

  for (const e of events) {
    const total = e.done + e.in_progress + e.todo + e.failed
    const left = e.start ? days(today, e.start) : null
    const when = left === null ? "" : left > 0 ? ` · ${left} kun qoldi` : left === 0 ? " · bugun" : " · davom etmoqda"
    blocks.push(
      `📌 <b>${esc(e.name ?? "Umumiy vazifalar")}</b>${when}\n${bar(e.done, total)}\n` +
      `✅ ${e.done} bajarildi · 🔄 ${e.in_progress} jarayonda\n⏳ ${e.todo} boshlanmagan · ❌ ${e.failed} bajarilmadi`,
    )
  }

  if (yesterday.length) {
    const more = yesterday.length > YESTERDAY_MAX ? `\n… yana ${yesterday.length - YESTERDAY_MAX} ta` : ""
    blocks.push(`<b>Kecha bajarildi (${yesterday.length})</b>\n` +
      yesterday.slice(0, YESTERDAY_MAX).map((r) => `✅ ${esc(r.title)} — ${who(r)}`).join("\n") + more)
  }

  if (due.length) {
    const byOwner = new Map<string, DueRow[]>()
    for (const r of due) byOwner.set(who(r), [...(byOwner.get(who(r)) ?? []), r])
    const line = (r: DueRow) => {
      const late = days(r.due, today)
      const at = r.time ? ` ${r.time.slice(0, 5)}` : ""
      return late > 0 ? `🔴 ${esc(r.title)} · ${late} kun kechikdi` : late === 0 ? `🟡 ${esc(r.title)} · bugun${at}` : `🔵 ${esc(r.title)} · ertaga${at}`
    }
    blocks.push(`<b>Bugun e'tibor (${new Set(due.map((r) => r.id ?? r)).size})</b>`)
    for (const [name, list] of byOwner) blocks.push(`<blockquote>${name}\n${list.map(line).join("\n")}</blockquote>`)
  } else {
    blocks.push("👌 Bugun va ertaga muddati tugaydigan vazifa yo'q")
  }

  // Header + blocks joined by blank lines; a new message starts between blocks.
  // (A quote block right after another needs no blank line — Telegram spaces them.)
  const out: string[] = []
  let cur = ""
  for (const b of blocks) {
    const sep = cur === "" ? "" : b.startsWith("<blockquote>") ? "\n" : "\n\n"
    if (cur && cur.length + sep.length + b.length > LIMIT) { out.push(cur); cur = b } else cur += sep + b
  }
  out.push(cur)
  return out
}

/** What a group should hear: its own project's rows, or everything (scope null) */
export function forScope<T extends { project_id: string | null }>(rows: T[], scope: string | null): T[] {
  return scope ? rows.filter((r) => r.project_id === scope) : rows
}

/** Groups with a switch on, bunched by the project they follow (null = everything) */
async function groupsBy(sql: Sql, role: "task_digest" | "task_reminders"): Promise<Map<string | null, string[]>> {
  const rows = await sql<{ chat_id: string; project_id: string | null }[]>`
    select chat_id::text as chat_id, project_id from telegram_groups where ${sql(role)} = true`
  const out = new Map<string | null, string[]>()
  for (const r of rows) out.set(r.project_id, [...(out.get(r.project_id) ?? []), r.chat_id])
  return out
}

type Button = { text: string; callback_data?: string; url?: string }
const APP_URL = "https://app.fikryetakchilari.uz/vazifalar"
/** The private message's buttons: close it for everyone, or open the list */
const taskButtons = (id: string): Button[][] => [[{ text: "✅ Bajarildi", callback_data: `td:${id}` }, { text: "Ochish", url: `${APP_URL}?tab=mine` }]]

async function send(chat: string, text: string, buttons?: Button[][]): Promise<void> {
  const res = await fetch(`https://api.telegram.org/bot${TOKEN}/sendMessage`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ chat_id: chat, text, parse_mode: "HTML", disable_web_page_preview: true, ...(buttons ? { reply_markup: { inline_keyboard: buttons } } : {}) }),
  })
  if (!res.ok) throw new Error(`Telegram ${res.status}: ${(await res.text()).slice(0, 200)}`)
}

/** Every message to every chat; one group failing doesn't stop the others. Returns how many chats got it all. */
async function sendAll(chats: string[], texts: string[]): Promise<number> {
  let ok = 0
  for (const chat of chats) {
    try {
      for (const t of texts) await send(chat, t)
      ok++
    } catch (err) {
      console.error(`[tasks] ${chat}: ${err instanceof Error ? err.message : String(err)}`)
    }
  }
  return ok
}

let busy = false

export async function taskDigest(sql: Sql, { day, hour } = tashkentNow()): Promise<void> {
  if (hour < HOUR || busy) return
  busy = true
  try {
    const [last] = await sql<{ value: string | null }[]>`select value from amo_sync_state where key = 'tasks_digest_date'`
    if (last?.value === day) return

    let sent = 0
    for (const [scope, chats] of await groupsBy(sql, "task_digest")) {
      // Events not over yet (or undated), projects, and the general tasks — or just the group's project
      const events = await sql<EventStat[]>`
        select coalesce(e.name, pr.name) as name, (e.date at time zone 'Asia/Tashkent')::date::text as start,
               count(*) filter (where t.status = 'done')::int        as done,
               count(*) filter (where t.status = 'in_progress')::int as in_progress,
               count(*) filter (where t.status = 'todo')::int        as todo,
               count(*) filter (where t.status = 'failed')::int      as failed
        from tasks t left join events e on e.id = t.event_id left join task_projects pr on pr.id = t.project_id
        where (${scope}::uuid is null or t.project_id = ${scope}::uuid)
          and (e.id is null or e.date is null
               or (coalesce(e.end_date, e.date) at time zone 'Asia/Tashkent')::date >= ${day}::date)
        group by e.id, e.name, e.date, pr.id, pr.name
        order by e.date nulls last, pr.name nulls last`
      const yesterday = await sql<DoneRow[]>`
        select t.title, coalesce(p.full_name, t.assignee_name) as owner, nullif(btrim(p.telegram), '') as telegram
        from tasks t left join profiles p on p.id = t.assignee_id
        where t.status = 'done' and (t.completed_at at time zone 'Asia/Tashkent')::date = ${day}::date - 1
          and (${scope}::uuid is null or t.project_id = ${scope}::uuid)
        order by t.completed_at`
      const due = await sql<DueRow[]>`
        select t.id, t.title, t.due_date::text as due, t.due_time::text as time, coalesce(p.full_name, t.assignee_name) as owner,
               nullif(btrim(p.telegram), '') as telegram
        from tasks t left join task_assignees a on a.task_id = t.id left join profiles p on p.id = a.staff_id
        where t.status in ('todo', 'in_progress') and t.due_date <= ${day}::date + 1
          and (${scope}::uuid is null or t.project_id = ${scope}::uuid)
          and (p.birth_date is null or to_char(p.birth_date, 'MM-DD') <> all(${birthdayKeys(day)}))   -- their day off
        order by owner nulls last, t.due_date, t.due_time nulls last, t.sort_order`
      // ponytail: a group that fails here misses that day's report (logged) — the others still get theirs
      if (events.length) sent += await sendAll(chats, buildDigest(day, events, yesterday, due))
    }

    await sql`insert into amo_sync_state (key, value, updated_at) values ('tasks_digest_date', ${day}, now())
              on conflict (key) do update set value = excluded.value, updated_at = now()`
    console.log(`[tasks] ${day}: hisobot ${sent} ta guruhga yuborildi`)
  } catch (err) {
    console.error(`[tasks] hisobot: ${err instanceof Error ? err.message : String(err)}`)
  } finally {
    busy = false
  }
}

let greeting = false

/** Once a day at the report's hour. The day is marked even when nobody has a birthday, so a birth date typed in later
 *  that day greets nobody a second time. */
export async function birthdays(sql: Sql, { day, hour } = tashkentNow()): Promise<void> {
  if (hour < HOUR || greeting) return
  greeting = true
  try {
    const [last] = await sql<{ value: string | null }[]>`select value from amo_sync_state where key = 'birthday_date'`
    if (last?.value === day) return
    const people = await sql<{ owner: string; telegram: string | null }[]>`
      select full_name as owner, nullif(btrim(telegram), '') as telegram from profiles
      where is_active is distinct from false and to_char(birth_date, 'MM-DD') = any(${birthdayKeys(day)}) order by full_name`
    const chats = (await groupsBy(sql, "task_digest")).get(null) ?? []
    if (people.length && chats.length && !(await sendAll(chats, [buildBirthday(people)]))) return   // Telegram is down: the next minute tries again
    await sql`insert into amo_sync_state (key, value, updated_at) values ('birthday_date', ${day}, now())
              on conflict (key) do update set value = excluded.value, updated_at = now()`
    if (people.length) console.log(`[tasks] tug'ilgan kun: ${people.map((p) => p.owner).join(", ")}`)
  } catch (err) {
    console.error(`[tasks] tug'ilgan kun: ${err instanceof Error ? err.message : String(err)}`)
  } finally {
    greeting = false
  }
}

let joking = false

/** Friday evening, once, to the groups that hear every project's report: who closed the most in 7 days, and who (another
 *  person, no birthday today) has the most overdue tasks */
export async function weekResults(sql: Sql, { day, hour } = tashkentNow()): Promise<void> {
  if (hour < WEEK_HOUR || joking || new Date(`${day}T00:00:00Z`).getUTCDay() !== 5) return
  joking = true
  try {
    const [last] = await sql<{ value: string | null }[]>`select value from amo_sync_state where key = 'tasks_week_date'`
    if (last?.value === day) return
    const [hero] = await sql<{ id: string; owner: string; telegram: string | null; n: number }[]>`
      select p.id, p.full_name as owner, nullif(btrim(p.telegram), '') as telegram, count(*)::int as n
      from tasks t join task_assignees a on a.task_id = t.id join profiles p on p.id = a.staff_id
      where t.status = 'done' and (t.completed_at at time zone 'Asia/Tashkent')::date > ${day}::date - 7
        and p.is_active is distinct from false
      group by p.id order by n desc, p.full_name limit 1`
    const [turtle] = await sql<{ owner: string; telegram: string | null; n: number }[]>`
      select p.full_name as owner, nullif(btrim(p.telegram), '') as telegram, count(*)::int as n
      from tasks t join task_assignees a on a.task_id = t.id join profiles p on p.id = a.staff_id
      where t.status in ('todo', 'in_progress') and t.due_date < ${day}::date
        and p.is_active is distinct from false and p.id is distinct from ${hero?.id ?? null}::uuid
        and (p.birth_date is null or to_char(p.birth_date, 'MM-DD') <> all(${birthdayKeys(day)}))
      group by p.id order by n desc, min(t.due_date), p.full_name limit 1`
    const text = buildWeek(hero ? { name: who(hero), done: hero.n } : null, turtle ? { name: who(turtle), overdue: turtle.n } : null)
    const chats = (await groupsBy(sql, "task_digest")).get(null) ?? []
    if (text && chats.length && !(await sendAll(chats, [text]))) return   // Telegram is down: the next minute tries again
    await sql`insert into amo_sync_state (key, value, updated_at) values ('tasks_week_date', ${day}, now())
              on conflict (key) do update set value = excluded.value, updated_at = now()`
  } catch (err) {
    console.error(`[tasks] hafta yakuni: ${err instanceof Error ? err.message : String(err)}`)
  } finally {
    joking = false
  }
}

let reminding = false

export async function taskReminders(sql: Sql): Promise<void> {
  if (reminding) return
  reminding = true
  try {
    const groups = await groupsBy(sql, "task_reminders")
    const { day, minute } = tashkentNow()
    const off = birthdayKeys(day)
    const rows = await sql<ReminderRow[]>`
      select t.id, t.title, t.due_date::text as due, t.due_time::text as time,
             coalesce(p.full_name, t.assignee_name) as owner, nullif(btrim(p.telegram), '') as telegram,
             coalesce(e.name, pr.name) as event, t.section, t.project_id,
             coalesce((select json_agg(json_build_object('owner', q.full_name, 'telegram', nullif(btrim(q.telegram), ''), 'chat', q.telegram_chat_id::text)
                                order by a.staff_id = t.assignee_id desc, a.created_at)
                       from task_assignees a join profiles q on q.id = a.staff_id where a.task_id = t.id
                         and (q.birth_date is null or to_char(q.birth_date, 'MM-DD') <> all(${off}))), '[]') as people
      from tasks t left join profiles p on p.id = t.assignee_id left join events e on e.id = t.event_id
           left join task_projects pr on pr.id = t.project_id
      where t.status in ('todo', 'in_progress') and t.due_time is not null and t.due_date <= ${day}::date + 1
        -- everyone on it has a birthday today: silent (not claimed, so an open one is "late" tomorrow)
        and (not exists (select 1 from task_assignees a where a.task_id = t.id)
             or exists (select 1 from task_assignees a join profiles q on q.id = a.staff_id
                        where a.task_id = t.id and (q.birth_date is null or to_char(q.birth_date, 'MM-DD') <> all(${off}))))
      order by t.due_date, t.due_time`
    if (!groups.size && !rows.some((r) => r.people?.some((p) => p.chat))) return
    const items: { row: ReminderRow; kind: ReminderKind; key: string }[] = []
    for (const row of rows) {
      const r = reminderFor(day, minute, row.due, row.time)
      if (!r) continue
      // claim first: a reminder already recorded is skipped
      const [won] = await sql`insert into task_reminders (task_id, kind, key) values (${row.id}, ${r.kind}, ${r.key})
                              on conflict do nothing returning task_id`
      if (won) items.push({ row, ...r })
    }
    if (!items.length) return
    let reached = 0
    for (const [scope, chats] of groups) {
      const mine = items.filter((i) => !scope || i.row.project_id === scope)
      if (mine.length) reached += await sendAll(chats, [buildReminders(day, mine)])
    }
    // every person on the task who opened the bot's private chat, one message per task with its button
    for (const i of items) {
      for (const p of i.row.people ?? []) {
        if (!p.chat) continue
        try { await send(p.chat, buildReminders(day, [i]), taskButtons(i.row.id)); reached++ }
        catch (err) { console.error(`[tasks] eslatma ${p.owner}: ${err instanceof Error ? err.message : String(err)}`) }
      }
    }
    if (!reached) {
      // reached no group — release the claims so the next minute retries
      for (const i of items) await sql`delete from task_reminders where task_id = ${i.row.id} and kind = ${i.kind} and key = ${i.key}`
      return
    }
    console.log(`[tasks] eslatma: ${items.map((i) => `${i.kind}:${i.row.title}`).join(", ")}`)
  } catch (err) {
    console.error(`[tasks] eslatma: ${err instanceof Error ? err.message : String(err)}`)
  } finally {
    reminding = false
  }
}

let announcing = false

/** "You have a new task": once per person put on a task (116), to those who opened the bot's private chat.
 *  Not to whoever made the task for themselves, not for a task already closed, not for one waiting over a day. */
export async function newTaskDms(sql: Sql): Promise<void> {
  if (announcing) return
  announcing = true
  try {
    // claim first (dm_sent_at), so an overlapping tick or a restart can't send twice
    // ponytail: a message that fails to send is logged, not retried
    const rows = await sql<{ id: string; chat: string | null; mine: boolean; open: boolean; fresh: boolean; title: string; due: string | null; time: string | null; place: string | null; section: string | null; by: string | null; people: string[] }[]>`
      with claimed as (
        update task_assignees set dm_sent_at = now() where dm_sent_at is null returning task_id, staff_id, created_at)
      select t.id, p.telegram_chat_id::text as chat, c.staff_id = t.created_by as mine, t.status in ('todo', 'in_progress') as open,
             c.created_at > now() - interval '1 day' as fresh, t.title, t.due_date::text as due, t.due_time::text as time,
             coalesce(e.name, pr.name) as place, t.section, cb.full_name as by,
             (select array_agg(q.full_name order by a.created_at) from task_assignees a join profiles q on q.id = a.staff_id
              where a.task_id = t.id and a.staff_id <> c.staff_id) as people
      from claimed c join tasks t on t.id = c.task_id join profiles p on p.id = c.staff_id
        left join events e on e.id = t.event_id left join task_projects pr on pr.id = t.project_id
        left join profiles cb on cb.id = t.created_by`
    for (const r of rows) {
      if (!r.chat || r.mine || !r.open || !r.fresh) continue
      const due = r.due ? `\n🗓 ${dayLabel(r.due)}${r.time ? ` ${r.time.slice(0, 5)}` : ""}` : ""
      const where = r.place ? `\n📁 ${esc(r.place)}${r.section ? ` › ${esc(r.section)}` : ""}` : ""
      const with_ = r.people?.length ? `\n👥 Birga: ${esc(r.people.join(", "))}` : ""
      const text = `📌 <b>Sizga yangi vazifa</b>\n<blockquote>${esc(r.title)}${due}${where}${with_}</blockquote>${r.by ? `\nQo'ydi: ${esc(r.by)}` : ""}`
      try { await send(r.chat, text, taskButtons(r.id)) }
      catch (err) { console.error(`[tasks] yangi vazifa xabari: ${err instanceof Error ? err.message : String(err)}`) }
    }
  } catch (err) {
    console.error(`[tasks] yangi vazifa xabari: ${err instanceof Error ? err.message : String(err)}`)
  } finally {
    announcing = false
  }
}

/** Minute timer, alongside the sync loop */
export function startTaskDigest(sql: Sql): void {
  if (!TOKEN) {
    console.log("[tasks] TELEGRAM_BOT_TOKEN yo'q — vazifalar hisoboti o'chiq")
    return
  }
  const tick = () => { void birthdays(sql); void taskDigest(sql); void weekResults(sql); void taskReminders(sql); void newTaskDms(sql) }
  setInterval(tick, 60_000)
  tick()
  console.log(`[tasks] vazifalar hisoboti yoqildi (har kuni ${HOUR}:00) va muddat eslatmalari`)
}
