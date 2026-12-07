import { useId, useMemo, useState } from "react"
import { useSearchParams } from "react-router-dom"
import { AnimatePresence } from "framer-motion"
import { Plus, Copy, Rows, Kanban, CheckCircle, CaretDown, CalendarBlank, Tray, FolderSimple, Trash } from "@phosphor-icons/react"
import { useAuth } from "@/context/AuthContext"
import { useMedia } from "@/hooks/useMedia"
import { Fab } from "@/components/ui/Fab"
import { useEvents } from "@/hooks/useEvents"
import { useEventTasks, useMyTasks, useUpdateTask, useCopyEventTasks, useTaskCounts, useTaskProjects, useCreateTaskProject, useDeleteTaskProject } from "@/hooks/useTasks"
import { confirmAction } from "@/lib/confirm"
import type { Task, TaskStatus } from "@/lib/supabase/queries/tasks"
import { tashkentToday } from "@/lib/period"
import { eventArchived } from "@/lib/archive"
import { ArchivePicker } from "@/components/ui/ArchivePicker"
import { TaskCreate } from "@/components/vazifalar/TaskCreate"
import { TaskPanel } from "@/components/vazifalar/TaskPanel"
import { TaskKanban } from "@/components/vazifalar/TaskKanban"
import { StatusSelect, StatusMark, Owner, DueChip, CommentCount, AttachCount, SectionChip, sectionColor } from "@/components/vazifalar/taskUi"
import { PersonDot } from "@/components/vazifalar/pickers"
import { MobileTabs, MobileEvent, MobileMine, MobileCopy } from "@/components/vazifalar/MobileTasks"
import { ModalShell, INPUT, LABEL } from "@/components/moliya/PaymentActionModals"

const GENERAL = "umumiy"
const VIEW_KEY = "fy_tasks_view"
const NO_SECTION = "Bo'limsiz"

type Editing = { task: Task | null; section?: string | null; status?: TaskStatus } | null

export function Vazifalar() {
  const [params, setParams] = useSearchParams()
  const tab = params.get("tab") === "mine" ? "mine" : "event"
  const setTab = (t: "mine" | "event") => setParams((p) => { p.set("tab", t); return p }, { replace: true })
  const mobile = useMedia("(width < 64rem)")

  return (
    <div className={mobile ? "flex flex-col gap-4 pb-[88px]" : "flex flex-col gap-5 pb-10"}>
      {mobile ? <MobileTabs tab={tab} setTab={setTab} /> : (
        <div role="tablist" aria-label="Vazifalar" className="inline-flex self-start gap-1 p-1 rounded-control bg-surface-sunken">
          {([["event", "Tadbir va loyihalar"], ["mine", "Mening vazifalarim"]] as const).map(([id, label]) => (
            <button key={id} role="tab" aria-selected={tab === id} onClick={() => setTab(id)}
              className={`h-8 px-3 sm:px-4 rounded-item text-base font-medium whitespace-nowrap transition-colors ${tab === id ? "bg-surface text-ink" : "text-ink-muted hover:text-ink"}`}>
              {label}
            </button>
          ))}
        </div>
      )}
      {tab === "mine" ? <MyTasks /> : <EventTasks />}
    </div>
  )
}

// ─── Tadbirlar bo'yicha ─────────────────────────────────────────────────────

