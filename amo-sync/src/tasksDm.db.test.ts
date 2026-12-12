// Several people on a task (116) in Telegram: every one of them gets the "new task" and the deadline messages.
// Telegram itself is replaced by a recorder (fetch), so nothing leaves the machine. Throwaway stand only.
import { afterAll, beforeAll, expect, test } from "bun:test"
import { staff, testSql } from "./mcp/testdb"

process.env.TELEGRAM_BOT_TOKEN = "test-token"
const { newTaskDms, taskReminders } = await import("./tasks")

const sent: { chat: string; text: string; buttons?: { text: string; callback_data?: string }[][] }[] = []
const realFetch = globalThis.fetch
const people: string[] = []
let boss = "", task = ""
const CHATS = ["9116001", "9116002", "9116003"]

beforeAll(async () => {
  if (!testSql) return
  globalThis.fetch = (async (_url: string, init: { body: string }) => {
    const b = JSON.parse(init.body)
    sent.push({ chat: String(b.chat_id), text: b.text, buttons: b.reply_markup?.inline_keyboard })
    return new Response("{}", { status: 200 })
  }) as unknown as typeof fetch
  boss = await staff(testSql, {})
  for (const [i, chat] of CHATS.entries()) {
    const id = await staff(testSql, {})
    await testSql`update public.profiles set telegram = ${`mas_ul_${i}`}, telegram_chat_id = ${chat} where id = ${id}`
    people.push(id)
  }
  // due 30 minutes from now, Tashkent wall clock → a "muddatga oz qoldi" reminder this minute
  const t = new Date(Date.now() + 5 * 3600_000 + 30 * 60_000).toISOString()
  const [row] = await testSql<{ id: string }[]>`insert into public.tasks (title, assignee_id, created_by, due_date, due_time)
    values ('Uch kishilik vazifa', ${people[0]!}, ${boss}, ${t.slice(0, 10)}, ${t.slice(11, 16)}) returning id`
  task = row!.id
  await testSql`select set_config('request.jwt.claim.sub', ${boss}, false)`
  await testSql`insert into public.task_assignees (task_id, staff_id) values (${task}, ${people[1]!}), (${task}, ${people[2]!})`
})
afterAll(async () => {
  globalThis.fetch = realFetch
  if (!testSql) return
  await testSql`delete from public.tasks where id = ${task}`
  for (const id of [boss, ...people]) {
    await testSql`delete from public.profiles where id = ${id}`
    await testSql`delete from auth.users where id = ${id}`
  }
})

test.skipIf(!testSql)("a new task reaches each of its three people privately, with the Bajarildi button, once", async () => {
  await newTaskDms(testSql!)
  const mine = sent.filter((m) => m.text.includes("Uch kishilik vazifa"))
  expect(mine.map((m) => m.chat).sort()).toEqual(CHATS)
  for (const m of mine) {
    expect(m.text).toContain("Sizga yangi vazifa")
    expect(m.buttons?.[0]?.[0]).toEqual({ text: "✅ Bajarildi", callback_data: `td:${task}` })
  }
  sent.length = 0
  await newTaskDms(testSql!)
  expect(sent.filter((m) => m.text.includes("Uch kishilik vazifa"))).toEqual([])
})

test.skipIf(!testSql)("the deadline reminder reaches all three, and names all three", async () => {
  sent.length = 0
  await taskReminders(testSql!)
  const mine = sent.filter((m) => m.text.includes("Uch kishilik vazifa"))
  expect(mine.map((m) => m.chat).sort()).toEqual(CHATS)
  for (const m of mine) {
    expect(m.text).toContain("Muddatga oz qoldi")
    for (const i of [0, 1, 2]) expect(m.text).toContain(`@mas_ul_${i}`)
  }
})
