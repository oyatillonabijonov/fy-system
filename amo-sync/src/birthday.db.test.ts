// A staff birthday: one greeting in the group that hears everything, no reminder and no line in the report for that person.
// Telegram is a recorder (fetch), nothing leaves the machine. Throwaway stand only.
import { afterAll, beforeAll, beforeEach, expect, test } from "bun:test"
import { staff, testSql as sql } from "./mcp/testdb"

process.env.TELEGRAM_BOT_TOKEN = "test-token"
const { birthdays, taskDigest, taskReminders } = await import("./tasks")

const run = sql ? test : test.skip
const realFetch = globalThis.fetch
let sent: { chat: string; text: string }[] = []
let born = "", other = "", project = "", fail = false
const ALL = "-9117001", PROJECT = "-9117002"
const local = new Date(Date.now() + 5 * 3600_000)
const day = local.toISOString().slice(0, 10)
const soon = new Date(local.getTime() + 30 * 60_000).toISOString()   // a "muddatga oz qoldi" this minute
const clear = () => sql!`delete from amo_sync_state where key in ('birthday_date', 'tasks_digest_date')`

beforeAll(async () => {
  if (!sql) return
  globalThis.fetch = (async (_u: string, init: { body: string }) => {
    const b = JSON.parse(init.body)
    if (fail) return new Response("{}", { status: 500 })
    sent.push({ chat: String(b.chat_id), text: b.text })
    return new Response("{}", { status: 200 })
  }) as unknown as typeof fetch
  born = await staff(sql, {}); other = await staff(sql, {})
  await sql`update profiles set telegram = 'tugilgan', telegram_chat_id = '9117003', birth_date = ${`1995-${day.slice(5) === "02-29" ? "02-28" : day.slice(5)}`} where id = ${born}`
  await sql`update profiles set telegram = 'boshqa' where id = ${other}`
  ;[{ id: project }] = await sql<{ id: string }[]>`insert into task_projects (name) values ('Tug T') returning id`
  await sql`insert into telegram_groups (chat_id, title, task_digest, task_reminders, project_id) values (${ALL}, 'hamma', true, true, null), (${PROJECT}, 'loyiha', true, true, ${project})`
  const add = (title: string, who: string) => sql!<{ id: string }[]>`insert into tasks (title, assignee_id, due_date, due_time) values (${title}, ${who}, ${soon.slice(0, 10)}, ${soon.slice(11, 16)}) returning id`
  await add("TUG yolgiz", born)
  const [both] = await add("TUG birga", born)
  await sql`insert into task_assignees (task_id, staff_id) values (${both!.id}, ${other})`
  await add("TUG boshqaniki", other)
})
beforeEach(async () => { sent = []; fail = false; if (sql) await clear() })
afterAll(async () => {
  globalThis.fetch = realFetch
  if (!sql) return
  await clear()
  await sql`delete from tasks where title like 'TUG %'`
  await sql`delete from telegram_groups where chat_id in (${ALL}, ${PROJECT})`
  await sql`delete from task_projects where id = ${project}`
  for (const id of [born, other]) { await sql`delete from profiles where id = ${id}`; await sql`delete from auth.users where id = ${id}` }
})

run("greeted once, after the hour, only in the group that hears everything", async () => {
  await birthdays(sql!, { day, hour: 8, minute: 480 })
  expect(sent).toEqual([])
  await birthdays(sql!, { day, hour: 9, minute: 540 })
  await birthdays(sql!, { day, hour: 9, minute: 541 })
  expect(sent.map((m) => m.chat)).toEqual([ALL])
  expect(sent[0]!.text).toContain("@tugilgan")
  expect(sent[0]!.text).not.toContain("@boshqa")
})

run("Telegram down: tried again; a day without birthdays says nothing and is closed for that day", async () => {
  fail = true
  await birthdays(sql!, { day, hour: 9, minute: 540 })
  fail = false
  await birthdays(sql!, { day, hour: 9, minute: 541 })
  expect(sent).toHaveLength(1)
  sent = []
  const quiet = day.slice(5) === "07-07" ? "2031-08-08" : "2031-07-07"
  await birthdays(sql!, { day: quiet, hour: 9, minute: 540 })
  expect(sent).toEqual([])
  expect((await sql!`select value from amo_sync_state where key = 'birthday_date'`)[0]!.value).toBe(quiet)
})

run("no reminder for the person's own task; a shared one goes to the others and doesn't name them", async () => {
  await taskReminders(sql!)
  const text = sent.map((m) => m.text).join("\n")
  expect(text).toContain("TUG birga")
  expect(text).toContain("TUG boshqaniki")
  expect(text).not.toContain("TUG yolgiz")
  expect(text).not.toContain("@tugilgan")
  expect(sent.some((m) => m.chat === "9117003")).toBe(false)
})

run("the morning report leaves them out, the others stay", async () => {
  await taskDigest(sql!, { day, hour: 9, minute: 540 })
  const text = sent.filter((m) => m.chat === ALL).map((m) => m.text).join("\n")
  expect(text).toContain("TUG boshqaniki")
  expect(text).toContain("TUG birga")
  expect(text).not.toContain("TUG yolgiz")
  expect(text).not.toContain("@tugilgan")
})
