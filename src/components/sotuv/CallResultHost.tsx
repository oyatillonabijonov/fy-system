import { useId, useState, useSyncExternalStore } from "react"
import { motion } from "framer-motion"
import { ArrowLeft, ClockCountdown, PhoneX } from "@phosphor-icons/react"
import { useDialog } from "@/hooks/useDialog"
import { useMedia } from "@/hooks/useMedia"
import { sheet, sheetMotion } from "@/components/ui/sheetStyles"
import { INPUT, LABEL } from "@/components/moliya/PaymentActionModals"
import { callResultStore, canSaveLater, laterIso, quickTimes } from "@/lib/callResult"
import { tashkentToday } from "@/lib/period"

/** The one "what did the call give" dialog (lib/callResult.ts). It closes only with an answer or "Bekor qilish":
 *  no Esc, no tap outside, no ✕ — the answer decides whether the client gets an SMS. */
export function CallResultHost() {
  const ask = useSyncExternalStore(callResultStore.subscribe, callResultStore.get)
  return ask ? <Dialog key={ask.title} title={ask.title} /> : null
}

const option = "w-full text-left rounded-surface border border-line p-4 flex items-start gap-3 hover:bg-mute-ghost-hover active:bg-mute-soft transition-colors"

function Dialog({ title }: { title: string }) {
  const titleId = useId()
  const ref = useDialog<HTMLDivElement>(() => {})
  const phone = useMedia("(width < 40rem)")
  const [later, setLater] = useState(false)
  const [date, setDate] = useState("")
  const [time, setTime] = useState("")
  const [note, setNote] = useState("")
  const ok = canSaveLater(date, time)
  const past = !!date && !!time && !ok
  const cancel = <button type="button" onClick={() => callResultStore.settle(null)} className="h-control-md max-sm:h-12 px-4 rounded-full text-base font-medium text-ink hover:bg-mute-ghost-hover">Bekor qilish</button>

  return (
    <div className={sheet.wrap}>
      <motion.div className="absolute inset-0 bg-surface-overlay" initial={{ opacity: 0 }} animate={{ opacity: 1 }} transition={{ duration: 0.15 }} />
      <motion.div ref={ref} role="dialog" aria-modal="true" aria-labelledby={titleId} tabIndex={-1} className={`${sheet.panel} sm:max-w-md`} {...sheetMotion(phone)}>
        <div className="px-5 pt-5 pb-3 flex flex-col gap-1">
          <h3 id={titleId} className="text-lg font-semibold text-ink">{later ? "Qachon qo'ng'iroq qilasiz?" : "Mijoz bilan nima bo'ldi?"}</h3>
          <p className="text-sm text-ink-muted">{later ? "Vaqt tanlanmaguncha saqlab bo'lmaydi" : title}</p>
        </div>
        {!later ? (
          <>
            <div className={`${sheet.body} px-5 pb-4 flex flex-col gap-2`}>
              <button type="button" onClick={() => callResultStore.settle({ answer: "no_answer" })} className={option}>
                <PhoneX size={20} className="shrink-0 mt-0.5 text-ink-muted" />
                <span><span className="block text-base font-medium text-ink">Telefonni ko'tarmadi</span><span className="block text-sm text-ink-muted">Bosqichdagi triggerlar ishlaydi: SMS, qayta qo'ng'iroq vazifasi</span></span>
              </button>
              <button type="button" onClick={() => setLater(true)} className={option}>
                <ClockCountdown size={20} className="shrink-0 mt-0.5 text-ink-muted" />
                <span><span className="block text-base font-medium text-ink">Gaplashdim, keyinroq dedi</span><span className="block text-sm text-ink-muted">SMS ketmaydi, tanlangan vaqtga qo'ng'iroq vazifasi ochiladi</span></span>
              </button>
            </div>
            <div className={sheet.footer}>{cancel}</div>
          </>
        ) : (
          <>
            <div className={`${sheet.body} px-5 pb-4 flex flex-col gap-4`}>
              <div className="flex flex-wrap gap-2">
                {quickTimes().map((q, i) => {
                  const on = q.date === date && q.time === time
                  return <button key={q.label} type="button" autoFocus={i === 0} aria-pressed={on} onClick={() => { setDate(q.date); setTime(q.time) }}
                    className={`h-control-md max-sm:h-12 px-4 rounded-full text-base font-medium transition-colors ${on ? "bg-accent text-ink-on-accent" : "bg-surface-sunken text-ink hover:bg-surface-sunken-hover"}`}>{q.label}</button>
                })}
              </div>
              <div className="flex flex-col gap-1.5">
                <span className={LABEL}>Yoki sana va soat</span>
                <div className="grid grid-cols-[3fr_2fr] gap-2">
                  <input type="date" aria-label="Sana" min={tashkentToday()} value={date} onChange={(e) => setDate(e.target.value)} className={INPUT} />
                  <input type="time" aria-label="Soat" value={time} onChange={(e) => setTime(e.target.value)} className={INPUT} />
                </div>
                {past && <p role="alert" className="text-sm text-danger-text">Bu vaqt o'tib ketgan</p>}
              </div>
              <label className="flex flex-col gap-1.5">
                <span className={LABEL}>Izoh (ixtiyoriy)</span>
                <input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Sherigi bilan gaplashib ko'radi" className={INPUT} />
              </label>
            </div>
            <div className={sheet.footer}>
              <button type="button" onClick={() => setLater(false)} aria-label="Orqaga" className="size-10 max-sm:size-12 shrink-0 rounded-full flex items-center justify-center text-ink-muted hover:bg-mute-ghost-hover"><ArrowLeft size={20} /></button>
              {cancel}
              <button type="button" disabled={!ok} onClick={() => callResultStore.settle({ answer: "later", nextAt: laterIso(date, time), note: note.trim() })}
                className="ml-auto max-sm:flex-1 h-control-md max-sm:h-12 px-6 rounded-full bg-accent text-ink-on-accent text-base font-medium hover:bg-accent-hover disabled:opacity-40">Saqlash</button>
            </div>
          </>
        )}
      </motion.div>
    </div>
  )
}
