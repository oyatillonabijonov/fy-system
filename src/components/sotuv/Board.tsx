import { useState } from "react"
import { DragDropContext, Droppable, Draggable, type DropResult } from "@hello-pangea/dnd"
import { Phone, Plus } from "@phosphor-icons/react"
import { EdgeScroll } from "@/components/ui/EdgeScroll"
import { sourceLabel, type Lead, type Stage } from "@/lib/supabase/queries/sotuv"
import { useRecordCallResult, useUpdateLead } from "@/hooks/useSotuv"
import { askLossReason } from "@/lib/lossReason"
import { askCallResult } from "@/lib/callResult"
import { addDays, dueLabel } from "@/components/vazifalar/pickers"
import { tashkentClock, tashkentToday } from "@/lib/period"
import { formatNumber } from "@/lib/format"
import { TaskChip, NoTaskChip, StageDot, shortMoney } from "./ui"
import { useTgUnread } from "@/hooks/useTelegram"
import { TgBadge } from "@/components/telegram/TgBadge"
import { offerStageTelegram } from "@/lib/telegramStage"

/** When the deal came in: "Bugun · 10:20", "Kecha · 17:15", "28-sen · 09:00" (Tashkent) */
function cameIn(iso: string, today: string): string {
  const d = new Date(iso)
  const day = tashkentToday(d)
  return day === addDays(today, -1) ? `Kecha · ${tashkentClock(d)}` : dueLabel(day, tashkentClock(d), today)
}

