import type { SupabaseClient } from "@supabase/supabase-js"
import { supabase } from "../client"

// ponytail: untyped client until `bun run gen:types` picks up migration 066
// (same trick as tariffs.ts); drop the cast once types.ts is regenerated.
const db = supabase as unknown as SupabaseClient

export type TaskStatus = "todo" | "in_progress" | "done" | "failed"

export const TASK_STATUSES: { id: TaskStatus; label: string }[] = [
  { id: "todo", label: "Boshlanmagan" },
  { id: "in_progress", label: "Jarayonda" },
  { id: "done", label: "Bajarildi" },
  { id: "failed", label: "Bajarilmadi" },
]

export interface Task {
  id: string
  event_id: string | null        // event_id and project_id both null = "Umumiy"
  project_id: string | null      // a standing project (085, Podcast …), never together with event_id
  section: string | null         // bo'lim
  title: string
  status: TaskStatus
  assignee_id: string | null     // the first of the staff people (116)…
  assignee_name: string | null   // …or an outside person ("Hikmat aka")
  due_date: string | null        // YYYY-MM-DD
  due_time: string | null        // HH:MM:SS, Tashkent, only with due_date (067)
  sort_order: number
  created_by: string | null
  created_at: string
  completed_at: string | null
  assignee: { full_name: string; avatar_url: string | null } | null
  assignees: Person[]            // every staff person on it, 1–5 (116), the first one first
  event: { name: string } | null
  project: { name: string } | null
  comments_count: number
  attachments_count: number      // yo'riqnoma (071)
}

export interface Person { id: string; full_name: string; avatar_url: string | null }

export interface TaskComment {
  id: string
  body: string
  created_at: string
  author_id: string | null
  author: { full_name: string; avatar_url: string | null } | null
}

export type TaskDraft = Pick<Task, "event_id" | "project_id" | "section" | "title" | "status" | "assignee_id" | "assignee_name" | "due_date" | "due_time">

const SELECT =
  "id, event_id, project_id, section, title, status, assignee_id, assignee_name, due_date, due_time, sort_order, created_by, created_at, completed_at, " +
  "assignee:assignee_id(full_name, avatar_url), event:event_id(name), project:project_id(name), task_comments(count), task_attachments(count), " +
  "task_assignees(staff_id, created_at, staff:staff_id(full_name, avatar_url))"

type AssigneeRow = { staff_id: string; created_at: string; staff: { full_name: string; avatar_url: string | null } | null }
type TaskRow = Omit<Task, "comments_count" | "attachments_count" | "assignees"> & {
  task_comments: { count: number }[]; task_attachments: { count: number }[]; task_assignees: AssigneeRow[] | null
}
const toTask = ({ task_comments, task_attachments, task_assignees, ...r }: TaskRow): Task => ({
  ...r,
  comments_count: task_comments?.[0]?.count ?? 0,
  attachments_count: task_attachments?.[0]?.count ?? 0,
  // the first person (tasks.assignee_id) leads, the rest in the order they were added
  assignees: [...(task_assignees ?? [])]
    .sort((a, b) => Number(b.staff_id === r.assignee_id) - Number(a.staff_id === r.assignee_id) || a.created_at.localeCompare(b.created_at))
    .map((a) => ({ id: a.staff_id, full_name: a.staff?.full_name ?? "", avatar_url: a.staff?.avatar_url ?? null })),
})

/** Tasks of one event, one project, or the general ones (both null) */
export async function getEventTasks(eventId: string | null, projectId: string | null = null): Promise<Task[]> {
  let q = db.from("tasks").select(SELECT).order("sort_order").order("created_at")
  q = eventId ? q.eq("event_id", eventId) : projectId ? q.eq("project_id", projectId) : q.is("event_id", null).is("project_id", null)
  const { data, error } = await q
  if (error) throw error
  return ((data ?? []) as unknown as TaskRow[]).map(toTask)
}

/** Task counts per event / project id ("umumiy" = neither) for the filter tabs: total and still open */
export async function getTaskCounts(): Promise<Record<string, { total: number; open: number }>> {
  // ponytail: counts rows client-side; a SQL group-by once there are thousands of tasks
  const { data, error } = await db.from("tasks").select("event_id, project_id, status")
  if (error) throw error
  const out: Record<string, { total: number; open: number }> = {}
  for (const r of (data ?? []) as { event_id: string | null; project_id: string | null; status: TaskStatus }[]) {
    const c = (out[r.event_id ?? r.project_id ?? "umumiy"] ??= { total: 0, open: 0 })
    c.total++
    if (r.status === "todo" || r.status === "in_progress") c.open++
  }
  return out
}

/** Open tasks of one person across all events ("Mening vazifalarim") — every task they are one of the people on */
export async function getMyTasks(userId: string): Promise<Task[]> {
  const { data: mine, error: e1 } = await db.from("task_assignees").select("task_id").eq("staff_id", userId)
  if (e1) throw e1
  const ids = (mine ?? []).map((r: { task_id: string }) => r.task_id)
  if (!ids.length) return []
  // ponytail: one id list in the URL; a view or RPC once one person holds thousands of tasks
  const { data, error } = await db
    .from("tasks")
    .select(SELECT)
    .in("id", ids)
    .in("status", ["todo", "in_progress"])
    .order("due_date", { ascending: true, nullsFirst: false })
    .order("due_time", { ascending: true, nullsFirst: false })
  if (error) throw error
  return ((data ?? []) as unknown as TaskRow[]).map(toTask)
}

