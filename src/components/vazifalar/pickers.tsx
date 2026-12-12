/* eslint-disable react-refresh/only-export-components -- small pickers shared by the task create form and panel */
import { useEffect, useRef, useState, type MouseEvent as ReactMouseEvent, type ReactNode } from "react"
import { Check, CalendarBlank, UserCircle, Tag, CircleDashed, MagnifyingGlass, X, Clock, CaretRight, FolderSimple } from "@phosphor-icons/react"
import { TASK_STATUSES, type TaskStatus } from "@/lib/supabase/queries/tasks"
import { STATUS_VARIANTS } from "@/lib/constants/theme"
import { useMedia } from "@/hooks/useMedia"
import { Sheet } from "@/components/ui/Sheet"
import { STATUS_VARIANT, StatusGlyph, sectionColor } from "./taskUi"

// ─── Popover ────────────────────────────────────────────────────────────────

/** Minimal anchored popover: outside click or Escape closes it (Escape doesn't close the dialog).
 *  On a phone (below sm) the same content opens as a bottom sheet titled `title`. */
export function Popover({ trigger, children, width = 260, title = "Tanlang" }: {
  trigger: (open: boolean, toggle: (e: ReactMouseEvent<HTMLElement>) => void) => ReactNode
  children: (close: () => void) => ReactNode
  width?: number
  title?: string
}) {
  const phone = useMedia("(width < 40rem)")
  const [open, setOpen] = useState(false)
  const [shift, setShift] = useState(0)   // px from the trigger's left edge, so the panel stays on screen
  const ref = useRef<HTMLDivElement>(null)
  const toggle = (e: ReactMouseEvent<HTMLElement>) => {
    const r = e.currentTarget.getBoundingClientRect()
    const w = Math.min(width, window.innerWidth - 32)
    setShift(Math.min(Math.max(r.left, 16), window.innerWidth - w - 16) - r.left)
    setOpen((o) => !o)
  }
  useEffect(() => {
    if (!open || phone) return
    const onDown = (e: MouseEvent) => { if (!ref.current?.contains(e.target as Node)) setOpen(false) }
    const onKey = (e: KeyboardEvent) => { if (e.key === "Escape") { e.preventDefault(); setOpen(false) } }
    document.addEventListener("mousedown", onDown)
    document.addEventListener("keydown", onKey, true)
    return () => { document.removeEventListener("mousedown", onDown); document.removeEventListener("keydown", onKey, true) }
  }, [open, phone])
  return (
    <div ref={ref} className="relative">
      {trigger(open, toggle)}
      {phone && <Sheet open={open} onClose={() => setOpen(false)} title={title}>{children(() => setOpen(false))}</Sheet>}
      {open && !phone && (
        <div className="absolute top-full mt-1.5 z-30" style={{ left: shift, width: Math.min(width, window.innerWidth - 32) }}>
          <div className="bg-surface-raised border border-line rounded-menu p-1.5">
          {children(() => setOpen(false))}
          </div>
        </div>
      )}
    </div>
  )
}

/** Property chip: filled when set, dashed placeholder when empty */
const TONE = { danger: "text-danger-text", warning: "text-warning-text" } as const

export function Pill({ icon, label, empty, onClick, active, tone }: { icon: ReactNode; label: ReactNode; empty?: boolean; onClick: (e: ReactMouseEvent<HTMLElement>) => void; active?: boolean; tone?: "danger" | "warning" }) {
  return (
    <button type="button" onClick={onClick}
      className={`inline-flex items-center gap-1.5 h-8 max-sm:h-10 px-3 max-sm:px-3.5 rounded-full text-sm max-sm:text-base whitespace-nowrap transition-colors border ${
        empty ? "border-dashed border-line text-ink-muted hover:text-ink" : `border-line bg-surface ${tone ? TONE[tone] : "text-ink"}`
      } ${active ? "bg-mute-ghost-hover" : "hover:bg-mute-ghost-hover"}`}>
      {icon}{label}
    </button>
  )
}