function EventTasks() {
  const mobile = useMedia("(width < 64rem)")
  const [params, setParams] = useSearchParams()
  const { data: events = [] } = useEvents()
  const today = tashkentToday()

  // Default: the nearest event still ahead, else the latest one, else "Umumiy"
  const fallback = useMemo(() => {
    const dated = events.filter((e) => e.date).sort((a, b) => a.date!.localeCompare(b.date!))
    return (dated.find((e) => !eventArchived(e, today)) ?? dated[dated.length - 1])?.id ?? GENERAL
  }, [events, today])
  const { user } = useAuth()
  const { data: projects = [] } = useTaskProjects()
  const deleteProject = useDeleteTaskProject()
  const [naming, setNaming] = useState(false)
  const selected = params.get("event") ?? fallback
  // The tab is an event, a project (085) or Umumiy — one id space, so old ?event= links keep working
  const projectId = projects.some((p) => p.id === selected) ? selected : null
  const eventId = selected === GENERAL || projectId ? null : selected
  const setEvent = (id: string) => setParams((p) => { p.set("event", id); return p }, { replace: true })

  const [view, setViewState] = useState<"list" | "kanban">(() => {
    try { return localStorage.getItem(VIEW_KEY) === "kanban" ? "kanban" : "list" } catch { return "list" }
  })
  const setView = (v: "list" | "kanban") => { setViewState(v); try { localStorage.setItem(VIEW_KEY, v) } catch { /* private browsing */ } }
  const [ownerFilter, setOwnerFilter] = useState("")
  const [editing, setEditing] = useState<Editing>(null)
  const [copying, setCopying] = useState(false)

  const { data: tasks = [], isLoading } = useEventTasks(eventId, projectId)
  const { data: counts = {} } = useTaskCounts()
  // Upcoming events first (soonest first), then past ones (latest first)
  const isPast = (e: { date: string | null; end_date: string | null }) => !!e.date && (e.end_date ?? e.date).slice(0, 10) < today
  const ordered = useMemo(() => {
    const d = (e: { date: string | null }) => e.date ?? "9999"
    return [...events.filter((e) => !isPast(e)).sort((a, b) => d(a).localeCompare(d(b))), ...events.filter(isPast).sort((a, b) => d(b).localeCompare(d(a)))]
    // eslint-disable-next-line react-hooks/exhaustive-deps -- isPast only reads `today`
  }, [events, today])
  // Past and put-away events leave the tab strip for one "Arxiv" list; the open one stays a tab
  const tabs = ordered.filter((e) => !eventArchived(e, today) || e.id === selected)
  const archive = ordered.filter((e) => eventArchived(e, today)).map((e) => ({ id: e.id, name: e.name, hint: e.date ? shortDate(e.date) : null }))
  // People who own tasks in this list — staff by id, outside people by name
  const owners = useMemo(() => {
    const m = new Map<string, { key: string; name: string; url?: string | null; outside: boolean }>()
    for (const t of tasks) {
      if (t.assignee_id && t.assignee) m.set(t.assignee_id, { key: t.assignee_id, name: t.assignee.full_name, url: t.assignee.avatar_url, outside: false })
      else if (t.assignee_name) m.set(`x:${t.assignee_name}`, { key: `x:${t.assignee_name}`, name: t.assignee_name, outside: true })
    }
    return [...m.values()]
  }, [tasks])
  const shown = ownerFilter ? tasks.filter((t) => (t.assignee_id ?? `x:${t.assignee_name}`) === ownerFilter) : tasks
  const sections = useMemo(() => [...new Set(tasks.map((t) => t.section).filter((s): s is string => !!s))], [tasks])
  const done = tasks.filter((t) => t.status === "done").length
  const nextSort = tasks.reduce((m, t) => Math.max(m, t.sort_order), 0) + 1

  const dialogs = (
    <AnimatePresence>
      {editing && (editing.task ? (
        <TaskPanel key={editing.task.id} task={editing.task} onClose={() => setEditing(null)} />
      ) : (
        <TaskCreate key="new"
          defaults={{ event_id: eventId, project_id: projectId, section: editing.section, status: editing.status }}
          nextSortOrder={nextSort}
          onClose={() => setEditing(null)}
        />
      ))}
    </AnimatePresence>
  )

  if (mobile) {
    return (
      <>
        <MobileEvent
          events={tabs} archive={archive} projects={projects} selected={selected} onSelect={setEvent} counts={counts} isPast={isPast} today={today} generalId={GENERAL}
          eventId={eventId} tasks={tasks} shown={shown} sections={sections} owners={owners} ownerFilter={ownerFilter} onOwnerFilter={setOwnerFilter}
          isLoading={isLoading} view={view} onView={setView}
          onOpen={(t) => setEditing({ task: t })} onAdd={(d) => setEditing({ task: null, ...d })} onCopy={() => setCopying(true)}
        />
        <Fab icon={<Plus size={20} weight="bold" />} label="Vazifa" onClick={() => setEditing({ task: null })} />
        {dialogs}
        {copying && eventId && <MobileCopy toEventId={eventId} events={ordered} onClose={() => setCopying(false)} />}
      </>
    )
  }

  return (
    <div className="flex flex-col gap-4">
      {/* Scope: one tab per event (date + open count), "Umumiy" apart */}
      <div className="flex items-center gap-1.5">
      <div className="flex-1 min-w-0 flex items-center gap-1.5 overflow-x-auto no-scrollbar -mx-1 px-1 pb-0.5" role="tablist" aria-label="Tadbir">
        {tabs.map((e) => (
          <ScopeTab key={e.id} active={selected === e.id} onClick={() => setEvent(e.id)} label={e.name}
            hint={e.date ? shortDate(e.date) : null} count={counts[e.id]?.open} past={isPast(e)} />
        ))}
        <span className="w-px h-6 bg-line mx-1.5 shrink-0" />
        {projects.map((p) => (
          <ScopeTab key={p.id} active={selected === p.id} onClick={() => setEvent(p.id)} label={p.name} folder count={counts[p.id]?.open} />
        ))}
        <button type="button" onClick={() => setNaming(true)} aria-label="Yangi loyiha" title="Yangi loyiha"
          className="shrink-0 inline-flex items-center gap-1.5 h-9 px-3 rounded-full text-base font-medium text-ink-muted hover:text-ink hover:bg-mute-ghost-hover transition-colors">
          <Plus size={16} />Loyiha
        </button>
        <span className="w-px h-6 bg-line mx-1.5 shrink-0" />
        <ScopeTab active={selected === GENERAL} onClick={() => setEvent(GENERAL)} label="Umumiy" icon count={counts[GENERAL]?.open} />
      </div>
        <ArchivePicker items={archive} selectedId={selected} onPick={setEvent} />
      </div>

      {/* Filters and actions */}
      <div className="flex flex-wrap items-center gap-3">
        {owners.length > 0 && (
          <div className="flex items-center gap-2">
            <span className="text-sm text-ink-muted whitespace-nowrap">Mas'ul:</span>
            <div className="flex flex-wrap items-center gap-1.5 lg:gap-0 lg:-space-x-1.5">
              {owners.map((o) => (
                <button key={o.key} type="button" onClick={() => setOwnerFilter(ownerFilter === o.key ? "" : o.key)}
                  title={o.name} aria-label={o.name} aria-pressed={ownerFilter === o.key}
                  className={`rounded-full ring-2 transition-transform hover:-translate-y-0.5 ${ownerFilter === o.key ? "ring-ink z-10" : "ring-surface"}`}>
                  <PersonDot name={o.name} url={o.url} outside={o.outside} size={28} />
                </button>
              ))}
            </div>
            {ownerFilter && (
              <button type="button" onClick={() => setOwnerFilter("")} className="h-7 px-2.5 rounded-full text-sm whitespace-nowrap text-ink-muted hover:text-ink hover:bg-mute-ghost-hover transition-colors">
                {owners.find((o) => o.key === ownerFilter)?.name.split(" ")[0]} · tozalash
              </button>
            )}
          </div>
        )}
        <div className="flex-1" />
        {tasks.length > 0 && (
          <span className="flex items-center gap-1.5 text-sm text-ink-muted tabular-nums whitespace-nowrap">
            <CheckCircle size={16} />{done}/{tasks.length} bajarildi
          </span>
        )}
        <div role="radiogroup" aria-label="Ko'rinish" className="inline-flex gap-1 p-1 rounded-control bg-surface-sunken">
          {([["list", "Ro'yxat", Rows], ["kanban", "Kanban", Kanban]] as const).map(([id, label, Icon]) => (
            <button key={id} role="radio" aria-checked={view === id} onClick={() => setView(id)}
              className={`h-7 px-3 flex items-center gap-1.5 rounded-item text-sm font-medium whitespace-nowrap transition-colors ${view === id ? "bg-surface text-ink" : "text-ink-muted hover:text-ink"}`}>
              <Icon size={16} />{label}
            </button>
          ))}
        </div>
        {projectId && user?.role === "admin" && (
          <button type="button" disabled={deleteProject.isPending}
            onClick={async () => {
              const name = projects.find((p) => p.id === projectId)?.name ?? ""
              if (await confirmAction({ title: "Loyihani o'chirish", message: `"${name}" loyihasi o'chirilsinmi? Uning vazifalari "Umumiy"ga o'tadi.` }))
                deleteProject.mutate(projectId, { onSuccess: () => setEvent(GENERAL) })
            }}
            className="h-control-md px-3 flex items-center gap-1.5 rounded-full text-base font-medium whitespace-nowrap text-danger-text hover:bg-danger-soft transition-colors">
            <Trash size={16} />Loyihani o'chirish
          </button>
        )}
        {eventId && (
          <button onClick={() => setCopying(true)} className="h-control-md px-3 flex items-center gap-1.5 rounded-full text-base font-medium whitespace-nowrap text-ink hover:bg-mute-ghost-hover transition-colors">
            <Copy size={16} />Nusxa olish
          </button>
        )}
        <button onClick={() => setEditing({ task: null })} className="h-control-md px-4 flex items-center gap-1.5 rounded-full whitespace-nowrap bg-accent text-ink-on-accent text-base font-medium hover:bg-accent-hover transition-colors">
          <Plus size={16} />Vazifa
        </button>
      </div>

      {isLoading ? (
        <Empty text="Yuklanmoqda…" />
      ) : tasks.length === 0 ? (
        <Empty text={eventId ? "Bu tadbirda hali vazifa yo'q. Yangi qo'shing yoki oldingi tadbirdan nusxa oling." : projectId ? "Bu loyihada hali vazifa yo'q. Yangisini qo'shing yoki Telegram guruhidan bot orqali bering." : "Umumiy vazifalar yo'q"} />
      ) : view === "kanban" ? (
        <TaskKanban tasks={shown} sections={sections} today={today} onOpen={(t) => setEditing({ task: t })} onAdd={(status) => setEditing({ task: null, status })} />
      ) : (
        <SectionList tasks={shown} sections={sections} today={today} onOpen={(t) => setEditing({ task: t })} onAdd={(section) => setEditing({ task: null, section })} />
      )}

      {dialogs}
      {copying && eventId && <CopyModal toEventId={eventId} onClose={() => setCopying(false)} />}
      {naming && <NewProject onClose={() => setNaming(false)} onCreated={(id) => { setNaming(false); setEvent(id) }} />}
    </div>
  )
}

