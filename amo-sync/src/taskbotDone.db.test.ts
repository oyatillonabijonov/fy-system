// "Bo'ldim" in Telegram closes the task (2026-12-28): replies to reminders and the morning report, a bare message after
// a reminder, the way back. Telegram is a recorder (fetch), nothing leaves the machine. Throwaway stand only.
import { afterAll, beforeAll, beforeEach, expect, test } from "bun:test"
import { sometimes } from "./humor"
import { staff, testSql } from "./mcp/testdb"

process.env.TELEGRAM_BOT_TOKEN = "test-token"
const { handleMessage, handlePrivate, handleTaskDone, handleTaskUndo } = await import("./taskbot")
const { weekResults } = await import("./tasks")

const sql = testSql!
const CHAT = -9128001
const BOT = "fymoliyabot"
type Sent = { method: string; text?: string; reply_markup?: { inline_keyboard: { text: string; callback_data?: string }[][] } }
const sent: Sent[] = []
const realFetch = globalThis.fetch
let nuriddin = "", other = ""

const from = (username: string) => ({ id: 1, username })
const msg = (text: string, username: string, replied?: string, chat = CHAT) => ({
  message_id: 2, date: 0, chat: { id: chat }, from: from(username), text,
  ...(replied ? { reply_to_message: { message_id: 1, date: 0, chat: { id: chat }, from: from(BOT), text: replied } } : {}),
})
const press = (data: string, username: string, m: Sent) =>
  ({ id: "c", from: from(username), data, message: { message_id: 3, date: 0, chat: { id: CHAT }, text: "savol", reply_markup: m.reply_markup } })
const task = async (title: string, who = nuriddin, due = "2026-12-25") =>
  (await sql<{ id: string }[]>`insert into public.tasks (title, assignee_id, due_date, due_time) values (${title}, ${who}, ${due}, '19:00') returning id`)[0]!.id
const status = async (id: string) => (await sql<{ status: string; completed_by: string | null }[]>`select status, completed_by from public.tasks where id = ${id}`)[0]!
const reminder = (title: string) => `🔴 Muddati o'tgan\n@nur_test\n${title} · 25-dekabr 19:00 · 3 kun kechikdi\nPodcast`

beforeAll(async () => {
  if (!testSql) return
  globalThis.fetch = (async (url: string, init: { body: string }) => {
    sent.push({ method: url.split("/").pop()!, ...JSON.parse(init.body) })
    return new Response(JSON.stringify({ ok: true, result: {} }))
  }) as unknown as typeof fetch
  nuriddin = await staff(sql, {})
  other = await staff(sql, {})
  await sql`update public.profiles set telegram = '@nur_test', full_name = 'Nuriddin Test' where id = ${nuriddin}`
  await sql`update public.profiles set telegram = 'other_test' where id = ${other}`
  await sql`insert into public.telegram_groups (chat_id, title, task_reminders, task_digest) values (${CHAT}, 'Test', true, true)`
})
beforeEach(async () => { if (testSql) { await sql`delete from public.tasks`; sent.length = 0 } })
afterAll(async () => {
  globalThis.fetch = realFetch
  if (!testSql) return
  await sql`delete from public.tasks`
  await sql`delete from public.telegram_groups where chat_id = ${CHAT}`
  await sql`delete from public.amo_sync_state where key = 'tasks_week_date'`
  for (const id of [nuriddin, other]) { await sql`delete from public.profiles where id = ${id}`; await sql`delete from auth.users where id = ${id}` }
})

test.skipIf(!testSql)("a reply to a reminder closes that task, and the button opens it again", async () => {
  const id = await task("Asaxiy matnlari"), stays = await task("Asaxiy")
  await handleMessage(sql, msg("Qiboganman😅", "Nur_Test", reminder("Asaxiy matnlari")), BOT)
  expect(await status(id)).toEqual({ status: "done", completed_by: nuriddin })
  expect((await status(stays)).status).toBe("todo")
  const undo = sent[0]!.reply_markup!.inline_keyboard[0]![0]!.callback_data!
  await handleTaskUndo(sql, press(undo, "other_test", sent[0]!))
  expect((await status(id)).status).toBe("done")   // not theirs
  await handleTaskUndo(sql, press(undo, "nur_test", sent[0]!))
  expect((await status(id)).status).toBe("todo")
})

