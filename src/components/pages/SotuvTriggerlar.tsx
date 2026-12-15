import { useState } from "react"
import { Link, Navigate, useSearchParams } from "react-router-dom"
import { ArrowLeft, ClockCounterClockwise, Columns, Rows } from "@phosphor-icons/react"
import { usePipelines, useStages } from "@/hooks/useSotuv"
import { usePatchTrigger, useSetPipelineTriggers, useTriggers } from "@/hooks/useTriggers"
import { useEvents } from "@/hooks/useEvents"
import { useMedia } from "@/hooks/useMedia"
import { Switch } from "@/components/ui/Switch"
import { TriggerBoard, type TriggersView } from "@/components/sotuv/TriggerBoard"
import { TriggerForm } from "@/components/sotuv/TriggerForm"
import { TriggerHistory } from "@/components/sotuv/TriggerHistory"
import { confirmAction } from "@/lib/confirm"
import { toast } from "@/lib/toast"
import { canEnable, draftError, emptyDraft, fireAt, isPast, type Trigger, type TriggerDraft } from "@/lib/triggers"

const VIEW_KEY = "fy_triggers_view"

/** /sotuv/triggerlar?p=<voronka> — the voronka's stage automation (CRM triggers, 118–120) */
export function SotuvTriggerlar() {
  const [params] = useSearchParams()
  const id = params.get("p")
  const { data: pipelines = [], isLoading } = usePipelines()
  const pipeline = pipelines.find((p) => p.id === id)
  const { data: stages = [] } = useStages(id)
  const { data: triggers = [], isLoading: loadingTriggers, isError } = useTriggers(id)
  const { data: events = [] } = useEvents()
  const patch = usePatchTrigger()
  const setAll = useSetPipelineTriggers()
  const phone = useMedia("(width < 64rem)")
  const [view, setViewState] = useState<TriggersView | null>(() => {
    try { const v = localStorage.getItem(VIEW_KEY); return v === "list" || v === "columns" ? v : null } catch { return null }
  })
  const shown: TriggersView = view ?? (phone ? "list" : "columns")
  const setView = (v: TriggersView) => { setViewState(v); try { localStorage.setItem(VIEW_KEY, v) } catch { /* private browsing */ } }
  const [draft, setDraft] = useState<TriggerDraft | null>(null)
  const [history, setHistory] = useState(false)

  if (!isLoading && !pipeline) return <Navigate to="/sotuv" replace />
  if (!pipeline) return <p className="py-12 text-center text-ink-muted">Yuklanmoqda…</p>

  async function toggle(t: Trigger, on: boolean) {
    // a time that has already passed never comes: say so instead of "yoqildi" and silence
    // (the photos' SMS keeps trying until day 14)
    const at = on ? fireAt(t.event_cfg.photos ? { ...t, event_cfg: { ...t.event_cfg, days: 14 } } : t, events.find((e) => e.id === pipeline!.event_id)) : null
    if (at && isPast(at) && !await confirmAction({ title: "Vaqti o'tib ketgan", message: `«${t.name}» ishlashi kerak bo'lgan vaqt o'tgan. Tadbir sanasi o'zgarmasa, u ishlamaydi. Baribir yoqilsinmi?`, confirmLabel: "Yoqish" })) return
    if (on && !canEnable(t)) { toast.error("Avval SMS matnini tanlang"); setDraft(t); return }
    patch.mutate({ id: t.id, enabled: on }, { onSuccess: () => toast.success(on ? "Trigger yoqildi" : "Trigger o'chirildi", on ? undefined : "Navbatdagi amallari bekor bo'ldi") })
  }
  async function move(t: Trigger, stage_id: string | null) {
    const err = draftError({ ...t, stage_id }, stages)
    if (err) { toast.error("Ko'chirib bo'lmadi", err); return }
    if (t.enabled && !await confirmAction({ title: "Trigger ko'chirilsinmi?", message: `«${t.name}» boshqa bosqichda ishlaydi, navbatda turgan amallari bekor bo'ladi.`, confirmLabel: "Ko'chirish" })) return
    patch.mutate({ id: t.id, stage_id }, { onSuccess: () => toast.success("Trigger ko'chirildi") })
  }
  async function toggleAll(on: boolean) {
    if (!on && !await confirmAction({ title: "Hamma triggerlar o'chirilsinmi?", message: `Navbatda turgan amallar (SMS ham) bekor bo'ladi. Har triggerning o'z holati saqlanib qoladi.${pipeline!.triggers_legacy ? " Bu voronkani qayta yoqish faqat admin qo'lida." : ""}`, confirmLabel: "O'chirish", danger: true })) return
    setAll.mutate({ id: pipeline!.id, on }, { onSuccess: () => toast.success(on ? "Triggerlar yoqildi" : "Hamma triggerlar o'chirildi") })
  }

  return (
    <div className="flex flex-col gap-4">
      <div className="flex flex-wrap items-center gap-x-4 gap-y-3">
        <Link to={`/sotuv?p=${pipeline.id}`} aria-label="Voronkaga qaytish" className="size-9 rounded-full flex items-center justify-center text-ink-muted hover:bg-mute-ghost-hover"><ArrowLeft size={20} /></Link>
        <h2 className="text-md font-semibold text-ink truncate mr-auto max-sm:basis-[60%]">{pipeline.name}</h2>
        <label className="inline-flex items-center gap-2 text-base text-ink whitespace-nowrap">
          <Switch on={pipeline.triggers_enabled} label="Voronkadagi hamma triggerlar" onChange={(on) => void toggleAll(on)} />Hamma triggerlar
        </label>
        <div role="radiogroup" aria-label="Ko'rinish" className="inline-flex gap-1 p-1 rounded-control bg-surface-sunken">
          {([["columns", "Ustunlar", Columns], ["list", "Ro'yxat", Rows]] as const).map(([v, label, I]) => (
            <button key={v} type="button" role="radio" aria-checked={shown === v} onClick={() => setView(v)}
              className={`h-7 max-lg:h-9 px-3 flex items-center gap-1.5 rounded-item text-sm font-medium whitespace-nowrap transition-colors ${shown === v ? "bg-surface text-ink" : "text-ink-muted hover:text-ink"}`}>
              <I size={16} />{label}
            </button>
          ))}
        </div>
        <button type="button" onClick={() => setHistory(true)} className="h-control-md px-4 inline-flex items-center gap-1.5 rounded-full bg-surface-sunken text-ink text-base font-medium hover:bg-surface-sunken-hover"><ClockCounterClockwise size={16} />Tarix</button>
      </div>
      {!pipeline.triggers_enabled && (
        <p className="px-4 py-3 rounded-surface bg-surface-sunken text-base text-ink-muted">
          {pipeline.triggers_legacy
            ? "Bu voronka triggerlardan oldin ochilgan, shuning uchun ular o'chiq. Triggerlarni tayyorlab qo'yish mumkin, umumiy tugmani faqat admin yoqa oladi."
            : "Umumiy tugma o'chiq: hech bir trigger ishlamaydi."}
        </p>
      )}
      {loadingTriggers ? <p className="py-12 text-center text-ink-muted">Yuklanmoqda…</p>
        : isError ? <p className="py-12 text-center text-ink-muted">Triggerlar yuklanmadi. Sahifani yangilang.</p> : (
        <div className={pipeline.triggers_enabled ? "" : "opacity-60"}>
          <TriggerBoard view={shown} stages={stages} triggers={triggers} onToggle={(t, on) => void toggle(t, on)} onOpen={setDraft} onAdd={(s) => setDraft(emptyDraft(s))}
            onMove={(t, stage_id) => void move(t, stage_id)} />
        </div>
      )}
      {draft && <TriggerForm key={draft.id ?? "new"} pipeline={pipeline} stages={stages} draft={draft} onClose={() => setDraft(null)} />}
      <TriggerHistory pipelineId={pipeline.id} open={history} onClose={() => setHistory(false)} />
    </div>
  )
}
