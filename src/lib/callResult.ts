// What the call gave when a bitim goes to a stage that asks (crm_stages.ask_call_result, 121 — "Qayta aloqa"): the
// app-wide dialog rendered once by components/sotuv/CallResultHost. `const r = await askCallResult(title); if (!r) return`
export type CallAnswer = { answer: "no_answer" } | { answer: "later"; nextAt: string; note: string }

type Ask = { title: string; resolve: (r: CallAnswer | null) => void }
let pending: Ask | null = null
const listeners = new Set<() => void>()
const emit = () => listeners.forEach((l) => l())

export function askCallResult(title: string): Promise<CallAnswer | null> {
  return new Promise((resolve) => {
    pending?.resolve(null)
    pending = { title, resolve }
    emit()
  })
}
export const callResultStore = {
  subscribe: (l: () => void) => { listeners.add(l); return () => { listeners.delete(l) } },
  get: () => pending,
  settle: (r: CallAnswer | null) => { const p = pending; pending = null; emit(); p?.resolve(r) },
}

// ── Times are Tashkent wall clock (UTC+5, no DST)
const wall = (t: number) => { const s = new Date(t + 5 * 3600_000).toISOString(); return { date: s.slice(0, 10), time: s.slice(11, 16) } }
export const laterIso = (date: string, time: string) => `${date}T${time}:00+05:00`
export function quickTimes(now = new Date()) {
  const five = 5 * 60_000
  return [
    { label: "2 soatdan keyin", ...wall(Math.ceil((now.getTime() + 2 * 3600_000) / five) * five) },
    { label: "Ertaga 11:00", date: wall(now.getTime() + 24 * 3600_000).date, time: "11:00" },
  ]
}
export const canSaveLater = (date: string, time: string, now = new Date()) =>
  !!date && !!time && new Date(laterIso(date, time)).getTime() > now.getTime()
