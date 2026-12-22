import { useState, type ReactNode } from "react"
import { ArrowClockwise, MagnifyingGlass, Warning } from "@phosphor-icons/react"
import { Sheet } from "@/components/ui/Sheet"
import { INPUT, LABEL } from "@/components/moliya/PaymentActionModals"
import { useApplyToExisting, usePatchTrigger, useSaveTrigger, useSendTestSms, useSmsPreview, useTriggerTexts } from "@/hooks/useTriggers"
import { useSetSmsTemplateTag, useSyncSmsTemplates } from "@/hooks/useSms"
import { useUsers } from "@/hooks/useUsers"
import { useEvents } from "@/hooks/useEvents"
import { TASK_KINDS, type Pipeline, type Stage } from "@/lib/supabase/queries/sotuv"
import { applyToExisting, type TextScope, type TriggerText } from "@/lib/supabase/queries/triggers"
import { KIND_LABEL } from "@/lib/supabase/queries/sms"
import { CLIENT_BLANKS, queuedLabel, smsParts } from "@/lib/sms"
import { formatDate } from "@/lib/format"
import { LOSS_REASONS } from "@/lib/lossReason"
import { confirmAction } from "@/lib/confirm"
import { errorDetail, toast } from "@/lib/toast"
import { ACTIONS, EVENTS, PRESETS, UNITS, actionOf, applyPreset, canEnable, defaultEventCfg, draftError, emptiesQueue, eventOf, fireAt, isPast, type ActionCfg, type DelayUnit, type EventCfg, type TaskDue, type TriggerDraft } from "@/lib/triggers"

const choice = (on: boolean) =>
  `h-control-md max-sm:h-12 px-4 rounded-full text-base font-medium whitespace-nowrap transition-colors ${on ? "bg-accent text-ink-on-accent" : "bg-surface-sunken text-ink hover:bg-surface-sunken-hover"}`
const Field = ({ label, children }: { label: string; children: ReactNode }) => (
  <div className="flex flex-col gap-1.5"><span className={LABEL}>{label}</span>{children}</div>
)

