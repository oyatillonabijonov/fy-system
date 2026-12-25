// Members' reports from the FY app (App Store 1.2: handled within 24 hours). Admins only: a report can
// quote a private message. Everything goes through amo-sync (/hooks/fy/reports).
import { useState } from "react"
import { useQuery, useQueryClient } from "@tanstack/react-query"
import { Card, Empty } from "@/components/dashboard/pieces"
import { confirmAction } from "@/lib/confirm"
import { toast } from "@/lib/toast"
import { formatDate, formatPhone } from "@/lib/format"
import { closeFyReport, getFyReports, type FyReport } from "@/lib/supabase/queries/fyApp"

const FY_REPORTS_KEY = ["fy-reports"] as const
const APP_URL = "https://com.fikryetakchilari.uz"
const DAY = 86_400_000

const KINDS: Record<FyReport["kind"], { label: string; remove: string; warning: string }> = {
  post: { label: "Post", remove: "O'chirish", warning: "Post ilovadan butunlay o'chadi." },
  comment: { label: "Izoh", remove: "O'chirish", warning: "Izoh ilovadan butunlay o'chadi." },
  story: { label: "Story", remove: "O'chirish", warning: "Story rasmi bilan butunlay o'chadi." },
  message: { label: "Xabar", remove: "O'chirish", warning: "Xabar ikkala suhbatdoshda ham butunlay o'chadi." },
  request: { label: "Uchrashuv", remove: "Bekor qilish", warning: "Uchrashuv bekor qilinadi." },
  member: { label: "A'zo", remove: "Akkauntni o'chirish", warning: "A'zoning akkaunti va hamma post, izoh, xabarlari butunlay o'chadi." },
}

const button = "h-control-md max-sm:h-12 px-4 rounded-full text-base font-medium whitespace-nowrap transition-colors disabled:opacity-50"

function Target({ r }: { r: FyReport }) {
  if (r.target === null) return <span className="text-base text-ink-muted">Allaqachon o'chirilgan</span>
  const [, image, text] = r.kind === "story" ? r.target.match(/^(\/uploads\/\S+)\s*([\s\S]*)$/) ?? [null, null, r.target] : [null, null, r.target]
  return (
    <>
      {image && (
        <a href={APP_URL + image} target="_blank" rel="noreferrer" className="w-fit">
          <img src={APP_URL + image} alt="Shikoyat qilingan story" loading="lazy" className="h-40 w-auto rounded-control" />
        </a>
      )}
      {(text || !image) && <span className="text-base text-ink whitespace-pre-wrap break-words">{text || "Matnsiz (rasm yoki ovozli xabar)"}</span>}
    </>
  )
}

export function ReportsCard({ now }: { now: number }) {
  const qc = useQueryClient()
  const { data = [], isLoading, error } = useQuery({ queryKey: FY_REPORTS_KEY, queryFn: getFyReports, refetchOnMount: true })
  const [busy, setBusy] = useState<string | null>(null)

  async function close(r: FyReport, action: "delete" | "keep") {
    const k = KINDS[r.kind]
    if (action === "delete" && !(await confirmAction({ title: k.remove, message: `${k.warning} Qaytarib bo'lmaydi.`, confirmLabel: k.remove }))) return
    setBusy(r.id)
    try {
      await closeFyReport(r.id, action)
      toast.success("Shikoyat yopildi")
    } catch (err) {
      toast.error("Bajarilmadi", err instanceof Error ? err.message : undefined)
    } finally {
      await qc.invalidateQueries({ queryKey: FY_REPORTS_KEY })
      setBusy(null)
    }
  }

  return (
    <Card title={data.length ? `Shikoyatlar · ${data.length}` : "Shikoyatlar"} aside="24 soat ichida ko'rib chiqiladi">
      {isLoading ? <Empty text="Yuklanmoqda…" />
        : error ? <Empty text={error instanceof Error ? error.message : "Ilova javob bermadi"} />
        : data.length === 0 ? <Empty text="Ochiq shikoyat yo'q" /> : (
        <div className="flex flex-col -my-1">
          {data.map((r) => {
            const late = now - new Date(r.createdAt).getTime() > DAY
            return (
              <div key={r.id} className="py-3 border-b border-line last:border-0 flex flex-col sm:flex-row sm:items-start gap-3">
                <div className="flex-1 min-w-0 flex flex-col gap-1">
                  <span className="text-sm text-ink-muted">
                    {KINDS[r.kind].label} · {formatDate(r.createdAt, "long")}, {new Date(r.createdAt).toTimeString().slice(0, 5)}
                    {late && <span className="text-danger-text"> · 24 soatdan oshdi</span>}
                  </span>
                  <Target r={r} />
                  <span className="text-sm text-ink-muted break-words">
                    Shikoyatchi: {r.reporter.name || "—"}, {formatPhone(r.reporter.phone)}{r.reason ? ` · Sabab: ${r.reason}` : ""}
                  </span>
                </div>
                <div className="flex gap-2 shrink-0">
                  <button type="button" disabled={busy !== null} onClick={() => void close(r, "keep")} className={`${button} bg-mute-soft text-ink hover:bg-mute-soft-hover`}>
                    {r.target === null ? "Yopish" : "Qoldirish"}
                  </button>
                  {r.target !== null && (
                    <button type="button" disabled={busy !== null} onClick={() => void close(r, "delete")} className={`${button} bg-danger-soft text-danger-text`}>
                      {KINDS[r.kind].remove}
                    </button>
                  )}
                </div>
              </div>
            )
          })}
        </div>
      )}
    </Card>
  )
}
