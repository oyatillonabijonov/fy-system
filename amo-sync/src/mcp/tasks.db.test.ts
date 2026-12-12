import { afterAll, beforeAll, expect, test } from "bun:test"
import { makeAsUser } from "./db"
import { staff, testSql } from "./testdb"
import { callTool, TOOLS } from "./tools"

const asUser = makeAsUser(process.env.TEST_DATABASE_URL ?? "postgres://unused")
const created: string[] = []
const eventId = crypto.randomUUID(), projectId = crypto.randomUUID()
const EXT = `todoist:${crypto.randomUUID()}`
const T = { mine: crypto.randomUUID(), later: crypto.randomUUID(), nodue: crypto.randomUUID(), done: crypto.randomUUID(), failed: crypto.randomUUID(), others: crypto.randomUUID() }
let a = "", b = "", gone = ""

type Task = { id: string; title: string; section: string | null; status: string; due_date: string | null; due_time: string | null
  event: { id: string; name: string } | null; project: { id: string; name: string } | null
  assignee: { id: string; name: string } | null; assigned_by: { id: string; name: string } | null
  updated_at: string; updated_by: { id: string; name: string } | null
  completed_at: string | null; completed_by: { id: string; name: string } | null; last_comment: string | null; external_id: string | null; already_done?: boolean; already_existed?: boolean }
const call = async <D>(uid: string, name: string, args: object) => {
  const r = await callTool(asUser, uid, name, args)
  if (!r.ok) throw new Error(r.error)
  return r.data as D
}
const mine = (uid: string, args: object = {}) => call<{ total: number; tasks: Task[] }>(uid, "my_tasks", args)
const row = async (id: string) => (await testSql!`select status, completed_by, completed_at from public.tasks where id = ${id}`)[0]!

beforeAll(async () => {
  if (!testSql) return
  a = await staff(testSql, {}); b = await staff(testSql, {}); gone = await staff(testSql, { active: false }); created.push(a, b, gone)
  await testSql`insert into public.events (id, name, date) values (${eventId}, 'Vazifa tadbiri', now())`
  await testSql`insert into public.task_projects (id, name) values (${projectId}, ${`Loyiha ${projectId.slice(0, 8)}`})`
  await testSql`insert into public.tasks (id, title, section, status, assignee_id, created_by, event_id, due_date, due_time) values
    (${T.mine}, 'Zalni band qilish', 'Zal', 'in_progress', ${a}, ${b}, ${eventId}, '2031-05-10', '14:30'),
    (${T.later}, 'Keyinroq', null, 'todo', ${a}, ${a}, ${eventId}, '2031-06-01', null),
    (${T.nodue}, 'Muddatsiz', null, 'todo', ${a}, null, null, null, null),
    (${T.done}, 'Bajarilgan', null, 'done', ${a}, ${a}, ${eventId}, '2031-05-11', null),
    (${T.failed}, 'Bajarilmadi', null, 'failed', ${a}, ${a}, ${eventId}, null, null),
    (${T.others}, 'Boshqaniki', null, 'todo', ${b}, ${a}, ${eventId}, '2031-05-10', null)`
  await testSql`insert into public.task_comments (task_id, author_id, body, created_at) values
    (${T.mine}, ${b}, 'eski izoh', now() - interval '1 hour'), (${T.mine}, ${b}, 'oxirgi izoh', now())`
})
afterAll(async () => {
  await asUser.end()
  if (!testSql) return
  await testSql`delete from public.tasks where id in ${testSql(Object.values(T))} or created_by in ${testSql(created)}`
  await testSql`delete from public.task_projects where id = ${projectId}`
  await testSql`delete from public.events where id = ${eventId}`
  await testSql`delete from public.mcp_calls where user_id in ${testSql(created)}`
  await testSql`delete from public.profiles where id in ${testSql(created)}`
  await testSql`delete from auth.users where id in ${testSql(created)}`
})