/** Primary property as a card: small label over the value (Mas'ul, Muddat) */
export function Tile({ label, value, icon, empty, onClick, active, tone }: {
  label: string; value: ReactNode; icon: ReactNode; empty?: boolean; onClick: (e: ReactMouseEvent<HTMLElement>) => void; active?: boolean
  tone?: "danger" | "warning"
}) {
  const color = empty ? "text-ink-faint" : tone === "danger" ? "text-danger-text" : tone === "warning" ? "text-warning-text" : "text-ink"
  return (
    <button type="button" onClick={onClick}
      className={`w-full text-left rounded-surface px-3.5 py-2.5 transition-colors ${active ? "bg-surface-sunken-hover" : "bg-surface-sunken hover:bg-surface-sunken-hover"}`}>
      <span className="block text-sm text-ink-muted">{label}</span>
      <span className={`mt-0.5 flex items-center gap-2 text-base font-medium min-w-0 ${color}`}>{icon}<span className="truncate">{value}</span></span>
    </button>
  )
}

/** Property as a list row (phone/tablet panel): icon, label, value on the right, chevron */
export function PropRow({ label, value, icon, empty, onClick, active, tone }: {
  label: string; value: ReactNode; icon: ReactNode; empty?: boolean; onClick: (e: ReactMouseEvent<HTMLElement>) => void; active?: boolean
  tone?: "danger" | "warning"
}) {
  const color = empty ? "text-ink-faint" : tone ? TONE[tone] : "text-ink"
  return (
    <button type="button" onClick={onClick}
      className={`w-full flex items-center gap-3 min-h-14 px-4 py-2.5 text-left transition-colors ${active ? "bg-mute-ghost-hover" : "active:bg-mute-ghost-hover"}`}>
      <span className="shrink-0 text-ink-muted flex items-center">{icon}</span>
      <span className="text-base text-ink shrink-0">{label}</span>
      <span className={`flex-1 min-w-0 flex items-center justify-end gap-2 text-base text-right ${color}`}>{value}</span>
      <CaretRight size={16} className="shrink-0 text-ink-faint" />
    </button>
  )
}

const Option = ({ selected, onClick, children }: { selected?: boolean; onClick: () => void; children: ReactNode }) => (
  <button type="button" onClick={onClick}
    className="w-full flex items-center gap-2 h-9 max-sm:h-12 px-2.5 max-sm:px-3 rounded-item text-base text-ink text-left hover:bg-mute-ghost-hover active:bg-mute-ghost-hover transition-colors">
    <span className="flex-1 min-w-0 flex items-center gap-2 truncate">{children}</span>
    {selected && <Check size={16} className="text-ink shrink-0" />}
  </button>
)

// ─── Dates ──────────────────────────────────────────────────────────────────

const WEEKDAYS = ["Yakshanba", "Dushanba", "Seshanba", "Chorshanba", "Payshanba", "Juma", "Shanba"]
const MONTHS = ["yan", "fev", "mar", "apr", "may", "iyun", "iyul", "avg", "sen", "okt", "noy", "dek"]
export function addDays(day: string, n: number): string {
  const d = new Date(`${day}T00:00:00Z`)
  d.setUTCDate(d.getUTCDate() + n)
  return d.toISOString().slice(0, 10)
}
const weekday = (day: string) => new Date(`${day}T00:00:00Z`).getUTCDay()
/** Nearest coming `wd` (today counts) */
const next = (today: string, wd: number) => addDays(today, (wd - weekday(today) + 7) % 7)

/** "Bugun", "Ertaga", "Juma, 2-okt", "12-okt" */
export function dueLabel(date: string, time: string | null, today: string): string {
  const d = date === today ? "Bugun" : date === addDays(today, 1) ? "Ertaga"
    : date > today && date <= addDays(today, 6) ? `${WEEKDAYS[weekday(date)]}, ${Number(date.slice(8))}-${MONTHS[Number(date.slice(5, 7)) - 1]}`
    : `${Number(date.slice(8))}-${MONTHS[Number(date.slice(5, 7)) - 1]}${date.slice(0, 4) !== today.slice(0, 4) ? ` ${date.slice(0, 4)}` : ""}`
  return time ? `${d} · ${time.slice(0, 5)}` : d
}

const TIMES = ["09:00", "10:00", "12:00", "14:00", "16:00", "18:00"]
const QUICK = (today: string) => [
  { label: "Bugun", day: today },
  { label: "Ertaga", day: addDays(today, 1) },
  { label: "Juma", day: next(today, 5) },
  { label: "Keyingi dushanba", day: addDays(next(today, 1), next(today, 1) === today ? 7 : 0) },
]