test.skipIf(!testSql)("a joke comes alone, the status text only without one; the way back is under both", async () => {
  const day = new Date(Date.now() + 5 * 3600_000).toISOString().slice(0, 10)
  const titles = Array.from({ length: 30 }, (_, i) => `Ish ${i}`)
  const funny = titles.find((t) => sometimes(day, t))!, plain = titles.find((t) => !sometimes(day, t))!
  for (const t of [funny, plain]) { await task(t); await handleMessage(sql, msg("bo'ldim", "nur_test", reminder(t)), BOT) }
  expect(sent[0]!.text).not.toContain("Bajarildi")
  expect(sent[0]!.text).not.toContain(funny)
  expect(sent[1]!.text).toBe(`✅ <b>Bajarildi deb belgilandi</b>\n${plain}`)
  for (const m of sent) expect(m.reply_markup!.inline_keyboard[0]![0]!.callback_data).toStartWith("tu:")
})

test.skipIf(!testSql)("somebody else's task, a promise, and 'hozir qilaman' close nothing", async () => {
  const id = await task("Banner")
  await handleMessage(sql, msg("bo'ldim", "other_test", reminder("Banner")), BOT)
  expect(sent[0]!.text).toContain("biriktirilmagan")
  await handleMessage(sql, msg("ertaga qilaman", "nur_test", reminder("Banner")), BOT)
  expect(sent).toHaveLength(1)
  await handleMessage(sql, msg("hozir qilaman", "nur_test", reminder("Banner")), BOT)
  expect(sent[1]!.text).toContain("Hojimuqonni hozirimi")
  expect((await status(id)).status).toBe("todo")
})

test.skipIf(!testSql)("a reply to the morning report asks which of the author's own tasks, and a press leaves the rest", async () => {
  const a = await task("Banner"), b = await task("Video"), c = await task("Sayt", other)
  const report = "🌅 Xayrli tong! Vazifalar\n\nBugun e'tibor (3)\n@nur_test\n🔴 Banner · 3 kun kechikdi\n🔴 Video · 3 kun kechikdi\n@other_test\n🔴 Sayt · 3 kun kechikdi"
  await handleMessage(sql, msg("bo'ldi", "nur_test", report), BOT)
  const kb = sent[0]!.reply_markup!.inline_keyboard
  expect(kb.map((r) => r[0]!.callback_data).sort()).toEqual([`td:${a}`, `td:${b}`].sort())
  await handleTaskDone(sql, press(`td:${a}`, "nur_test", sent[0]!))
  expect([(await status(a)).status, (await status(b)).status, (await status(c)).status]).toEqual(["done", "todo", "todo"])
  expect(sent.find((m) => m.method === "editMessageText")!.reply_markup!.inline_keyboard.flat().map((x) => x.callback_data)).toEqual([`td:${b}`])
})

test.skipIf(!testSql)("a bare 'bo'ldim' in the group counts only within two hours of the author's reminder", async () => {
  const id = await task("Banner")
  await handleMessage(sql, msg("bo'ldim", "nur_test"), BOT)
  expect(sent).toHaveLength(0)
  await sql`insert into public.task_reminders (task_id, kind, key) values (${id}, 'late', 'k')`
  await handleMessage(sql, msg("bo'ldim", "other_test"), BOT)
  expect((await status(id)).status).toBe("todo")
  await handleMessage(sql, msg("bo'ldim", "nur_test"), BOT)
  expect((await status(id)).status).toBe("done")
})

test.skipIf(!testSql)("in the private chat a bare 'bo'ldim' asks which due task", async () => {
  const id = await task("Banner")
  await handlePrivate(sql, msg("bo'ldim", "nur_test", undefined, 9128002))
  expect(sent[0]!.reply_markup!.inline_keyboard[0]![0]!.callback_data).toBe(`td:${id}`)
})

test.skipIf(!testSql)("a new-task confirmation without its buttons is still closed by any staff member", async () => {
  const id = await task("Banner")
  await handleMessage(sql, msg("tayyor", "other_test", "✅ Vazifa qo'shildi\nBanner\n👤 @nur_test · 📅 25-dekabr"), BOT)
  expect(await status(id)).toEqual({ status: "done", completed_by: other })
})

test.skipIf(!testSql)("Friday evening names the hero and another person as the turtle, once", async () => {
  const id = await task("Yopilgan", nuriddin)
  await sql`update public.tasks set status = 'done' where id = ${id}`
  await sql`update public.tasks set completed_at = '2026-12-31T10:00:00+05:00' where id = ${id}`
  await task("Ochiq", nuriddin); await task("Ochiq 2", other)
  await weekResults(sql, { day: "2026-12-31", hour: 18, minute: 0 })   // Thursday
  expect(sent).toHaveLength(0)
  await weekResults(sql, { day: "2027-01-01", hour: 18, minute: 0 })
  await weekResults(sql, { day: "2027-01-01", hour: 19, minute: 0 })
  expect(sent).toHaveLength(1)
  expect(sent[0]!.text).toContain("qahramoni: @nur_test, 7 kunda 1 ta")
  expect(sent[0]!.text).toContain("toshbaqasi: @other_test, 1 ta")
})
