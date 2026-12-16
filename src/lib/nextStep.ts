// When the next step is, asked when a bitim goes to a stage that wants it (crm_stages.ask_next_step, 125): the app-wide
// dialog rendered once by components/sotuv/NextStepHost. `const at = await askNextStep(stage, title); if (!at) return`
import { laterIso } from "@/lib/callResult"
import type { Stage } from "@/lib/supabase/queries/sotuv"

type Ask = { title: string; question: string; task: string; resolve: (at: string | null) => void }
let pending: Ask | null = null
const listeners = new Set<() => void>()
const emit = () => listeners.forEach((l) => l())

/** The chosen moment (ISO, Tashkent), or null = cancelled */
export function askNextStep(stage: Pick<Stage, "next_step_question" | "next_step_task">, title: string): Promise<string | null> {
  return new Promise((resolve) => {
    pending?.resolve(null)
    pending = { title, question: stage.next_step_question, task: stage.next_step_task, resolve }
    emit()
  })
}
export const nextStepStore = {
  subscribe: (l: () => void) => { listeners.add(l); return () => { listeners.delete(l) } },
  get: () => pending,
  settle: (at: string | null) => { const p = pending; pending = null; emit(); p?.resolve(at) },
}

const day = (now: Date, plus: number) => new Date(now.getTime() + 5 * 3600_000 + plus * 24 * 3600_000).toISOString().slice(0, 10)
/** The quick choices. Today's hour is always picked by hand; the other days start at 11:00 */
export const nextStepDays = (now = new Date()) => [
  { label: "Bugun", date: day(now, 0), time: "" },
  { label: "Ertaga", date: day(now, 1), time: "11:00" },
  { label: "2 kundan keyin", date: day(now, 2), time: "11:00" },
]
export const nextStepIso = laterIso
