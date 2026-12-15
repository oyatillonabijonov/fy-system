import { DragDropContext, Droppable, Draggable, type DropResult } from "@hello-pangea/dnd"
import { ArrowsLeftRight, BellRinging, ChatText, CheckSquare, ListChecks, Plus, UserSwitch, type Icon } from "@phosphor-icons/react"
import { Switch } from "@/components/ui/Switch"
import type { Stage } from "@/lib/supabase/queries/sotuv"
import { actionOf, cardWhen, type Trigger, type TriggerAction } from "@/lib/triggers"
import { StageDot } from "./ui"

const ACTION_ICON: Record<TriggerAction, Icon> = { sms: ChatText, task_open: CheckSquare, tasks_close: ListChecks, stage_set: ArrowsLeftRight, owner_set: UserSwitch, notify_staff: BellRinging }
export type TriggersView = "columns" | "list"

/** The last column: payment, task and time triggers that don't look at the stage (stage_id null) */
type Col = { id: string; stageId: string | null; name: string; color: string | null }
const ALL = "all"
const colsOf = (stages: Stage[]): Col[] => [...stages.map((s) => ({ id: s.id, stageId: s.id, name: s.name, color: s.color })),
  { id: ALL, stageId: null, name: "Hamma ochiq bosqichlar", color: null }]
const Dot = ({ color }: { color: string | null }) => color ? <StageDot color={color} /> : <span className="size-2 rounded-full shrink-0 border border-ink-faint" aria-hidden />

interface Props {
  stages: Stage[]; triggers: Trigger[]
  onToggle: (t: Trigger, on: boolean) => void
  onOpen: (t: Trigger) => void
  onAdd: (stageId: string | null) => void
  onMove: (t: Trigger, stageId: string | null) => void
}

/** The owner asked for both: columns like AmoCRM, and one list down the page (easier on a phone) */
export function TriggerBoard({ view, ...p }: Props & { view: TriggersView }) {
  return view === "columns" ? <Columns {...p} /> : <List {...p} />
}

const AddButton = ({ onClick, className }: { onClick: () => void; className: string }) => (
  <button type="button" onClick={onClick} className={`inline-flex items-center gap-1.5 text-sm text-ink-muted hover:text-ink transition-colors ${className}`}>
    <Plus size={12} weight="bold" />Trigger qo'shish
  </button>
)

function Columns({ stages, triggers, onToggle, onOpen, onAdd, onMove }: Props) {
  function onDragEnd(r: DropResult) {
    const to = r.destination?.droppableId
    const t = triggers.find((x) => x.id === r.draggableId)
    const stageId = to === ALL ? null : to ?? null
    if (t && to && stageId !== t.stage_id) onMove(t, stageId)
  }
  return (
    <DragDropContext onDragEnd={onDragEnd}>
      <div className="flex gap-3 overflow-x-auto pb-2 snap-x lg:snap-none">
        {colsOf(stages).map((s) => {
          const list = triggers.filter((t) => t.stage_id === s.stageId)
          return (
            <div key={s.id} className="w-[80vw] sm:w-[248px] lg:flex-1 lg:min-w-[220px] shrink-0 snap-start flex flex-col rounded-surface bg-surface-sunken p-2">
              <div className="flex items-center gap-2 px-2 pt-1 pb-2">
                <Dot color={s.color} />
                <span className="flex-1 text-base font-semibold text-ink truncate">{s.name}</span>
                <span className="text-sm text-ink-muted tabular-nums">{list.length || ""}</span>
              </div>
              <Droppable droppableId={s.id}>
                {(provided, snap) => (
                  <div ref={provided.innerRef} {...provided.droppableProps}
                    className={`flex flex-col gap-2 min-h-[12px] rounded-control transition-colors ${snap.isDraggingOver ? "bg-mute-ghost-hover" : ""}`}>
                    {list.map((t, i) => {
                      const I = ACTION_ICON[t.action]
                      return (
                        <Draggable key={t.id} draggableId={t.id} index={i}>
                          {(drag, dragSnap) => (
                            // A div, not a button: Space must reach the drag handle, Enter opens
                            <div ref={drag.innerRef} {...drag.draggableProps} {...drag.dragHandleProps} onClick={() => onOpen(t)}
                              onKeyDown={(e) => { if (e.key === "Enter" && e.target === e.currentTarget) onOpen(t) }}
                              className={`rounded-control bg-surface px-3 py-2.5 flex flex-col gap-1 cursor-pointer transition-colors hover:bg-surface-raised ${dragSnap.isDragging ? "ring-1 ring-line" : ""}`}>
                              <span className="flex items-center gap-2 text-sm text-ink-muted">
                                <I size={16} className="shrink-0" /><span className="flex-1">{actionOf(t.action).label}</span>
                                <Switch on={t.enabled} label={t.name} onChange={(on) => onToggle(t, on)} />
                              </span>
                              <span className={`text-base font-medium leading-snug break-words ${t.enabled ? "text-ink" : "text-ink-muted"}`}>{t.name}</span>
                              <span className="text-sm text-ink-muted">{cardWhen(t)}</span>
                            </div>
                          )}
                        </Draggable>
                      )
                    })}
                    {provided.placeholder}
                  </div>
                )}
              </Droppable>
              <AddButton onClick={() => onAdd(s.stageId)} className="h-9 justify-center rounded-full hover:bg-mute-ghost-hover mt-1" />
            </div>
          )
        })}
      </div>
    </DragDropContext>
  )
}

function List({ stages, triggers, onToggle, onOpen, onAdd }: Props) {
  return (
    <ol className="flex flex-col max-w-3xl">
      {colsOf(stages).map((s, i, cols) => {
        const list = triggers.filter((t) => t.stage_id === s.stageId)
        return (
          <li key={s.id} className="grid grid-cols-[12px_minmax(0,1fr)] gap-3 sm:gap-4">
            <span className="flex flex-col items-center pt-2" aria-hidden>
              <Dot color={s.color} />
              {i < cols.length - 1 && <span className="w-px flex-1 bg-line mt-2" />}
            </span>
            <div className="pb-6 flex flex-col gap-2">
              <h3 className="text-base font-semibold text-ink">{s.name}</h3>
              <div className="rounded-surface bg-surface-sunken overflow-hidden">
                <ul>
                  {list.map((t) => {
                    const I = ACTION_ICON[t.action]
                    return (
                      <li key={t.id} className="flex items-center gap-3 pr-4 border-b border-line">
                        <button type="button" onClick={() => onOpen(t)} className="flex-1 min-w-0 flex items-center gap-3 pl-4 py-3 text-left hover:bg-mute-ghost-hover transition-colors">
                          <I size={20} className="shrink-0 text-ink-muted" />
                          <span className="flex-1 min-w-0">
                            <span className={`block text-base font-medium truncate ${t.enabled ? "text-ink" : "text-ink-muted"}`}>{t.name}</span>
                            <span className="block text-sm text-ink-muted truncate">{cardWhen(t)} · {actionOf(t.action).verb}</span>
                          </span>
                        </button>
                        <Switch on={t.enabled} label={t.name} onChange={(on) => onToggle(t, on)} />
                      </li>
                    )
                  })}
                </ul>
                <AddButton onClick={() => onAdd(s.stageId)} className="w-full h-11 px-4" />
              </div>
            </div>
          </li>
        )
      })}
    </ol>
  )
}