// ─── Loyihalar (085): standing projects beside events (Podcast …) ───────────

export interface TaskProject { id: string; name: string }

export async function getTaskProjects(): Promise<TaskProject[]> {
  const { data, error } = await db.from("task_projects").select("id, name").order("name")
  if (error) throw error
  return (data ?? []) as TaskProject[]
}

export async function createTaskProject(name: string): Promise<TaskProject> {
  const { data, error } = await db.from("task_projects").insert({ name: name.trim() }).select("id, name").single()
  if (error) throw error.code === "23505" ? new Error("Bunday nomli loyiha bor") : error
  return data as TaskProject
}

export async function deleteTaskProject(id: string): Promise<void> {
  const { data, error } = await db.from("task_projects").delete().eq("id", id).select("id")
  if (error) throw error
  if (!data?.length) throw new Error("Loyihani faqat administrator o'chira oladi")
}

/** assignee_ids: the staff people, first one first (the first goes in assignee_id, the rest through 116's RPC) */
export async function createTask({ assignee_ids, ...draft }: Omit<TaskDraft, "assignee_id"> & { sort_order: number; assignee_ids: string[] }): Promise<void> {
  const { data, error } = await db.from("tasks").insert({ ...draft, assignee_id: assignee_ids[0] ?? null }).select("id").single()
  if (error) throw error
  if (assignee_ids.length > 1) await setTaskAssignees((data as { id: string }).id, assignee_ids)
}

/** Replace a task's staff people (116): 0–5, the first one leads */
export async function setTaskAssignees(id: string, ids: string[]): Promise<void> {
  const { error } = await db.rpc("set_task_assignees", { p_task: id, p_staff: ids })
  if (error) throw error.message.includes("task_assignees_max") ? new Error("Ko'pi bilan 5 ta mas'ul") : error
}

export async function updateTask(id: string, patch: Partial<TaskDraft>): Promise<void> {
  const { error } = await db.from("tasks").update(patch).eq("id", id)
  if (error) throw error
}

export async function deleteTask(id: string): Promise<void> {
  const { data, error } = await db.from("tasks").delete().eq("id", id).select("id")
  if (error) throw error
  // RLS turns a forbidden delete into "0 rows", not an error
  if (!data?.length) throw new Error("Vazifani faqat uni yaratgan hodim yoki administrator o'chira oladi")
}

export async function copyEventTasks(fromEventId: string, toEventId: string): Promise<number> {
  const { data, error } = await db.rpc("copy_event_tasks", { p_from: fromEventId, p_to: toEventId })
  if (error) throw error
  return data as number
}

export async function getTaskComments(taskId: string): Promise<TaskComment[]> {
  const { data, error } = await db
    .from("task_comments")
    .select("id, body, created_at, author_id, author:author_id(full_name, avatar_url)")
    .eq("task_id", taskId)
    .order("created_at")
  if (error) throw error
  return (data ?? []) as unknown as TaskComment[]
}

export async function addTaskComment(taskId: string, body: string): Promise<void> {
  const { data: { user } } = await supabase.auth.getUser()
  const { error } = await db.from("task_comments").insert({ task_id: taskId, body: body.trim(), author_id: user?.id })
  if (error) throw error
}

// ─── Yo'riqnoma (071): a link or a file on a task ───────────────────────────

export interface TaskAttachment {
  id: string
  title: string
  url: string | null
  file_path: string | null
  file_size: number | null
  created_by: string | null
  created_at: string
}

export const ATTACH_MAX = 10 * 1024 * 1024
export const ATTACH_ACCEPT = ".pdf,.jpg,.jpeg,.png,.webp,.doc,.docx,.xls,.xlsx,.ppt,.pptx"

export async function getTaskAttachments(taskId: string): Promise<TaskAttachment[]> {
  const { data, error } = await db.from("task_attachments")
    .select("id, title, url, file_path, file_size, created_by, created_at").eq("task_id", taskId).order("created_at")
  if (error) throw error
  return (data ?? []) as TaskAttachment[]
}

export async function addTaskLink(taskId: string, url: string, title: string): Promise<void> {
  const clean = /^https?:\/\//i.test(url.trim()) ? url.trim() : `https://${url.trim()}`
  const { error } = await db.from("task_attachments").insert({ task_id: taskId, url: clean, title: title.trim() || new URL(clean).hostname.replace(/^www\./, "") })
  if (error) throw error
}

/** Upload to the private task-files bucket, then add the row */
export async function addTaskFile(taskId: string, file: File): Promise<void> {
  if (file.size > ATTACH_MAX) throw new Error("Fayl 10 MB dan katta")
  const ext = file.name.includes(".") ? file.name.split(".").pop()!.toLowerCase() : "bin"
  const path = `${taskId}/${crypto.randomUUID()}.${ext}`
  const up = await supabase.storage.from("task-files").upload(path, file, { contentType: file.type || undefined })
  if (up.error) throw up.error
  const { error } = await db.from("task_attachments").insert({ task_id: taskId, file_path: path, file_size: file.size, title: file.name })
  if (error) throw error
}

export async function deleteTaskAttachment(id: string): Promise<void> {
  const { error } = await db.from("task_attachments").delete().eq("id", id)
  if (error) throw error
}

/** A 5-minute link to open a private file */
export async function taskFileUrl(path: string): Promise<string> {
  const { data, error } = await supabase.storage.from("task-files").createSignedUrl(path, 300)
  if (error) throw error
  return data.signedUrl
}