/** ClickUp-style: one collapsible block per bo'lim (in first-appearance order) with its progress */
function SectionList({ tasks, sections, today, onOpen, onAdd }: {
  tasks: Task[]; sections: string[]; today: string; onOpen: (t: Task) => void; onAdd: (section: string | null) => void
}) {
  const [collapsed, setCollapsed] = useState<Set<string>>(new Set())
  const groups = useMemo(() => {
    const m = new Map<string, Task[]>()
    for (const t of tasks) {
      const k = t.section ?? NO_SECTION
      m.set(k, [...(m.get(k) ?? []), t])
    }
    return [...m.entries()]
  }, [tasks])
  const toggle = (k: string) => setCollapsed((c) => { const n = new Set(c); if (n.has(k)) n.delete(k); else n.add(k); return n })

  return (
    <div className="flex flex-col gap-4">
      {groups.map(([section, rows]) => {
        const done = rows.filter((t) => t.status === "done").length
        const color = section === NO_SECTION ? "#888780" : sectionColor(section, sections)
        const open = !collapsed.has(section)
        return (
          <section key={section} className="rounded-surface border border-line overflow-hidden">
            <button type="button" onClick={() => toggle(section)} aria-expanded={open}
              className="w-full flex items-center gap-3 px-3 h-11 bg-surface-sunken text-left">
              <CaretDown size={16} className={`text-ink-muted transition-transform ${open ? "" : "-rotate-90"}`} />
              <SectionChip name={section} color={color} />
              <span className="text-sm text-ink-muted tabular-nums whitespace-nowrap">{done}/{rows.length}</span>
              <span className="w-20 sm:w-28 shrink-0 h-1.5 rounded-full bg-mute-soft overflow-hidden">
                <span className="block h-full rounded-full" style={{ width: `${(done / rows.length) * 100}%`, backgroundColor: color }} />
              </span>
            </button>
            {open && (
              <div className="flex flex-col">
                {rows.map((t) => <TaskRow key={t.id} task={t} today={today} onOpen={onOpen} />)}
                <button onClick={() => onAdd(section === NO_SECTION ? null : section)}
                  className="flex items-center gap-2 pl-4 h-10 border-t border-line text-sm font-medium text-ink-muted hover:text-ink hover:bg-mute-ghost-hover transition-colors text-left">
                  <Plus size={12} weight="bold" />Vazifa qo'shish
                </button>
              </div>
            )}
          </section>
        )
      })}
    </div>
  )
}