/** AmoCRM-style board: one column per bosqich; dropping a card moves the deal */
export function Board({ stages, leads, today, onOpen, onAdd }: {
  stages: Stage[]
  leads: Lead[]
  today: string
  onOpen: (l: Lead) => void
  onAdd: (stageId: string) => void
}) {
  const update = useUpdateLead()
  const record = useRecordCallResult()
  const { byLead: tgUnread } = useTgUnread()

  const [dragging, setDragging] = useState(false)

  async function onDragEnd(r: DropResult) {
    setDragging(false)
    const to = r.destination?.droppableId
    if (!to || to === r.source.droppableId) return
    if (stages.find((s) => s.id === to)?.is_lost) {
      const loss_reason = await askLossReason()
      if (loss_reason) update.mutate({ id: r.draggableId, patch: { stage_id: to, loss_reason } }, { onSuccess: () => void offerStageTelegram(r.draggableId, to) })
      return
    }
    const stage = stages.find((s) => s.id === to)
    if (stage?.ask_call_result) {
      const call = await askCallResult(`Bitim «${stage.name}» bosqichiga o'tkazilmoqda`)
      if (call) update.mutate({ id: r.draggableId, patch: { stage_id: to }, call }, { onSuccess: () => { if (call.answer === "no_answer") void offerStageTelegram(r.draggableId, to) } })
      return
    }
    update.mutate({ id: r.draggableId, patch: { stage_id: to } }, { onSuccess: () => void offerStageTelegram(r.draggableId, to) })
  }

  return (
    <DragDropContext onDragStart={() => setDragging(true)} onDragEnd={onDragEnd}>
      {/* Below lg the board is a swipe strip: EdgeScroll's arrows would sit on the cards */}
      <div className="max-lg:[&_button[aria-label$=ustunlar]]:hidden">
      <EdgeScroll dragging={dragging} className="flex gap-3 pb-2 min-h-[60vh]">
        {stages.map((s) => {
          const col = leads.filter((l) => l.stage_id === s.id)
          const sum = col.reduce((a, l) => a + l.price, 0)
          const open = !s.is_won && !s.is_lost
          return (
            <div key={s.id} className="w-[85vw] sm:w-[272px] shrink-0 flex flex-col rounded-surface bg-surface-sunken p-2">
              <div className="px-2 pt-1 pb-2">
                <div className="flex items-center gap-2">
                  <StageDot color={s.color} />
                  <span className="flex-1 text-base font-semibold text-ink truncate">{s.name}</span>
                  <span className="text-sm text-ink-muted tabular-nums">{col.length}</span>
                </div>
                <span className="block mt-0.5 pl-4 text-sm text-ink-muted tabular-nums">{formatNumber(sum)} so'm</span>
              </div>
              <Droppable droppableId={s.id}>
                {(provided, snapshot) => (
                  <div ref={provided.innerRef} {...provided.droppableProps}
                    className={`flex-1 flex flex-col gap-2 min-h-[48px] rounded-control transition-colors ${snapshot.isDraggingOver ? "bg-mute-ghost-hover" : ""}`}>
                    {col.map((l, i) => (
                      <Draggable key={l.id} draggableId={l.id} index={i}>
                        {(drag, dragSnap) => (
                          // A div, not a button: Space must reach the drag handle (keyboard drag), Enter opens
                          <div ref={drag.innerRef} {...drag.draggableProps} {...drag.dragHandleProps}
                            role="button" tabIndex={0} onClick={() => onOpen(l)} onKeyDown={(e) => { if (e.key === "Enter") onOpen(l) }}
                            className={`rounded-control bg-surface px-3 py-2.5 flex flex-col gap-1.5 cursor-pointer transition-colors hover:bg-surface-raised max-lg:active:bg-fill ${dragSnap.isDragging ? "ring-1 ring-line" : ""} ${s.is_lost ? "opacity-60" : ""}`}>
                            {/* AmoCRM's card: client, mas'ul · when it came in / the deal's own name or the form's last answer / chips */}
                            <div className="flex items-baseline gap-2">
                              <span className="flex-1 min-w-0 text-base leading-snug line-clamp-2">
                                <span className="font-medium text-ink">{l.client?.full_name ?? l.name}</span>
                                {l.responsible && <span className="text-ink-muted">, {l.responsible.full_name}</span>}
                              </span>
                              <span className="shrink-0 text-sm text-ink-faint tabular-nums">{cameIn(l.created_at, today)}</span>
                            </div>
                            {(() => {
                              // ponytail: the form's last answer (the site's turnover question); a per-voronka "card field" setting if one answer isn't enough
                              const sub = l.client && l.name !== l.client.full_name ? l.name : l.fields.at(-1)?.v
                              return sub && <span className="text-base text-ink truncate max-lg:text-sm max-lg:text-ink-muted">{sub}</span>
                            })()}
                            <div className="flex items-center gap-1.5 flex-wrap">
                              {l.source && l.source !== "manual" && <span className="inline-flex items-center h-6 px-2 rounded-full text-sm bg-surface-sunken text-ink-muted whitespace-nowrap">{sourceLabel(l.source)}</span>}
                              {open && (l.next_task ? <TaskChip onGrey kind={l.next_task.kind} due={l.next_task.due_date} today={today} /> : <NoTaskChip />)}
                              {l.price > 0 && <span className="text-sm text-ink-muted tabular-nums">{shortMoney(l.price)}</span>}
                              <TgBadge n={tgUnread.get(l.id) ?? 0} icon />
                              {s.ask_call_result && (
                                <button type="button" onKeyDown={(e) => e.stopPropagation()}
                                  onClick={async (e) => { e.stopPropagation(); const call = await askCallResult(l.client?.full_name ?? l.name); if (call) record.mutate({ id: l.id, call }) }}
                                  className="inline-flex items-center gap-1 h-6 px-2 rounded-full text-sm bg-surface-sunken text-ink hover:bg-surface-sunken-hover whitespace-nowrap"><Phone size={12} weight="bold" />Qo'ng'iroq natijasi</button>
                              )}
                            </div>
                          </div>
                        )}
                      </Draggable>
                    ))}
                    {provided.placeholder}
                    {open && (
                      <button type="button" onClick={() => onAdd(s.id)}
                        className="flex items-center gap-1.5 h-9 px-2 rounded-full text-sm font-medium text-ink-muted hover:text-ink hover:bg-mute-ghost-hover transition-colors">
                        <Plus size={12} weight="bold" />Bitim
                      </button>
                    )}
                  </div>
                )}
              </Droppable>
            </div>
          )
        })}
      </EdgeScroll>
      </div>
    </DragDropContext>
  )
}