const chip = (on: boolean) =>
  `h-8 max-sm:h-11 px-3 rounded-control text-sm max-sm:text-base font-medium transition-colors ${on ? "bg-accent text-ink-on-accent" : "bg-surface-sunken text-ink hover:bg-surface-sunken-hover"}`

export function DuePicker({ date, time, today, onChange, tile, row, part = "both", open: isOpenTask = true }: {
  date: string | null; time: string | null; today: string
  onChange: (date: string | null, time: string | null) => void
  tile?: boolean
  /** list row (phone/tablet panel); `part` picks which half of the picker it edits */
  row?: boolean
  part?: "both" | "date" | "time"
  /** the task is still open — only then is a past date shown as late */
  open?: boolean
}) {
  const tone = !date || !isOpenTask ? undefined : date < today ? "danger" : date === today ? "warning" : undefined
  const showDate = part !== "time"
  const showTime = part !== "date"
  return (
    <Popover width={300} title={part === "time" ? "Soat" : "Muddat"} trigger={(open, toggle) => row ? (
      part === "time"
        ? <PropRow label="Vaqt" icon={<Clock size={20} />} value={time ? time.slice(0, 5) : "Belgilanmagan"} empty={!time} tone={time ? tone : undefined} active={open} onClick={toggle} />
        : <PropRow label="Muddat" icon={<CalendarBlank size={20} />} value={date ? dueLabel(date, null, today) : "Belgilanmagan"} empty={!date} tone={tone} active={open} onClick={toggle} />
    ) : tile ? (
      <Tile label="Muddat" icon={<CalendarBlank size={16} />} value={date ? dueLabel(date, time, today) : "Belgilanmagan"} empty={!date} tone={tone} active={open} onClick={toggle} />
    ) : (
      <Pill icon={<CalendarBlank size={16} />} label={date ? dueLabel(date, time, today) : "Muddat"} empty={!date} tone={tone} active={open} onClick={toggle} />
    )}>
      {(close) => (
        <div className="flex flex-col gap-3 p-1.5 max-sm:p-0">
          {showDate && (
            <>
              <div className="flex flex-wrap gap-1.5 max-sm:gap-2">
                {QUICK(today).map((q) => (
                  <button key={q.label} type="button" onClick={() => onChange(q.day, time)} className={chip(date === q.day)}>{q.label}</button>
                ))}
              </div>
              <label className="flex items-center gap-2 text-sm text-ink-muted">
                <CalendarBlank size={16} />
                <input type="date" value={date ?? ""} onChange={(e) => onChange(e.target.value || null, e.target.value ? time : null)}
                  className="flex-1 h-8 max-sm:h-11 px-2 max-sm:px-3 rounded-control border border-line bg-surface text-ink text-sm max-sm:text-md focus:outline-none focus:border-line-focus" />
              </label>
            </>
          )}
          {showTime && (
            <div className={`flex flex-col gap-1.5 ${date ? "" : "opacity-40 pointer-events-none"}`}>
              <span className={`items-center gap-1.5 text-sm text-ink-muted ${part === "time" ? "max-sm:hidden flex" : "flex"}`}><Clock size={16} />Soat {date ? "" : "(avval sanani tanlang)"}</span>
              <div className="grid grid-cols-4 gap-1.5 max-sm:gap-2">
                {TIMES.map((t) => (
                  <button key={t} type="button" onClick={() => onChange(date, time === t ? null : t)} className={chip(time === t)}>{t}</button>
                ))}
                <input type="time" value={time && !TIMES.includes(time) ? time : ""} onChange={(e) => onChange(date, e.target.value || null)}
                  aria-label="Boshqa soat" className="col-span-2 h-8 max-sm:h-11 px-2 max-sm:px-3 rounded-control border border-line bg-surface text-ink text-sm max-sm:text-md focus:outline-none focus:border-line-focus" />
              </div>
            </div>
          )}
          <div className="flex items-center justify-between border-t border-line pt-3">
            {(part === "time" ? time : date)
              ? <button type="button" onClick={() => part === "time" ? onChange(date, null) : onChange(null, null)} className="text-sm max-sm:text-base max-sm:h-11 text-ink-muted hover:text-danger-text transition-colors">Olib tashlash</button>
              : <span />}
            <button type="button" onClick={close}
              className="h-8 max-sm:h-11 px-4 max-sm:px-6 rounded-full bg-accent text-ink-on-accent text-sm max-sm:text-base font-medium hover:bg-accent-hover transition-colors">Tayyor</button>
          </div>
        </div>
      )}
    </Popover>
  )
}