test.skipIf(!testSql)("my_tasks: the caller's open tasks, nearest deadline first, with event, who assigned and the last comment", async () => {
  const r = await mine(a)
  expect(r.total).toBe(3)
  expect(r.tasks.map((t) => t.id)).toEqual([T.mine, T.later, T.nodue])
  const t = r.tasks[0]!
  expect(t).toMatchObject({ title: "Zalni band qilish", section: "Zal", status: "in_progress", due_date: "2031-05-10", due_time: "14:30",
    event: { id: eventId, name: "Vazifa tadbiri" }, project: null, completed_at: null, completed_by: null, last_comment: "oxirgi izoh" })
  expect(t.assigned_by!.id).toBe(b)
  expect(t.updated_at).toBeTruthy()
  expect(r.tasks[2]).toMatchObject({ event: null, assigned_by: null, due_date: null, last_comment: null })
  expect("total" in t).toBe(false)
})

test.skipIf(!testSql)("my_tasks filters: status, deadline range, updated_since, another person, paging", async () => {
  expect((await mine(a, { status: "done" })).tasks.map((t) => t.id)).toEqual([T.done])
  expect((await mine(a, { status: "all" })).total).toBe(5)
  expect((await mine(a, { due_from: "2031-05-01", due_to: "2031-05-31" })).tasks.map((t) => t.id)).toEqual([T.mine])
  expect((await mine(a, { status: "all", due_from: "2031-05-11" })).tasks.map((t) => t.id)).toEqual([T.done, T.later])
  expect((await mine(a, { updated_since: "2099-01-01T00:00:00+05:00" })).total).toBe(0)
  expect((await mine(a, { updated_since: "2020-01-01T00:00:00Z" })).total).toBe(3)
  expect((await mine(a, { assignee_id: b })).tasks.map((t) => t.id)).toEqual([T.others])
  const page = await mine(a, { limit: 1, offset: 1 })
  expect(page.total).toBe(3)
  expect(page.tasks.map((t) => t.id)).toEqual([T.later])
  const bad = await callTool(asUser, a, "my_tasks", { updated_since: "kecha" })
  expect(bad.ok).toBe(false)
})

test.skipIf(!testSql)("complete_task: done, who and when recorded, gone from the open list; a second call changes nothing", async () => {
  const t = await call<Task>(a, "complete_task", { task_id: T.mine })
  expect(t).toMatchObject({ id: T.mine, status: "done", already_done: false })
  expect(t.completed_by!.id).toBe(a)
  expect(t.completed_at).toBeTruthy()
  expect((await mine(a)).tasks.map((x) => x.id)).toEqual([T.later, T.nodue])
  expect((await mine(a, { status: "done" })).tasks.map((x) => x.id)).toContain(T.mine)
  const first = await row(T.mine)
  const again = await call<Task>(b, "complete_task", { task_id: T.mine })
  expect(again.already_done).toBe(true)
  expect(again.completed_by!.id).toBe(a)
  expect((await row(T.mine)).completed_at).toEqual(first.completed_at)
})

test.skipIf(!testSql)("reopen_task: a done task is open again and nobody is recorded; an open task can't be reopened", async () => {
  const t = await call<Task>(b, "reopen_task", { task_id: T.mine })
  expect(t).toMatchObject({ id: T.mine, status: "todo", completed_at: null, completed_by: null })
  expect((await mine(a)).tasks.map((x) => x.id)).toContain(T.mine)
  const twice = await callTool(asUser, b, "reopen_task", { task_id: T.mine })
  expect(twice).toEqual({ ok: false, error: "Bu vazifa yopilmagan — bajarilgan yoki bajarilmadi deb belgilanmagan (holati: todo)" })
})

test.skipIf(!testSql)("an unknown task is an error; a deactivated staff member changes nothing", async () => {
  expect(await callTool(asUser, a, "complete_task", { task_id: crypto.randomUUID() })).toEqual({ ok: false, error: "Vazifa topilmadi" })
  expect(await callTool(asUser, a, "complete_task", { task_id: "not-a-uuid" })).toMatchObject({ ok: false })
  expect((await callTool(asUser, gone, "complete_task", { task_id: T.later })).ok).toBe(false)
  expect((await callTool(asUser, gone, "reopen_task", { task_id: T.done })).ok).toBe(false)
  expect((await row(T.later)).status).toBe("todo")
  expect((await row(T.done)).status).toBe("done")
  const seen = await callTool(asUser, gone, "my_tasks", { assignee_id: a })
  expect(seen.ok && (seen.data as { total: number }).total).toBeFalsy()
})

