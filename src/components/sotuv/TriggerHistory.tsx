import { useState } from "react"
import { Link } from "react-router-dom"
import { Sheet } from "@/components/ui/Sheet"
import { Pager } from "@/components/ui/Pager"
import { tbl } from "@/components/ui/table"
import { useTriggerRuns } from "@/hooks/useTriggers"
import { RUNS_PAGE, type RunStatus, type TriggerRun } from "@/lib/supabase/queries/triggers"
import { queuedLabel, waits } from "@/lib/sms"
import { addDays, dueLabel } from "@/components/vazifalar/pickers"
import { tashkentClock, tashkentToday } from "@/lib/period"

const STATUS: Record<RunStatus, { label: string; cls: string }> = {
  pending: { label: "Kutmoqda", cls: "text-ink-muted" },
  running: { label: "Bajarilmoqda", cls: "text-ink-muted" },
  done: { label: "Bajarildi", cls: "text-success-text" },
  skipped: { label: "O'tkazib yuborildi", cls: "text-ink-muted" },
  cancelled: { label: "Bekor bo'ldi", cls: "text-ink-faint" },
  failed: { label: "Xato", cls: "text-danger-text" },
  check: { label: "Tekshirish kerak", cls: "text-warning-text" },
}
const when = (iso: string, today: string) => {
  const d = new Date(iso), day = tashkentToday(d), clock = tashkentClock(d)
  return day === addDays(today, -1) ? `Kecha · ${clock}` : dueLabel(day, clock, today)
}

/** What the voronka's triggers did and will do, newest first: the exact time, and why not when not */
export function TriggerHistory({ pipelineId, open, onClose }: { pipelineId: string; open: boolean; onClose: () => void }) {
  const [page, setPage] = useState(0)
  const { data, isLoading, isError } = useTriggerRuns(pipelineId, page, open)
  const today = tashkentToday()
  const rows = data?.rows ?? []
  return (
    <Sheet open={open} onClose={onClose} title="Triggerlar tarixi" className="sm:max-w-2xl">
      {isLoading ? <p className={tbl.empty}>Yuklanmoqda…</p>
        : isError ? <p className={tbl.empty}>Tarix yuklanmadi. Internetni tekshirib, qayta oching.</p>
        : rows.length === 0 ? <p className={tbl.empty}>Hali hech narsa bo'lmagan. Yoqilgan trigger bosqichiga bitim tushsa, shu yerda ko'rinadi.</p>
        : (
          <ul className="flex flex-col">
            {rows.map((r) => <Row key={r.id} r={r} today={today} />)}
          </ul>
        )}
      {(data?.total ?? 0) > RUNS_PAGE && (
        <Pager page={page} pageCount={Math.ceil((data?.total ?? 0) / RUNS_PAGE)} total={data?.total ?? 0} onPage={setPage} />
      )}
    </Sheet>
  )
}

function Row({ r, today }: { r: TriggerRun; today: string }) {
  const s = STATUS[r.status]
  // an SMS put off to the morning or the next free day (124)
  const held = r.status === "done" && !!r.result?.send_at && waits("promo", r.result.send_at)
  return (
    <li className="py-3 border-b border-line flex items-start justify-between gap-3">
      <span className="min-w-0">
        <span className="block text-base text-ink break-words">
          <span className="font-medium">{r.trigger.name}</span>
          {r.lead && <> · <Link to={`/sotuv/bitim/${r.lead.id}`} className="text-ink-muted hover:text-ink underline underline-offset-2">{r.lead.name}</Link></>}
          {!r.lead && r.participant && <span className="text-ink-muted"> · {r.participant.full_name}</span>}
        </span>
        <span className={`block text-sm ${s.cls}`}>
          {held ? `SMS ${queuedLabel("promo", r.result!.send_at!).toLowerCase()}` : s.label}{r.result?.dry_run ? " (sinov rejimi)" : ""}{r.reason ? ` — ${r.reason}` : ""}
        </span>
      </span>
      <span className="shrink-0 text-sm text-ink-muted tabular-nums whitespace-nowrap">{when(r.finished_at ?? r.due_at, today)}</span>
    </li>
  )
}