/** One task line: round mark (one click = done), title, owner, due chip, comments, status */
function TaskRow({ task: t, today, onOpen, context }: { task: Task; today: string; onOpen: (t: Task) => void; context?: boolean }) {
  const update = useUpdateTask()
  const setStatus = (status: TaskStatus) => update.mutate({ id: t.id, patch: { status } })
  return (
    <div role="button" tabIndex={0} onClick={() => onOpen(t)} onKeyDown={(e) => { if (e.key === "Enter") onOpen(t) }}
      className="grid grid-cols-[28px_minmax(0,1fr)_auto] md:grid-cols-[28px_minmax(0,1fr)_150px_112px_36px_128px] items-center gap-3 px-3 py-2.5 border-t border-line first:border-t-0 hover:bg-mute-ghost-hover cursor-pointer transition-colors">
      <StatusMark task={t} onChange={setStatus} />
      <span className="flex flex-col min-w-0">
        <span className={`text-base ${t.status === "done" ? "text-ink-muted line-through" : "text-ink"}`}>{t.title}</span>
        {context && <span className="text-sm text-ink-muted truncate">{t.event?.name ?? "Umumiy"}{t.section ? ` · ${t.section}` : ""}</span>}
      </span>
      <span className="hidden md:flex min-w-0"><Owner task={t} /></span>
      <span className="hidden md:block"><DueChip task={t} today={today} /></span>
      <span className="hidden md:flex items-center gap-3"><AttachCount n={t.attachments_count} /><CommentCount n={t.comments_count} /></span>
      <span className="justify-self-end">
        <StatusSelect value={t.status} label={`${t.title} holati`} onChange={setStatus} />
      </span>
    </div>
  )
}