test.skipIf(!testSql)("create_task: a title alone is the caller's own open Umumiy task; every field lands, the caller is who assigned it", async () => {
  const t = await call<Task>(a, "create_task", { title: "  Yangi vazifa  " })
  expect(t).toMatchObject({ title: "Yangi vazifa", status: "todo", section: null, due_date: null, due_time: null, event: null, project: null,
    last_comment: null, external_id: null, completed_at: null, already_existed: false })
  expect(t.assigned_by!.id).toBe(a)
  expect((await mine(a)).tasks.map((x) => x.id)).toContain(t.id)

  const full = await call<Task>(a, "create_task", { title: "To'liq", due_date: "2031-07-01", due_time: "09:05", assignee_id: b, event_id: eventId, section: "Zal", comment: "birinchi izoh", external_id: EXT })
  expect(full).toMatchObject({ title: "To'liq", section: "Zal", due_date: "2031-07-01", due_time: "09:05", event: { id: eventId, name: "Vazifa tadbiri" }, project: null,
    last_comment: "birinchi izoh", external_id: EXT, already_existed: false })
  expect(full.assigned_by!.id).toBe(a)
  expect((await mine(b)).tasks.map((x) => x.id)).toContain(full.id)
  expect((await mine(a)).tasks.map((x) => x.id)).not.toContain(full.id)
  const [c] = await testSql!`select author_id from public.task_comments where task_id = ${full.id}`
  expect(c!.author_id).toBe(a)

  const inProject = await call<Task>(a, "create_task", { title: "Loyihada", project_id: projectId })
  expect(inProject).toMatchObject({ event: null, project: { id: projectId } })
  const order = await testSql!`select sort_order from public.tasks where id in ${testSql([t.id, full.id])} order by sort_order`
  expect(order.every((r) => r.sort_order > 0)).toBe(true)
})

test.skipIf(!testSql)("create_task with an external_id that exists returns that task and creates or changes nothing", async () => {
  const again = await call<Task>(b, "create_task", { title: "Boshqa nom", comment: "ikkinchi izoh", external_id: EXT })
  expect(again).toMatchObject({ title: "To'liq", last_comment: "birinchi izoh", external_id: EXT, already_existed: true })
  expect(again.assigned_by!.id).toBe(a)
  const rows = await testSql!`select id, (select count(*)::int from public.task_comments c where c.task_id = t.id) as comments from public.tasks t where external_id = ${EXT}`
  expect(rows).toHaveLength(1)
  expect(rows[0]!.comments).toBe(1)
  const both = await Promise.all([1, 2].map(() => call<Task>(a, "create_task", { title: "Bir vaqtda", external_id: `${EXT}:race` })))
  expect(both[0]!.id).toBe(both[1]!.id)
  expect(both.filter((x) => x.already_existed)).toHaveLength(1)
})

test.skipIf(!testSql)("create_task refuses what the platform would: no title, a time without a date, two homes, unknown ids, a deactivated staff member", async () => {
  const before = (await testSql!`select count(*)::int as n from public.tasks`)[0]!.n
  const bad = (uid: string, args: object) => callTool(asUser, uid, "create_task", args)
  expect((await bad(a, {})).ok).toBe(false)
  expect((await bad(a, { title: "   " })).ok).toBe(false)
  expect((await bad(a, { title: "x", due_time: "25:00", due_date: "2031-07-01" })).ok).toBe(false)
  expect(await bad(a, { title: "x", due_time: "10:00" })).toEqual({ ok: false, error: "due_time faqat due_date bilan beriladi" })
  expect(await bad(a, { title: "x", event_id: eventId, project_id: projectId })).toMatchObject({ ok: false })
  expect(await bad(a, { title: "x", assignee_id: crypto.randomUUID() })).toEqual({ ok: false, error: "Xodim topilmadi (assignee_id)" })
  expect(await bad(a, { title: "x", assignee_id: gone })).toEqual({ ok: false, error: "Xodim topilmadi (assignee_id)" })
  expect(await bad(a, { title: "x", event_id: crypto.randomUUID() })).toEqual({ ok: false, error: "Tadbir topilmadi (event_id)" })
  expect(await bad(a, { title: "x", project_id: crypto.randomUUID() })).toEqual({ ok: false, error: "Loyiha topilmadi (project_id)" })
  expect((await bad(gone, { title: "x" })).ok).toBe(false)
  expect((await testSql!`select count(*)::int as n from public.tasks`)[0]!.n).toBe(before)
})