// ─── People, sections, events, status ───────────────────────────────────────

export interface StaffOption { id: string; full_name: string; avatar_url: string | null }
/** Staff people (1–5, first one leads, 116) or one outside person by name — never both */
export type Owner = { assignee_ids: string[]; assignee_name: string | null }
export const MAX_ASSIGNEES = 5

const initials = (n: string) => n.trim().split(/\s+/).slice(0, 2).map((p) => p[0]?.toUpperCase() ?? "").join("")
export function PersonDot({ name, url, outside, size = 20 }: { name: string; url?: string | null; outside?: boolean; size?: number }) {
  const box = { width: size, height: size, fontSize: size * 0.42 }
  return url
    ? <img src={url} alt="" className="rounded-full object-cover shrink-0" style={box} />
    : <span className={`rounded-full shrink-0 inline-flex items-center justify-center font-semibold text-ink ${outside ? "border border-dashed border-line bg-surface" : "bg-mute-soft"}`} style={box}>{initials(name)}</span>
}

/** Overlapping faces, Trello-style: up to 3, then "+N" */
export function PeopleStack({ people, size = 20, ring = "ring-surface-raised" }: { people: { name: string; url?: string | null; outside?: boolean }[]; size?: number; ring?: string }) {
  const shown = people.slice(0, 3)
  return (
    <span className="inline-flex items-center -space-x-1.5 shrink-0" title={people.map((p) => p.name).join(", ")}>
      {shown.map((p, i) => <span key={i} className={`rounded-full ring-2 ${ring} inline-flex`}><PersonDot name={p.name} url={p.url} outside={p.outside} size={size} /></span>)}
      {people.length > 3 && (
        <span className={`rounded-full ring-2 ${ring} bg-mute-soft text-ink-muted font-semibold tabular-nums inline-flex items-center justify-center`}
          style={{ width: size, height: size, fontSize: size * 0.4 }}>+{people.length - 3}</span>
      )}
    </span>
  )
}

/** "Ali", "Ali, Vali", "Ali +2" */
export const peopleLabel = (names: string[], first = false) =>
  names.length === 0 ? null : names.length === 1 ? (first ? names[0].split(" ")[0] : names[0])
    : names.length === 2 ? names.map((n) => n.split(" ")[0]).join(", ") : `${names[0].split(" ")[0]} +${names.length - 1}`

