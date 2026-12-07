import { useMemo } from "react"
import { Plus } from "@phosphor-icons/react"
import { type Event } from "@/lib/supabase/queries/events"
import { eventTint } from "@/lib/eventTint"
import { formatDate } from "@/lib/format"
import { eventArchived } from "@/lib/archive"
import { tashkentToday } from "@/lib/period"
import { ArchivePicker } from "@/components/ui/ArchivePicker"

interface EventTabsProps {
  events: Event[]
  selectedId: string
  onSelect: (id: string) => void
  onCreate?: () => void
}

export function EventTabs({ events, selectedId, onSelect, onCreate }: EventTabsProps) {
  const today = tashkentToday()

  const { active, archive } = useMemo(() => {
    const a: Event[] = []
    const ar: Event[] = []
    for (const e of events) (eventArchived(e, today) ? ar : a).push(e)
    // active: nearest upcoming first; archive: most recent first
    a.sort((x, y) => new Date(x.date ?? 0).getTime() - new Date(y.date ?? 0).getTime())
    ar.sort((x, y) => new Date(y.date ?? 0).getTime() - new Date(x.date ?? 0).getTime())
    return { active: a, archive: ar }
  }, [events, today])

  const selected = events.find((e) => e.id === selectedId) ?? null

  // Tabs = active events; if an archive event is selected, surface it as a tab too.
  const tabEvents = useMemo(() => {
    const base = [...active]
    if (selected && !active.some((e) => e.id === selected.id)) base.unshift(selected)
    return base
  }, [active, selected])

  const archiveItems = archive.map((e) => ({ id: e.id, name: e.name, hint: formatDate(e.date), dot: eventTint(e.name) }))
  const chip = "shrink-0 h-9 px-3.5 rounded-full text-sm font-medium whitespace-nowrap flex items-center gap-2"

  return (
    <>
    {/* Phones and tablets: one scrolling chip strip */}
    <div className="lg:hidden flex gap-2 overflow-x-auto no-scrollbar -mx-4 px-4">
      {tabEvents.map((e) => (
        <button key={e.id} type="button" onClick={() => onSelect(e.id)} aria-current={e.id === selectedId ? "true" : undefined}
          className={`${chip} max-w-[240px] ${e.id === selectedId ? "bg-accent text-ink-on-accent" : "bg-surface-sunken text-ink"}`}>
          <span className="size-2 rounded-full shrink-0" style={{ backgroundColor: eventTint(e.name) }} />
          <span className="truncate">{e.name}</span>
        </button>
      ))}
      <ArchivePicker mobile items={archiveItems} selectedId={selectedId} onPick={onSelect} chipClass={`${chip} bg-surface-sunken text-ink-muted`} />
      {onCreate && (
        <button type="button" onClick={onCreate} aria-label="Yangi tadbir" className={`${chip} bg-surface-sunken text-ink-muted`}>
          <Plus size={16} /> Yangi
        </button>
      )}
    </div>

    <div className="max-lg:hidden flex items-start sm:items-center gap-2">
      <div className="flex flex-wrap sm:flex-nowrap items-center gap-1 sm:overflow-x-auto no-scrollbar flex-1 min-w-0">

        {tabEvents.map((e) => {
          const isSel = e.id === selectedId
          return (
            <button
              key={e.id}
              onClick={() => onSelect(e.id)}
              title={e.name}
              aria-current={isSel ? "true" : undefined}
              className={`flex items-center gap-2 h-control-md px-3.5 rounded-full max-w-full sm:max-w-[220px] shrink-0 whitespace-nowrap text-base font-medium transition-colors ${
                isSel
                  ? "bg-mute-soft text-ink"
                  : "text-ink-muted hover:bg-mute-ghost-hover hover:text-ink"
              }`}
            >
              <span
                className="size-2 rounded-full shrink-0"
                style={{ backgroundColor: eventTint(e.name) }}
              />
              <span className="truncate">{e.name}</span>
            </button>
          )
        })}

        {onCreate && (
          <button
            onClick={onCreate}
            title="Yangi tadbir"
            aria-label="Yangi tadbir"
            className="flex items-center justify-center size-9 shrink-0 rounded-full text-ink-muted hover:bg-mute-ghost-hover hover:text-ink transition-colors"
          >
            <Plus size={16} />
          </button>
        )}
      </div>

      <ArchivePicker items={archiveItems} selectedId={selectedId} onPick={onSelect} />
    </div>
  </>
  )
}