test.skipIf(!testSql)("update_task: edits only given fields, handles home/due rules, records updated_by, returns my_tasks format", async () => {
  const createdTask = await call<Task>(a, "create_task", {
    title: "Boshlang'ich", due_date: "2031-08-01", due_time: "11:00", assignee_id: a, event_id: eventId, section: "Zal", comment: "izoh-1",
  })

  // Partial update: only title + section change, others stay intact, updated_by = b
  const p1 = await call<Task>(b, "update_task", { task_id: createdTask.id, title: "  Yangilangan  ", section: "Marketing" })
  expect(p1).toMatchObject({
    id: createdTask.id, title: "Yangilangan", section: "Marketing",
    due_date: "2031-08-01", due_time: "11:00",
    event: { id: eventId, name: "Vazifa tadbiri" }, project: null,
    last_comment: "izoh-1",
  })
  expect(p1.assignee!.id).toBe(a)
  expect(p1.updated_by!.id).toBe(b)

  // Move to project (automatically clears event_id) and reassign to b
  const p2 = await call<Task>(a, "update_task", { task_id: createdTask.id, project_id: projectId, assignee_id: b })
  expect(p2).toMatchObject({ event: null, project: { id: projectId }, section: "Marketing" })
  expect(p2.assignee!.id).toBe(b)
  expect(p2.updated_by!.id).toBe(a)

  // Clear project_id & event_id -> Umumiy; clear due_date -> clears due_time too; clear section & assignee_id
  const p3 = await call<Task>(b, "update_task", {
    task_id: createdTask.id, event_id: null, project_id: null, due_date: null, section: null, assignee_id: null,
  })
  expect(p3).toMatchObject({ event: null, project: null, due_date: null, due_time: null, section: null, assignee: null })
  expect(p3.updated_by!.id).toBe(b)

  // Refusals: no fields, due_time without due_date, both homes, invalid ids, inactive user, unknown task
  const bad = (uid: string, args: object) => callTool(asUser, uid, "update_task", args)
  expect((await bad(a, { task_id: createdTask.id })).ok).toBe(false)
  expect(await bad(a, { task_id: createdTask.id, due_time: "10:00" })).toEqual({ ok: false, error: "due_time faqat due_date bilan beriladi" })
  expect(await bad(a, { task_id: createdTask.id, due_date: null, due_time: "10:00" })).toEqual({ ok: false, error: "due_time faqat due_date bilan beriladi" })
  expect((await bad(a, { task_id: createdTask.id, event_id: eventId, project_id: projectId })).ok).toBe(false)
  expect(await bad(a, { task_id: createdTask.id, assignee_id: gone })).toEqual({ ok: false, error: "Xodim topilmadi (assignee_id)" })
  expect(await bad(a, { task_id: createdTask.id, event_id: crypto.randomUUID() })).toEqual({ ok: false, error: "Tadbir topilmadi (event_id)" })
  expect(await bad(a, { task_id: createdTask.id, project_id: crypto.randomUUID() })).toEqual({ ok: false, error: "Loyiha topilmadi (project_id)" })
  expect(await bad(a, { task_id: crypto.randomUUID(), title: "X" })).toEqual({ ok: false, error: "Vazifa topilmadi" })
  expect((await bad(gone, { task_id: createdTask.id, title: "X" })).ok).toBe(false)

  // Nothing changed on refusals
  const after = await call<Task>(b, "update_task", { task_id: createdTask.id, due_date: "2031-09-01", due_time: "15:00" })
  expect(after).toMatchObject({ title: "Yangilangan", due_date: "2031-09-01", due_time: "15:00" })
})