function CopyModal({ toEventId, onClose }: { toEventId: string; onClose: () => void }) {
  const { data: events = [] } = useEvents()
  const copy = useCopyEventTasks()
  const [from, setFrom] = useState("")
  const [error, setError] = useState<string | null>(null)
  const fromId = useId()
  return (
    <ModalShell
      title="Oldingi tadbirdan nusxa"
      error={error}
      submitLabel="Nusxa olish"
      canSubmit={!!from}
      pending={copy.isPending}
      onClose={onClose}
      onSubmit={() => copy.mutate({ from, to: toEventId }, {
        onSuccess: onClose,
        onError: (e) => setError(e.message),
      })}
    >
      <p className="text-sm text-ink-muted">Tanlangan tadbirning vazifalari bo'lim va mas'ullari bilan shu tadbirga qo'shiladi. Holat, muddat va izohlar ko'chmaydi.</p>
      <div className="flex flex-col gap-1.5">
        <label htmlFor={fromId} className={LABEL}>Qaysi tadbirdan</label>
        <select id={fromId} value={from} onChange={(e) => setFrom(e.target.value)} className={INPUT}>
          <option value="" disabled>Tadbirni tanlang</option>
          {events.filter((e) => e.id !== toEventId).map((e) => <option key={e.id} value={e.id}>{e.name}</option>)}
        </select>
      </div>
    </ModalShell>
  )
}

// ─── Mening vazifalarim ─────────────────────────────────────────────────────

function MyTasks() {
  const mobile = useMedia("(width < 64rem)")
  const { user } = useAuth()
  const { data: tasks = [], isLoading } = useMyTasks(user?.id)
  const [editing, setEditing] = useState<Task | null>(null)
  const [creating, setCreating] = useState(false)
  const today = tashkentToday()
  const weekEnd = addDays(today, 7)

  const buckets = useMemo(() => {
    const b: [string, Task[]][] = [["Muddati o'tgan", []], ["Bugun", []], ["Shu hafta", []], ["Keyinroq", []], ["Muddatsiz", []]]
    for (const t of tasks) {
      const i = !t.due_date ? 4 : t.due_date < today ? 0 : t.due_date === today ? 1 : t.due_date <= weekEnd ? 2 : 3
      b[i][1].push(t)
    }
    return b.filter(([, rows]) => rows.length)
  }, [tasks, today, weekEnd])

  if (mobile) {
    return (
      <>
        <MobileMine tasks={tasks} isLoading={isLoading} today={today} onOpen={setEditing} onCreate={() => setCreating(true)} />
        <Fab icon={<Plus size={20} weight="bold" />} label="Vazifa" onClick={() => setCreating(true)} />
        <AnimatePresence>
          {editing && <TaskPanel key={editing.id} task={editing} onClose={() => setEditing(null)} />}
          {creating && (
            <TaskCreate key="new" defaults={{ event_id: null, assignee_id: user?.id ?? null }}
              nextSortOrder={tasks.reduce((m, t) => Math.max(m, t.sort_order), 0) + 1} onClose={() => setCreating(false)} />
          )}
        </AnimatePresence>
      </>
    )
  }

  if (isLoading) return <Empty text="Yuklanmoqda…" />
  if (tasks.length === 0) return <Empty text="Sizda ochiq vazifa yo'q" />

  return (
    <div className="flex flex-col gap-4">
      {buckets.map(([title, rows]) => (
        <section key={title} className="rounded-surface border border-line overflow-hidden">
          <div className="flex items-center gap-2 px-4 h-11 bg-surface-sunken">
            <h2 className={`text-base font-semibold ${title === "Muddati o'tgan" ? "text-danger-text" : "text-ink"}`}>{title}</h2>
            <span className="text-sm text-ink-muted tabular-nums">{rows.length}</span>
          </div>
          {rows.map((t) => <TaskRow key={t.id} task={t} today={today} onOpen={setEditing} context />)}
        </section>
      ))}
      {editing && <TaskPanel task={editing} onClose={() => setEditing(null)} />}
    </div>
  )
}

