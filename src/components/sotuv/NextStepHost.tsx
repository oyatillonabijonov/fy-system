import { useId, useState, useSyncExternalStore } from "react"
import { motion } from "framer-motion"
import { CheckSquare } from "@phosphor-icons/react"
import { useDialog } from "@/hooks/useDialog"
import { useMedia } from "@/hooks/useMedia"
import { sheet, sheetMotion } from "@/components/ui/sheetStyles"
import { INPUT, LABEL } from "@/components/moliya/PaymentActionModals"
import { canSaveLater } from "@/lib/callResult"
import { nextStepDays, nextStepIso, nextStepStore } from "@/lib/nextStep"
import { tashkentToday } from "@/lib/period"

/** The one "when is the next step" dialog (lib/nextStep.ts). Like CallResultHost it closes only with a time or
 *  "Bekor qilish" (the bitim then stays where it was): no Esc, no tap outside, no ✕. */
export function NextStepHost() {
  const ask = useSyncExternalStore(nextStepStore.subscribe, nextStepStore.get)
  return ask ? <Dialog key={ask.title} {...ask} /> : null
}

const EXACT = "Aniq sana va soat"

function Dialog({ title, question, task }: { title: string; question: string; task: string }) {
  const titleId = useId()
  const ref = useDialog<HTMLDivElement>(() => {})
  const phone = useMedia("(width < 40rem)")
  const [pick, setPick] = useState<string | null>(null)
  const [date, setDate] = useState("")
  const [time, setTime] = useState("")
  const ok = canSaveLater(date, time)
  const choose = (label: string, d: string, t: string) => { setPick(label); setDate(d); setTime(t) }

  return (
    <div className={sheet.wrap}>
      <motion.div className="absolute inset-0 bg-surface-overlay" initial={{ opacity: 0 }} animate={{ opacity: 1 }} transition={{ duration: 0.15 }} />
      <motion.div ref={ref} role="dialog" aria-modal="true" aria-labelledby={titleId} tabIndex={-1} className={`${sheet.panel} sm:max-w-md`} {...sheetMotion(phone)}>
        <div className="px-5 pt-5 pb-3 flex flex-col gap-1">
          <h3 id={titleId} className="text-lg font-semibold text-ink">{question}</h3>
          <p className="text-sm text-ink-muted">{title}</p>
        </div>
        <div className={`${sheet.body} px-5 pb-4 flex flex-col gap-4`}>
          <div className="flex flex-wrap gap-2">
            {[...nextStepDays(), { label: EXACT, date: "", time: "" }].map((q, i) => (
              <button key={q.label} type="button" autoFocus={i === 0} aria-pressed={pick === q.label} onClick={() => choose(q.label, q.date, q.time)}
                className={`h-control-md max-sm:h-12 px-4 rounded-full text-base font-medium transition-colors ${pick === q.label ? "bg-accent text-ink-on-accent" : "bg-surface-sunken text-ink hover:bg-surface-sunken-hover"}`}>{q.label}</button>
            ))}
          </div>
          {/* the room is kept before a choice, or the dialog would jump under the pointer */}
          <div className={`flex flex-col gap-1.5 ${pick ? "" : "invisible"}`}>
            <span className={LABEL}>{pick === EXACT ? "Sana va soat" : "Soat"}</span>
            <div className={pick === EXACT ? "grid grid-cols-[3fr_2fr] gap-2" : "w-40"}>
              {pick === EXACT && <input type="date" aria-label="Sana" min={tashkentToday()} value={date} onChange={(e) => setDate(e.target.value)} className={INPUT} />}
              <input type="time" aria-label="Soat" value={time} onChange={(e) => setTime(e.target.value)} className={INPUT} />
            </div>
            {date && time && !ok && <p role="alert" className="text-sm text-danger-text">Bu vaqt o'tib ketgan</p>}
          </div>
          <p className="flex items-start gap-2 text-sm text-ink-muted"><CheckSquare size={16} className="shrink-0 mt-0.5" />Shu vaqtga mas'ulga «{task}» vazifasi ochiladi</p>
        </div>
        <div className={sheet.footer}>
          <button type="button" onClick={() => nextStepStore.settle(null)} className="h-control-md max-sm:h-12 px-4 rounded-full text-base font-medium text-ink hover:bg-mute-ghost-hover">Bekor qilish</button>
          <button type="button" disabled={!ok} onClick={() => nextStepStore.settle(nextStepIso(date, time))}
            className="ml-auto max-sm:flex-1 h-control-md max-sm:h-12 px-6 rounded-full bg-accent text-ink-on-accent text-base font-medium hover:bg-accent-hover disabled:opacity-40">Saqlash</button>
        </div>
      </motion.div>
    </div>
  )
}