test("there is no tool that deletes a task", () => {
  expect(TOOLS.filter((t) => /task/.test(t.name)).map((t) => t.name).sort()).toEqual(["complete_task", "copy_event_tasks", "create_task", "fail_task", "my_tasks", "reopen_task", "update_task"])
})

test.skipIf(!testSql)("several assignees (116): create with three, each one sees it, any of them closes it for all; update replaces the list", async () => {
  const c = await staff(testSql!, {}); created.push(c)
  type Multi = Task & { assignees: { id: string; name: string }[] }
  const made = await call<Multi>(a, "create_task", { title: "Uchovlon", assignee_ids: [b, a, c], due_date: "2031-07-01" })
  expect(made.assignees.map((p) => p.id)).toEqual([b, a, c])
  expect(made.assignee!.id).toBe(b)   // the first one, for older callers
  for (const uid of [a, b, c]) expect((await mine(uid)).tasks.map((t) => t.id)).toContain(made.id)

  await call(c, "complete_task", { task_id: made.id })
  for (const uid of [a, b, c]) expect((await mine(uid)).tasks.map((t) => t.id)).not.toContain(made.id)
  expect((await row(made.id)).completed_by).toBe(c)
  await call(c, "reopen_task", { task_id: made.id })

  const two = await call<Multi>(a, "update_task", { task_id: made.id, assignee_ids: [c, a] })
  expect(two.assignees.map((p) => p.id)).toEqual([c, a])
  expect((await mine(b)).tasks.map((t) => t.id)).not.toContain(made.id)
  const one = await call<Multi>(a, "update_task", { task_id: made.id, assignee_id: b })   // the old way: one person
  expect(one.assignees.map((p) => p.id)).toEqual([b])

  const six = await callTool(asUser, a, "create_task", { title: "Oltita", assignee_ids: [a, b, c, crypto.randomUUID(), crypto.randomUUID(), crypto.randomUUID()] })
  expect(six.ok).toBe(false)
  const both = await callTool(asUser, a, "update_task", { task_id: made.id, assignee_id: a, assignee_ids: [b] })
  expect(both.ok).toBe(false)
  const ghost = await callTool(asUser, a, "update_task", { task_id: made.id, assignee_ids: [a, gone] })
  expect(ghost).toEqual({ ok: false, error: "Xodim topilmadi (assignee_ids)" })
})

test.skipIf(!testSql)("fail_task: closed as failed with who and when, the reason saved as an Izoh; my_tasks status failed; reopen opens it again", async () => {
  type Failed = Task & { already_failed: boolean }
  const made = await call<Task>(a, "create_task", { title: "Muvaffaqiyatsiz bo'ladigan" })
  const t = await call<Failed>(b, "fail_task", { task_id: made.id, reason: "Guruhda javob berishmadi" })
  expect(t).toMatchObject({ status: "failed", already_failed: false, last_comment: "Bajarilmadi: Guruhda javob berishmadi" })
  expect(t.completed_by!.id).toBe(b)
  expect(t.completed_at).toBeTruthy()
  expect((await mine(a, { status: "failed" })).tasks.map((x) => x.id)).toContain(made.id)
  expect((await mine(a)).tasks.map((x) => x.id)).not.toContain(made.id)

  const again = await call<Failed>(a, "fail_task", { task_id: made.id, reason: "yana" })   // a retry changes nothing
  expect(again).toMatchObject({ already_failed: true, last_comment: "Bajarilmadi: Guruhda javob berishmadi" })
  expect(again.completed_by!.id).toBe(b)

  const open = await call<Task>(a, "reopen_task", { task_id: made.id })
  expect(open).toMatchObject({ status: "todo", completed_at: null, completed_by: null })
  expect(await callTool(asUser, a, "fail_task", { task_id: crypto.randomUUID() })).toEqual({ ok: false, error: "Vazifa topilmadi" })
})