/** "YYYY-MM-DD" + n days, calendar arithmetic (no clock, no timezone) */
function addDays(day: string, n: number): string {
  const d = new Date(`${day}T00:00:00Z`)
  d.setUTCDate(d.getUTCDate() + n)
  return d.toISOString().slice(0, 10)
}

const MONTHS_SHORT = ["yan", "fev", "mar", "apr", "may", "iyun", "iyul", "avg", "sen", "okt", "noy", "dek"]
const shortDate = (iso: string) => `${Number(iso.slice(8, 10))}-${MONTHS_SHORT[Number(iso.slice(5, 7)) - 1]}`

function ScopeTab({ active, onClick, label, hint, count, icon, folder, past }: {
  active: boolean; onClick: () => void; label: string; hint?: string | null; count?: number; icon?: boolean; folder?: boolean; past?: boolean
}) {
  return (
    <button type="button" role="tab" aria-selected={active} onClick={onClick}
      className={`shrink-0 inline-flex items-center gap-2 h-9 pl-3 pr-2 rounded-full text-base font-medium transition-colors ${
        active ? "bg-accent text-ink-on-accent" : past ? "text-ink-faint hover:text-ink hover:bg-mute-ghost-hover" : "text-ink-muted hover:text-ink hover:bg-mute-ghost-hover"
      }`}>
      {icon ? <Tray size={16} /> : folder ? <FolderSimple size={16} /> : <CalendarBlank size={16} />}
      <span className="max-w-[220px] truncate">{label}</span>
      {hint && <span className={active ? "opacity-70" : "text-ink-faint"}>{hint}</span>}
      <span className={`min-w-6 h-6 px-1.5 rounded-full text-sm tabular-nums inline-flex items-center justify-center ${active ? "bg-ink-on-accent/20" : "bg-surface-sunken"}`}>{count ?? 0}</span>
    </button>
  )
}

function Empty({ text }: { text: string }) {
  return <div className="bg-surface-sunken rounded-surface py-12 px-6 text-center text-base text-ink-muted">{text}</div>
}

/** A standing project beside the events (085): Podcast, … — opens as soon as it's created */
function NewProject({ onClose, onCreated }: { onClose: () => void; onCreated: (id: string) => void }) {
  const create = useCreateTaskProject()
  const [name, setName] = useState("")
  const [error, setError] = useState<string | null>(null)
  const id = useId()
  const submit = () => { if (name.trim()) create.mutate(name, { onSuccess: (p) => onCreated((p as { id: string }).id), onError: (e) => setError(e.message) }) }
  return (
    <ModalShell title="Yangi loyiha" error={error} submitLabel="Yaratish" canSubmit={!!name.trim()} pending={create.isPending} onSubmit={submit} onClose={onClose}>
      <div className="flex flex-col gap-1.5">
        <label htmlFor={id} className={LABEL}>Loyiha nomi</label>
        <input id={id} autoFocus value={name} maxLength={60} onChange={(e) => { setName(e.target.value); setError(null) }}
          onKeyDown={(e) => { if (e.key === "Enter") { e.preventDefault(); submit() } }}
          placeholder="Masalan: Podcast" className={INPUT} />
      </div>
    </ModalShell>
  )
}