export function OwnerPicker({ value, staff, onChange, tile, row }: { value: Owner; staff: StaffOption[]; onChange: (o: Owner) => void; tile?: boolean; row?: boolean }) {
  const [q, setQ] = useState("")
  const picked = value.assignee_ids.map((id) => staff.find((s) => s.id === id)).filter((s): s is StaffOption => !!s)
  const people = picked.length
    ? picked.map((s) => ({ name: s.full_name, url: s.avatar_url }))
    : value.assignee_name ? [{ name: value.assignee_name, outside: true }] : []
  const names = people.map((p) => p.name)
  const full = value.assignee_ids.length >= MAX_ASSIGNEES
  const shown = staff.filter((s) => s.full_name.toLowerCase().includes(q.trim().toLowerCase()))
  // a staff person toggles in or out and the list stays open; an outside person replaces everyone
  const toggle = (id: string) => {
    const on = value.assignee_ids.includes(id)
    if (!on && full) return
    onChange({ assignee_ids: on ? value.assignee_ids.filter((x) => x !== id) : [...value.assignee_ids, id], assignee_name: null })
    setQ("")
  }
  const outside = (name: string, close: () => void) => { onChange({ assignee_ids: [], assignee_name: name }); setQ(""); close() }
  const icon = people.length ? <PeopleStack people={people} size={row ? 24 : 20} /> : <UserCircle size={row ? 20 : 16} />
  return (
    <Popover title="Mas'ullar" trigger={(open, toggleOpen) => row ? (
      <PropRow label="Mas'ul" icon={<UserCircle size={20} />}
        value={people.length ? <>{icon}<span className="truncate">{peopleLabel(names)}</span></> : "Belgilanmagan"} empty={!people.length} active={open} onClick={toggleOpen} />
    ) : tile ? (
      <Tile label="Mas'ul" icon={icon} value={peopleLabel(names) ?? "Belgilanmagan"} empty={!people.length} active={open} onClick={toggleOpen} />
    ) : (
      <Pill icon={icon} label={peopleLabel(names, true) ?? "Mas'ul"} empty={!people.length} active={open} onClick={toggleOpen} />
    )}>
      {(close) => (
        <div className="flex flex-col gap-1">
          <label className="flex items-center gap-2 h-9 max-sm:h-11 px-2.5 max-sm:px-3 rounded-item bg-surface-sunken">
            <MagnifyingGlass size={16} className="text-ink-muted" />
            <input autoFocus value={q} onChange={(e) => setQ(e.target.value)} placeholder="Ism yoki tashqi odam…"
              onKeyDown={(e) => {
                if (e.key !== "Enter" || !q.trim()) return
                e.preventDefault()
                if (shown.length === 1) toggle(shown[0].id); else outside(q.trim(), close)
              }}
              className="flex-1 min-w-0 bg-transparent text-base max-sm:text-md text-ink placeholder:text-ink-faint focus:outline-none" />
          </label>
          <p className="px-2.5 text-sm text-ink-muted">{full ? `Ko'pi bilan ${MAX_ASSIGNEES} ta mas'ul` : "Bir nechtasini tanlash mumkin"}</p>
          <div className="max-h-60 max-sm:max-h-none overflow-y-auto">
            {shown.map((s) => {
              const on = value.assignee_ids.includes(s.id)
              return (
                <Option key={s.id} selected={on} onClick={() => toggle(s.id)}>
                  <span className={`flex items-center gap-2 min-w-0 ${!on && full ? "opacity-40" : ""}`}><PersonDot name={s.full_name} url={s.avatar_url} /><span className="truncate">{s.full_name}</span></span>
                </Option>
              )
            })}
            {q.trim() && !staff.some((s) => s.full_name.toLowerCase() === q.trim().toLowerCase()) && (
              <Option onClick={() => outside(q.trim(), close)}>
                <PersonDot name={q} outside />Tashqi: <span className="font-medium">{q.trim()}</span>
              </Option>
            )}
          </div>
          {people.length > 0 && (
            <Option onClick={() => { onChange({ assignee_ids: [], assignee_name: null }); setQ(""); close() }}>
              <X size={16} className="text-ink-muted" />Mas'ullarni olib tashlash
            </Option>
          )}
        </div>
      )}
    </Popover>
  )
}