/** Build or edit one trigger: event + when + action. New ones are saved off; a preset only fills the fields. */
export function TriggerForm({ pipeline, stages, draft, onClose }: { pipeline: Pipeline; stages: Stage[]; draft: TriggerDraft; onClose: () => void }) {
  const [d, setD] = useState(draft)
  const [custom, setCustom] = useState(draft.delay_amount > 0 && !(draft.delay_amount === 5 && draft.delay_unit === "min"))
  const [error, setError] = useState<string | null>(null)
  const [existing, setExisting] = useState(false)
  const save = useSaveTrigger()
  const patch = usePatchTrigger()
  const apply = useApplyToExisting()
  const set = (p: Partial<TriggerDraft>) => { setD((x) => ({ ...x, ...p })); setError(null) }
  const cfg = (p: Partial<ActionCfg>) => set({ action_cfg: { ...d.action_cfg, ...p } })
  const isNew = !d.id
  const ev = eventOf(d.event)
  const { data: events = [] } = useEvents()
  // why "Hozirgi bitimlarga ham" can't be ticked (null = it can)
  const noApply = !pipeline.triggers_enabled ? "Voronkaning umumiy tugmasi o'chiq" : !d.event.startsWith("stage_enter") ? "Bu voqea faqat bundan keyin sodir bo'lganda ishlaydi"
    : !canEnable(d) ? "Avval SMS matnini tanlang" : null
  const canApply = !noApply
  const five = !custom && d.delay_amount === 5 && d.delay_unit === "min"

  async function submit() {
    if (save.isPending) return
    const err = draftError(d, stages) ?? (d.enabled && !canEnable(d) ? "Trigger yoqilgan: avval SMS matnini tanlang" : null)
    if (err) { setError(err); return }
    if (emptiesQueue(draft, d) && !await confirmAction({
      title: "Navbat bekor bo'ladi", message: "Trigger yoqilgan. O'zgarish saqlansa, navbatda kutayotgan amallari bekor bo'ladi, yangi sozlama keyingi bitimlarga ishlaydi.", confirmLabel: "Saqlash",
    })) return
    const name = d.name.trim() || actionOf(d.action).verb
    let id: string
    try { id = await save.mutateAsync({ ...d, name, pipeline_id: pipeline.id }) } catch (e) { setError(errorDetail(e)); return }
    onClose()
    if (!existing || !canApply) { toast.success(isNew ? "Trigger qo'shildi" : "Trigger saqlandi", isNew ? "U o'chiq holda — tugmasidan yoqing" : undefined); return }
    // The form is gone by now, so every ending of these steps says where things stand
    try {
      const n = await applyToExisting(id, false)
      if (n.leads === 0) { toast.success("Trigger saqlandi", "Hozir bu bosqichda mos bitim yo'q"); return }
      const ok = await confirmAction({
        title: "Hozirgi bitimlarga ham qo'llansinmi?",
        message: `${n.leads} ta bitim${n.sms ? `, ko'pi bilan ${n.sms} ta SMS` : ""}. Trigger yoqiladi va shu bitimlar navbatga qo'yiladi; vaqti o'tganlari darhol bajariladi.`,
        confirmLabel: "Qo'llash",
      })
      if (!ok) { toast.success("Trigger saqlandi", "Hozirgi bitimlarga qo'llanmadi"); return }
      await patch.mutateAsync({ id, enabled: true })
      const r = await apply.mutateAsync({ id })
      toast.success("Trigger yoqildi", `${r.leads} ta bitim navbatga qo'yildi`)
    } catch (e) { toast.error("Trigger saqlandi, lekin hozirgi bitimlarga qo'llanmadi", errorDetail(e)) }
  }

  async function copy() {
    if (save.isPending) return
    const err = draftError(d, stages)
    if (err) { setError(err); return }
    try {
      await save.mutateAsync({ ...d, id: undefined, name: `${d.name.trim() || actionOf(d.action).verb} (nusxa)`, pipeline_id: pipeline.id })
      toast.success("Nusxa qo'shildi", "U o'chiq holda turibdi"); onClose()
    } catch (e) { setError(errorDetail(e)) }
  }
  async function archive() {
    if (!await confirmAction({ title: "Trigger o'chirilsinmi?", message: `«${d.name}» olib tashlanadi, navbatdagi amallari bekor bo'ladi. Tarixi saqlanadi.`, confirmLabel: "O'chirish", danger: true })) return
    patch.mutate({ id: d.id!, archived_at: new Date().toISOString() }, { onSuccess: onClose })
  }

  return (
    <Sheet open onClose={onClose} title={isNew ? "Yangi trigger" : "Trigger"} className="sm:max-w-3xl"
      footer={
        <>
          {!isNew && <button type="button" onClick={() => void archive()} className="h-control-md px-3 rounded-full text-base font-medium text-danger-text hover:bg-danger-soft">O'chirish</button>}
          {!isNew && <button type="button" onClick={() => void copy()} className="h-control-md px-3 rounded-full text-base font-medium text-ink hover:bg-mute-ghost-hover">Nusxalash</button>}
          <button type="button" onClick={() => void submit()} disabled={save.isPending}
            className="ml-auto max-sm:flex-1 h-control-md max-sm:h-12 px-6 rounded-full bg-accent text-ink-on-accent text-base font-medium hover:bg-accent-hover disabled:opacity-40">Saqlash</button>
        </>
      }>
      {isNew && (
        <div className="flex flex-col gap-1.5 pb-5">
          <span className={LABEL}>Tayyor shablon (ixtiyoriy — faqat maydonlarni to'ldiradi)</span>
          <div className="flex flex-wrap gap-1.5">
            {PRESETS.map((x) => (
              <button key={x.name} type="button" onClick={() => { set(applyPreset(d, x, stages[0]?.id)); setCustom(x.delay_amount > 0 && x.delay_amount !== 5) }}
                className={`h-8 px-3 rounded-full text-sm font-medium transition-colors ${d.name === x.name ? "bg-accent text-ink-on-accent" : "bg-surface-sunken text-ink hover:bg-surface-sunken-hover"}`}>{x.name}</button>
            ))}
          </div>
        </div>
      )}
      <div className="grid gap-5 sm:grid-cols-[minmax(0,5fr)_minmax(0,7fr)] sm:gap-6">
        <div className="flex flex-col gap-4">
          <Field label="Bosqich">
            <select aria-label="Bosqich" value={d.stage_id ?? ""} onChange={(e) => set({ stage_id: e.target.value || null })} className={INPUT}>
              {stages.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}
              <option value="">Hamma ochiq bosqichlar</option>
            </select>
          </Field>
          <Field label="Voqea">
            <select aria-label="Voqea" value={d.event} onChange={(e) => {
              const event = e.target.value as TriggerDraft["event"]
              // a time event has its own clock: no delay; leaving one drops its settings
              set({ event, event_cfg: defaultEventCfg(event), ...(eventOf(event).time ? { delay_amount: 0, delay_unit: "min" as const } : {}) })
              if (eventOf(event).time) setCustom(false)
            }} className={INPUT}>
              {[...new Set(EVENTS.map((x) => x.group))].map((g) => (
                <optgroup key={g} label={g}>
                  {EVENTS.filter((x) => x.group === g).map((x) => <option key={x.id} value={x.id} disabled={!d.stage_id && !x.all}>{x.label}</option>)}
                </optgroup>
              ))}
            </select>
          </Field>
          {ev.time ? <TimeCfg event={d.event} cfg={d.event_cfg} linked={!!pipeline.event_id} fires={fireAt(d, events.find((e) => e.id === pipeline.event_id))} onChange={(p) => set({ event_cfg: { ...d.event_cfg, ...p } })} /> : <Field label="Qachon bajarilsin">
            <div className="flex flex-wrap gap-1.5">
              <button type="button" onClick={() => { setCustom(false); set({ delay_amount: 0, delay_unit: "min" }) }} className={choice(!custom && d.delay_amount === 0)}>Darhol</button>
              <button type="button" onClick={() => { setCustom(false); set({ delay_amount: 5, delay_unit: "min" }) }} className={choice(five)}>5 daqiqa</button>
              <button type="button" onClick={() => { setCustom(true); if (d.delay_amount === 0 || five) set({ delay_amount: 1, delay_unit: "day" }) }} className={choice(custom)}>Boshqa</button>
            </div>
            {custom && (
              <div className="flex items-center gap-2">
                <Amount value={d.delay_amount} onChange={(n) => set({ delay_amount: n })} />
                <select value={d.delay_unit} onChange={(e) => set({ delay_unit: e.target.value as DelayUnit })} aria-label="Birligi" className={`${INPUT} w-auto`}>
                  {UNITS.map((u) => <option key={u.id} value={u.id}>{u.label}</option>)}
                </select>
                <span className="text-base text-ink-muted">keyin</span>
              </div>
            )}
            <span className="text-sm text-ink-muted">{d.stage_id ? "Vaqti kelganda bitim hali shu bosqichda bo'lsagina bajariladi" : "Vaqti kelganda bitim hali ochiq bo'lsagina bajariladi"}</span>
            {ev.group === "To'lov" && !pipeline.event_id && <span className="text-sm text-warning-text">Voronka tadbirga bog'lanmagan: to'lovni bitimga bog'lab bo'lmaydi, trigger ishlamaydi</span>}
          </Field>}
          <Field label="Nomi">
            <input aria-label="Nomi" value={d.name} onChange={(e) => set({ name: e.target.value })} placeholder={actionOf(d.action).verb} className={INPUT} />
          </Field>
        </div>
        <div className="flex flex-col gap-4 min-w-0">
          <Field label="Nima qilsin">
            <select aria-label="Nima qilsin" value={d.action} onChange={(e) => set({ action: e.target.value as TriggerDraft["action"], action_cfg: defaults(e.target.value as TriggerDraft["action"]) })} className={INPUT}>
              {ACTIONS.map((a) => <option key={a.id} value={a.id}>{a.verb}</option>)}
            </select>
          </Field>
          {d.action === "sms" && <SmsCfg pipeline={pipeline} cfg={d.action_cfg} onChange={cfg} />}
          {d.action === "task_open" && <TaskCfg cfg={d.action_cfg} onChange={cfg} />}
          {d.action === "tasks_close" && (
            <div className="flex flex-wrap gap-1.5">
              <button type="button" onClick={() => cfg({ scope: "all" })} className={choice((d.action_cfg.scope ?? "all") === "all")}>Hammasi</button>
              <button type="button" onClick={() => cfg({ scope: "trigger" })} className={choice(d.action_cfg.scope === "trigger")}>Faqat trigger ochganlari</button>
            </div>
          )}
          {d.action === "stage_set" && <StageCfg stages={stages} from={d.stage_id ?? ""} cfg={d.action_cfg} onChange={cfg} />}
          {d.action === "notify_staff" && <NotifyCfg cfg={d.action_cfg} onChange={cfg} />}
          {d.action === "owner_set" && <OwnerCfg cfg={d.action_cfg} onChange={cfg} />}
          <label className="flex items-start gap-2.5 text-base text-ink cursor-pointer pt-1">
            <input type="checkbox" checked={existing && canApply} disabled={!canApply} onChange={(e) => setExisting(e.target.checked)} className="mt-1 size-4 accent-[var(--ds-color-accent)]" />
            <span className={canApply ? "" : "text-ink-muted"}>Hozirgi bitimlarga ham qo'llash<span className="block text-sm text-ink-muted">{noApply ?? "Saqlangach nechta bitim va SMS ekani ko'rsatiladi va tasdiq so'raladi"}</span></span>
          </label>
        </div>
      </div>
      {error && <p role="alert" className="mt-4 px-3 py-2 rounded-control text-sm font-medium bg-danger-soft text-danger-dark">{error}</p>}
    </Sheet>
  )
}

const defaults = (a: TriggerDraft["action"]): ActionCfg =>
  a === "task_open" ? { text: "", kind: "call", due: { type: "after", amount: 0, unit: "min" }, assignee: "owner" }
    : a === "tasks_close" ? { scope: "all" } : a === "notify_staff" ? { to: "owner", text: "" } : a === "owner_set" ? { mode: "round_robin", users: [] } : {}

/** The clock of a time event: N days before / after the event at a time, or an exact moment; before/after can go to the
 *  event's paying participants instead of the voronka's bitimlar (SMS only) */
function TimeCfg({ event, cfg, linked, fires, onChange }: { event: TriggerDraft["event"]; cfg: EventCfg; linked: boolean; fires: Date | null; onChange: (p: Partial<EventCfg>) => void }) {
  if (event === "at_datetime") {
    return (
      <Field label="Sana va soat">
        <input type="datetime-local" aria-label="Sana va soat" value={cfg.at ?? ""} onChange={(e) => onChange({ at: e.target.value.slice(0, 16) })} className={INPUT} />
        <span className="text-sm text-ink-muted">Shu paytda bosqichda turgan bitimlarga bir marta ishlaydi</span>
      </Field>
    )
  }
  const before = event === "event_before"
  return (
    <>
      <Field label="Qachon">
        <div className="flex flex-wrap items-center gap-2">
          <Amount min={0} value={cfg.days ?? 1} onChange={(n) => onChange({ days: n })} suffix={before ? "kun oldin," : "kun keyin,"} />
          <span className="w-32 shrink-0"><input type="time" aria-label="Soati" value={cfg.at ?? "11:00"} onChange={(e) => { if (e.target.value) onChange({ at: e.target.value }) }} className={INPUT} /></span>
        </div>
        {!linked ? <span className="text-sm text-warning-text">Voronka tadbirga bog'lanmagan: bog'lanmaguncha bu trigger ishlamaydi</span>
          : fires && isPast(fires) && !cfg.photos ? <span className="text-sm text-warning-text">Bu vaqt o'tib ketgan ({fireLabel(fires)}): tadbir sanasi o'zgarmasa, trigger ishlamaydi</span>
          : <span className="text-sm text-ink-muted">{fires ? `${fireLabel(fires)} da ishlaydi — ` : ""}{before ? "tadbirning birinchi kunidan" : "tadbirning oxirgi kunidan"} hisoblanadi</span>}
      </Field>
      <Field label="Kimga">
        <div className="flex flex-wrap gap-1.5">
          <button type="button" aria-pressed={cfg.audience !== "participants"} onClick={() => onChange({ audience: "leads", photos: undefined })} className={choice(cfg.audience !== "participants")}>Bitimlar</button>
          <button type="button" aria-pressed={cfg.audience === "participants"} onClick={() => onChange({ audience: "participants" })} className={choice(cfg.audience === "participants")}>To'lagan ishtirokchilar</button>
        </div>
        {!before && cfg.audience === "participants" && (
          <label className="flex items-start gap-2.5 text-base text-ink cursor-pointer pt-1">
            <input type="checkbox" checked={!!cfg.photos} onChange={(e) => onChange({ photos: e.target.checked || undefined })} className="mt-1 size-4 accent-[var(--ds-color-accent)]" />
            <span>Tadbir suratlari<span className="block text-sm text-ink-muted">Rasmlar havolasi qo'yilmaguncha kutadi (14 kungacha). SMS matnida tadbirning qisqa havolasi bo'lishi kerak: tadbir sahifasi → Suratlar</span></span>
          </label>
        )}
        {cfg.audience === "participants" && <span className="text-sm text-ink-muted">Tadbir ro'yxatidagi to'lov qilganlar, voronkada bitimi bo'lmasa ham. Bitta raqamga bitta SMS</span>}
      </Field>
    </>
  )
}

function NotifyCfg({ cfg, onChange }: CfgProps) {
  const { data: users = [] } = useUsers()
  const owner = (cfg.to ?? "owner") === "owner"
  const sel = cfg.users ?? []
  return (
    <>
      <Field label="Kimga">
        <div className="flex flex-wrap gap-1.5">
          <button type="button" aria-pressed={owner} onClick={() => onChange({ to: "owner" })} className={choice(owner)}>Bitim mas'uli</button>
          <button type="button" aria-pressed={!owner} onClick={() => onChange({ to: "users" })} className={choice(!owner)}>Tanlangan xodimlar</button>
        </div>
        {!owner && (
          <div className="flex flex-wrap gap-1.5 pt-1">
            {users.filter((u) => u.is_active).map((u) => {
              const on = sel.includes(u.id)
              return <button key={u.id} type="button" aria-pressed={on} onClick={() => onChange({ users: on ? sel.filter((x) => x !== u.id) : [...sel, u.id] })}
                className={`h-9 max-sm:h-11 px-3 rounded-full text-sm font-medium transition-colors ${on ? "bg-accent text-ink-on-accent" : "bg-surface-sunken text-ink hover:bg-surface-sunken-hover"}`}>{u.full_name}</button>
            })}
          </div>
        )}
        <span className="text-sm text-ink-muted">Telegram bot orqali boradi: xodim botda Start bosgan bo'lishi kerak</span>
      </Field>
      <Field label="Xabar">
        <input aria-label="Xabar matni" value={cfg.text ?? ""} onChange={(e) => onChange({ text: e.target.value })} placeholder="Masalan: to'lov tushdi" className={INPUT} />
        <span className="text-sm text-ink-muted">Mijoz ismi, bosqichi va bitim havolasi o'zi qo'shiladi</span>
      </Field>
    </>
  )
}

const fireLabel = (d: Date) => { const s = new Date(d.getTime() + 5 * 3600_000).toISOString(); return `${formatDate(s.slice(0, 10))}, ${s.slice(11, 16)}` }

type CfgProps = { cfg: ActionCfg; onChange: (p: Partial<ActionCfg>) => void }

function TaskCfg({ cfg, onChange }: CfgProps) {
  const { data: users = [] } = useUsers()
  const due: TaskDue = cfg.due ?? { type: "after", amount: 0, unit: "min" }
  const setDue = (p: Partial<TaskDue>) => onChange({ due: { ...due, ...p } })
  const now = due.type === "after" && !due.amount
  return (
    <>
      <Field label="Vazifa">
        <div className="flex gap-2">
          <select value={cfg.kind ?? "call"} onChange={(e) => onChange({ kind: e.target.value as ActionCfg["kind"] })} aria-label="Turi" className={`${INPUT} w-auto`}>
            {TASK_KINDS.map((k) => <option key={k.id} value={k.id}>{k.label}</option>)}
          </select>
          <input value={cfg.text ?? ""} onChange={(e) => onChange({ text: e.target.value })} placeholder="Masalan: qayta qo'ng'iroq qiling" aria-label="Vazifa matni" className={INPUT} />
        </div>
      </Field>
      <Field label="Muddati">
        <select value={now ? "now" : due.type} onChange={(e) => {
          const v = e.target.value
          setDue(v === "now" ? { type: "after", amount: 0, unit: "min" } : v === "after" ? { type: "after", amount: 1, unit: "day" } : v === "work_hours" ? { type: "work_hours", amount: 1 } : { type: "next_workday", at: "11:00" })
        }} className={INPUT}>
          <option value="now">Darhol</option>
          <option value="work_hours">Ish soati ichida (du–sha 9:00–18:00)</option>
          <option value="next_workday">Keyingi ish kuni</option>
          <option value="after">Ma'lum vaqtdan keyin</option>
        </select>
        {due.type === "work_hours" && <Amount value={due.amount ?? 1} onChange={(n) => setDue({ amount: n })} suffix="ish soati" />}
        {due.type === "next_workday" && <input type="time" value={due.at ?? "11:00"} onChange={(e) => setDue({ at: e.target.value || "11:00" })} aria-label="Soati" className={INPUT} />}
        {due.type === "after" && !now && (
          <div className="flex items-center gap-2">
            <Amount value={due.amount ?? 1} onChange={(n) => setDue({ amount: n })} />
            <select value={due.unit ?? "day"} onChange={(e) => setDue({ unit: e.target.value as DelayUnit })} aria-label="Birligi" className={`${INPUT} w-auto`}>
              {UNITS.map((u) => <option key={u.id} value={u.id}>{u.label}</option>)}
            </select>
          </div>
        )}
      </Field>
      <Field label="Mas'ul">
        <select value={cfg.assignee ?? "owner"} onChange={(e) => onChange({ assignee: e.target.value })} className={INPUT}>
          <option value="owner">Bitim mas'uli</option>
          {users.filter((u) => u.is_active).map((u) => <option key={u.id} value={u.id}>{u.full_name}</option>)}
        </select>
      </Field>
    </>
  )
}

/** min–999. May be empty while typing (so "1" can become "2", not "12"); leaving it empty puts the last number back */
function Amount({ value, onChange, suffix, min = 1 }: { value: number; onChange: (n: number) => void; suffix?: string; min?: number }) {
  const [text, setText] = useState<string | null>(null)
  return (
    <span className="flex items-center gap-2">
      <span className="w-20 shrink-0"><input inputMode="numeric" value={text ?? String(value)} aria-label="Soni" onFocus={(e) => e.target.select()} onBlur={() => setText(null)}
        onChange={(e) => { const v = e.target.value.replace(/\D/g, "").slice(0, 3); setText(v); if (v !== "" && Number(v) >= min) onChange(Number(v)) }} className={INPUT} /></span>
      {suffix && <span className="text-base text-ink-muted whitespace-nowrap">{suffix}</span>}
    </span>
  )
}

function StageCfg({ stages, from, cfg, onChange }: CfgProps & { stages: Stage[]; from: string }) {
  const lost = stages.find((s) => s.id === cfg.stage_id)?.is_lost
  return (
    <>
      <Field label="Qaysi bosqichga">
        <select value={cfg.stage_id ?? ""} onChange={(e) => onChange({ stage_id: e.target.value, loss_reason: undefined })} className={INPUT}>
          <option value="" disabled>Tanlang</option>
          {stages.filter((s) => s.id !== from).map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}
        </select>
      </Field>
      {lost && (
        <Field label="Yutqazish sababi">
          <select value={cfg.loss_reason ?? ""} onChange={(e) => onChange({ loss_reason: e.target.value })} className={INPUT}>
            <option value="" disabled>Tanlang</option>
            {LOSS_REASONS.map((r) => <option key={r} value={r}>{r}</option>)}
          </select>
        </Field>
      )}
    </>
  )
}

function OwnerCfg({ cfg, onChange }: CfgProps) {
  const { data: users = [] } = useUsers()
  const rr = (cfg.mode ?? "round_robin") === "round_robin"
  const sel = cfg.users ?? []
  const list = users.filter((u) => u.is_active && (u.department === "sotuv" || sel.includes(u.id)))
  return (
    <>
      <div className="flex flex-wrap gap-1.5">
        <button type="button" onClick={() => onChange({ mode: "round_robin" })} className={choice(rr)}>Navbat bilan</button>
        <button type="button" onClick={() => onChange({ mode: "user", users: sel.slice(0, 1) })} className={choice(!rr)}>Aniq xodim</button>
      </div>
      <Field label={rr ? "Kimlar o'rtasida" : "Kimga"}>
        <div className="flex flex-wrap gap-1.5">
          {list.map((u) => {
            const turns = sel.filter((x) => x === u.id).length, on = turns > 0   // a name may hold several turns (126)
            return (
              <button key={u.id} type="button" aria-pressed={on}
                onClick={() => onChange({ users: rr ? (on ? sel.filter((x) => x !== u.id) : [...sel, u.id]) : [u.id] })}
                className={`h-9 max-sm:h-11 px-3 rounded-full text-sm font-medium transition-colors ${on ? "bg-accent text-ink-on-accent" : "bg-surface-sunken text-ink hover:bg-surface-sunken-hover"}`}>{u.full_name}{turns > 1 && ` ×${turns}`}</button>
            )
          })}
          {list.length === 0 && <p className="text-sm text-ink-muted">Sotuv bo'limida faol xodim yo'q</p>}
        </div>
      </Field>
    </>
  )
}

const SCOPES: { id: "this" | "general" | "all"; label: string }[] = [{ id: "this", label: "Shu tadbir" }, { id: "general", label: "Umumiy" }, { id: "all", label: "Hammasi" }]
const WARN: Partial<Record<TextScope, string>> = {
  other: "Bu matn boshqa tadbirga belgilangan. Shu voronkaning mijozlariga boshqa tadbir haqida SMS ketadi.",
  untagged: "Bu matnga tadbir belgisi qo'yilmagan. Matnda boshqa tadbirning sanasi yoki nomi yo'qligini tekshiring.",
}

function SmsCfg({ pipeline, cfg, onChange }: CfgProps & { pipeline: Pipeline }) {
  const { data: texts = [], isLoading, refetch } = useTriggerTexts(pipeline.id, true)
  const tagText = useSetSmsTemplateTag()
  const { data: events = [] } = useEvents()
  const { data: users = [] } = useUsers()
  const sync = useSyncSmsTemplates()
  const test = useSendTestSms()
  const [tab, setTab] = useState<"this" | "general" | "all">(pipeline.event_id ? "this" : "all")
  const [q, setQ] = useState("")
  const [to, setTo] = useState("")
  const s = q.trim().toLowerCase()
  const picked = texts.find((t) => cfg.template_id && t.ids.includes(cfg.template_id))
  const { data: sample } = useSmsPreview(pipeline.id, picked?.id)
  // the chosen text stays on top whatever the tab, so an open trigger always shows what it sends
  const rest = texts.filter((t) => t !== picked && (tab === "all" || t.scope === tab) && (!s || t.text.toLowerCase().includes(s)))
  const shown = picked ? [picked, ...rest] : rest
  const tag = (t: TriggerText) => t.is_general ? "Umumiy" : t.event_id ? events.find((e) => e.id === t.event_id)?.name ?? "Boshqa tadbir" : "Belgisiz"

  async function pick(t: TriggerText) {
    const warn = WARN[t.scope]
    if (warn && !await confirmAction({ title: t.scope === "other" ? "Boshqa tadbirning matni" : "Belgisiz matn", message: warn, confirmLabel: "Baribir tanlash" })) return
    onChange({ template_id: t.id })
  }
  async function sendTest() {
    try {
      const r = await test.mutateAsync({ templateId: cfg.template_id!, staffId: to, pipelineId: pipeline.id })
      if (r.dry) toast.info("Sinov rejimi yoqiq", `${r.phone} sinov raqamlari ro'yxatida yo'q — SMS yuborilmadi`)
      else if (r.send_at) toast.info("Sinov SMS navbatda", `${r.phone} · ${queuedLabel("promo", r.send_at)}`)
      else toast.success("Sinov SMS yuborildi", r.phone)
    } catch (e) { toast.error("Sinov SMS ketmadi", errorDetail(e)) }
  }

  return (
    <Field label="SMS matni (Eskiz tasdiqlagan)">
      <div className="flex flex-wrap items-center gap-1.5">
        {SCOPES.map((x) => <button key={x.id} type="button" onClick={() => setTab(x.id)} className={`h-8 px-3 rounded-full text-sm font-medium transition-colors ${tab === x.id ? "bg-accent text-ink-on-accent" : "bg-surface-sunken text-ink hover:bg-surface-sunken-hover"}`}>{x.label}</button>)}
        <button type="button" onClick={() => sync.mutate(undefined, { onSuccess: () => void refetch() })} disabled={sync.isPending} aria-label="Eskiz'dan yangilash" title="Eskiz'dan yangilash"
          className="ml-auto size-8 rounded-full flex items-center justify-center text-ink-muted hover:bg-mute-ghost-hover disabled:opacity-40"><ArrowClockwise size={16} className={sync.isPending ? "animate-spin" : ""} /></button>
      </div>
      {!pipeline.event_id && <p className="text-sm text-ink-muted">Voronka tadbirga bog'lanmagan. Voronka sozlamalarida bog'lasangiz, o'z tadbirining matnlari birinchi chiqadi.</p>}
      {texts.length > 6 && (
        <span className="relative">
          <MagnifyingGlass size={16} className="absolute left-3 top-1/2 -translate-y-1/2 text-ink-faint" />
          <input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Qidirish…" aria-label="Matn qidirish" className={`${INPUT} pl-9`} />
        </span>
      )}
      <div role="radiogroup" aria-label="SMS matni" className="flex flex-col gap-2 max-h-[38vh] sm:max-h-80 overflow-y-auto overscroll-contain">
        {isLoading ? <p className="py-6 text-center text-ink-muted">Yuklanmoqda…</p>
          : shown.length === 0 ? <p className="py-6 text-center text-sm text-ink-muted">{texts.length === 0 ? "Tasdiqlangan matn yo'q. SMS → Shablonlar'da qo'shing." : "Bu bo'limda matn yo'q"}</p>
          : shown.map((t) => {
            const on = t === picked
            const { parts } = smsParts(t.text)
            return (
              <button key={t.id} type="button" role="radio" aria-checked={on} onClick={() => void pick(t)}
                className={`text-left rounded-control border p-3 flex flex-col gap-1 transition-colors ${on ? "border-line-focus bg-surface-sunken" : "border-line hover:bg-mute-ghost-hover"}`}>
                <span className="text-sm text-ink-muted">{tag(t)} · {KIND_LABEL[t.kind]} · {t.text.length} belgi, {parts} SMS{t.eskiz_id ? ` · №${t.eskiz_id}` : ""}</span>
                <span className="text-base text-ink whitespace-pre-line break-words">{t.text}</span>
              </button>
            )
          })}
      </div>
      {picked && sample && (
        <div className="rounded-control bg-surface-sunken p-3 flex flex-col gap-1">
          <span className="text-sm text-ink-muted">Namuna{sample.lead ? ` · ${sample.lead} bitimi` : ""} · {smsParts(sample.text).parts} SMS</span>
          <span className="text-base text-ink whitespace-pre-line break-words">{sample.text}</span>
          {sample.examples.length > 0 && <span className="text-sm text-warning-text">Misol uchun qo'yildi: {sample.examples.map((k) => CLIENT_BLANKS[k] ?? k).join(", ")}. Haqiqiy bitimda bu ma'lumot bo'lmasa, SMS ketmaydi</span>}
        </div>
      )}
      {cfg.template_id && !picked && !isLoading && <p className="flex gap-2 text-sm text-danger-text"><Warning size={16} className="shrink-0 mt-0.5" />Tanlangan matn endi yaroqsiz (yashirilgan yoki tasdig'i olingan). Boshqasini tanlang.</p>}
      {picked && (
        <select aria-label="Tanlangan matnning tadbir belgisi" value={picked.is_general ? "general" : picked.event_id ?? ""}
          onChange={(e) => tagText.mutate({ id: picked.id, general: e.target.value === "general", eventId: e.target.value && e.target.value !== "general" ? e.target.value : null }, { onSuccess: () => void refetch() })} className={INPUT}>
          <option value="">Matnning tadbir belgisi: yo'q</option>
          <option value="general">Matnning tadbir belgisi: Umumiy</option>
          {events.map((e) => <option key={e.id} value={e.id}>Matnning tadbir belgisi: {e.name}</option>)}
        </select>
      )}
      {picked && WARN[picked.scope] && <p className="flex gap-2 text-sm text-warning-text"><Warning size={16} className="shrink-0 mt-0.5" />{WARN[picked.scope]}</p>}
      <label className="flex items-start gap-2.5 text-base text-ink cursor-pointer pt-1">
        <input type="checkbox" checked={!!cfg.important} onChange={(e) => onChange({ important: e.target.checked })} className="mt-1 size-4 accent-[var(--ds-color-accent)]" />
        <span>Muhim SMS<span className="block text-sm text-ink-muted">To'lov tasdig'i, tadbir eslatmasi kabi: kunlik va bitim chegarasiga kirmaydi. Reklama matni baribir faqat 09:00–18:00 da ketadi</span></span>
      </label>
      {cfg.template_id && (
        <div className="flex gap-2">
          <select value={to} onChange={(e) => setTo(e.target.value)} aria-label="Sinov SMS kimga" className={INPUT}>
            <option value="">Sinov SMS — xodimni tanlang</option>
            {users.filter((u) => u.is_active && u.phone).map((u) => <option key={u.id} value={u.id}>{u.full_name}</option>)}
          </select>
          <button type="button" onClick={() => void sendTest()} disabled={!to || test.isPending}
            className="shrink-0 h-control-md max-sm:h-12 px-4 rounded-full bg-surface-sunken text-ink text-base font-medium hover:bg-surface-sunken-hover disabled:opacity-40">Yuborish</button>
        </div>
      )}
    </Field>
  )
}