export function SectionPicker({ value, sections, onChange, row }: { value: string | null; sections: string[]; onChange: (s: string | null) => void; row?: boolean }) {
  const [q, setQ] = useState("")
  const shown = sections.filter((s) => s.toLowerCase().includes(q.trim().toLowerCase()))
  const pick = (s: string | null, close: () => void) => { onChange(s); setQ(""); close() }
  return (
    <Popover title="Bo'lim" trigger={(open, toggle) => row ? (
      <PropRow label="Bo'lim" icon={<Tag size={20} />}
        value={value ? <><span className="size-2 rounded-full shrink-0" style={{ backgroundColor: sectionColor(value, sections) }} /><span>{value}</span></> : "Belgilanmagan"}
        empty={!value} active={open} onClick={toggle} />
    ) : (
      <Pill icon={value ? <span className="size-2 rounded-full" style={{ backgroundColor: sectionColor(value, sections) }} /> : <Tag size={16} />}
        label={value ?? "Bo'lim"} empty={!value} active={open} onClick={toggle} />
    )}>
      {(close) => (
        <div className="flex flex-col gap-1">
          <input autoFocus value={q} onChange={(e) => setQ(e.target.value)} placeholder="Bo'lim nomi…"
            onKeyDown={(e) => { if (e.key === "Enter" && q.trim()) { e.preventDefault(); pick(shown.find((s) => s.toLowerCase() === q.trim().toLowerCase()) ?? q.trim(), close) } }}
            className="h-9 max-sm:h-11 px-2.5 max-sm:px-3 rounded-item bg-surface-sunken text-base max-sm:text-md text-ink placeholder:text-ink-faint focus:outline-none" />
          <div className="max-h-60 max-sm:max-h-none overflow-y-auto">
            {shown.map((s) => (
              <Option key={s} selected={s === value} onClick={() => pick(s, close)}>
                <span className="size-2 rounded-full shrink-0" style={{ backgroundColor: sectionColor(s, sections) }} />{s}
              </Option>
            ))}
            {q.trim() && !sections.some((s) => s.toLowerCase() === q.trim().toLowerCase()) && (
              <Option onClick={() => pick(q.trim(), close)}>Yangi bo'lim: <span className="font-medium">{q.trim()}</span></Option>
            )}
          </div>
          {value && <Option onClick={() => pick(null, close)}><X size={16} className="text-ink-muted" />Bo'limsiz</Option>}
        </div>
      )}
    </Popover>
  )
}

/** Where a task lives: an event, a project (085) or Umumiy (both null) */
export interface TaskHome { event_id: string | null; project_id: string | null }

export function EventPicker({ value, events, projects, onChange, row }: {
  value: TaskHome; events: { id: string; name: string }[]; projects: { id: string; name: string }[]; onChange: (h: TaskHome) => void; row?: boolean
}) {
  const label = events.find((e) => e.id === value.event_id)?.name ?? projects.find((p) => p.id === value.project_id)?.name ?? "Umumiy"
  return (
    <Popover title="Tadbir / loyiha" trigger={(open, toggle) => row ? (
      <PropRow label="Tadbir / loyiha" icon={<CalendarBlank size={20} />} value={label} active={open} onClick={toggle} />
    ) : (
      <Pill icon={<CalendarBlank size={16} />} label={label} active={open} onClick={toggle} />
    )}>
      {(close) => (
        <div className="max-h-72 max-sm:max-h-none overflow-y-auto">
          {events.map((e) => <Option key={e.id} selected={e.id === value.event_id} onClick={() => { onChange({ event_id: e.id, project_id: null }); close() }}>{e.name}</Option>)}
          {projects.length > 0 && <div className="px-2.5 pt-2 pb-1 text-xs font-medium text-ink-faint">Loyihalar</div>}
          {projects.map((p) => (
            <Option key={p.id} selected={p.id === value.project_id} onClick={() => { onChange({ event_id: null, project_id: p.id }); close() }}>
              <FolderSimple size={16} className="text-ink-muted" />{p.name}
            </Option>
          ))}
          <Option selected={!value.event_id && !value.project_id} onClick={() => { onChange({ event_id: null, project_id: null }); close() }}>Umumiy vazifalar</Option>
        </div>
      )}
    </Popover>
  )
}

/** The four statuses as option rows (status picker and the list's status sheet) */
function StatusOptions({ value, onPick }: { value: TaskStatus; onPick: (s: TaskStatus) => void }) {
  return TASK_STATUSES.map((s) => {
    const c = STATUS_VARIANTS[STATUS_VARIANT[s.id]]
    return (
      <Option key={s.id} selected={s.id === value} onClick={() => onPick(s.id)}>
        <span className="sm:hidden"><StatusGlyph status={s.id} size={24} /></span>
        <span className="max-sm:hidden size-2 rounded-full shrink-0" style={{ backgroundColor: c.text }} />{s.label}
      </Option>
    )
  })
}

export function StatusPicker({ value, onChange }: { value: TaskStatus; onChange: (s: TaskStatus) => void }) {
  const v = STATUS_VARIANTS[STATUS_VARIANT[value]]
  return (
    <Popover width={200} title="Holat" trigger={(open, toggle) => (
      <button type="button" onClick={toggle} className="inline-flex items-center gap-1.5 h-8 max-sm:h-10 px-3 max-sm:px-3.5 rounded-full text-sm max-sm:text-base font-medium"
        style={{ backgroundColor: v.bg, color: v.text }}>
        <CircleDashed size={16} />{TASK_STATUSES.find((s) => s.id === value)!.label}
        <span className="sr-only">{open ? "yopish" : "o'zgartirish"}</span>
      </button>
    )}>
      {(close) => <StatusOptions value={value} onPick={(st) => { onChange(st); close() }} />}
    </Popover>
  )
}

/** Phone/tablet: pick one of the four statuses for a task from a list row (long-press on its circle) */
export function StatusSheet({ open, title, value, onPick, onClose }: { open: boolean; title: string; value: TaskStatus; onPick: (s: TaskStatus) => void; onClose: () => void }) {
  return (
    <Sheet open={open} onClose={onClose} title={title}>
      <div className="flex flex-col gap-1 pb-2">
        <StatusOptions value={value} onPick={(st) => { onPick(st); onClose() }} />
      </div>
    </Sheet>
  )
}
