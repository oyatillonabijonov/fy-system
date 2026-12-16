import { useState } from "react"
import { Link } from "react-router-dom"
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query"
import { Check, Copy, Images, Warning } from "@phosphor-icons/react"
import { Sheet } from "@/components/ui/Sheet"
import { INPUT, LABEL } from "@/components/moliya/PaymentActionModals"
import { EVENTS_KEY } from "@/hooks/useEvents"
import { checkPhotosUrl, getPhotosStatus, photosLink, savePhotos, type PhotosStatus } from "@/lib/supabase/queries/eventPhotos"
import type { Event } from "@/lib/supabase/queries/events"
import { confirmAction } from "@/lib/confirm"
import { errorDetail, toast } from "@/lib/toast"

const KEY = [...EVENTS_KEY, "photos"] as const
const pill = "h-control-md max-sm:h-12 px-4 inline-flex items-center justify-center gap-1.5 rounded-full text-base font-medium whitespace-nowrap transition-colors disabled:opacity-40"

const failedCount = (s: PhotosStatus) => s.failed.reduce((a, f) => a + f.n, 0)
/** What became of the SMS, in one line */
function smsLine(s: PhotosStatus): string {
  if (s.sent > 0) return "SMS to'lov qilgan ishtirokchilarga yuborildi."
  if (s.waiting > 0) return "SMS navbatda, vaqti kelishi bilan ketadi (reklama matni faqat 09:00–18:00 da)."
  if (failedCount(s) > 0) return "SMS ketmadi, sabablari pastda."
  if (s.state === "expired") return "SMS bekor bo'ldi: rasmlar havolasi 14 kun ichida qo'yilmadi."
  if (!s.trigger) return `SMS sozlanmagan. Voronkaning Triggerlar sahifasida «Tadbir suratlari» shablonini qo'shing: to'lov qilgan ${s.recipients} kishiga havola o'zi ketadi.`
  if (!s.trigger.on) return "Suratlar SMS'i tayyorlangan, lekin o'chiq."
  if (s.state === "held") return s.url ? `SMS to'xtab turibdi. Havola va trigger matni joyida bo'lsa, keyingi ${s.trigger.at} da ketadi.` : `SMS to'xtab turibdi: rasmlar havolasini qo'ying, keyingi ${s.trigger.at} da ketadi.`
  return `SMS tadbir tugagach ${s.trigger.days} kundan keyin, ${s.trigger.at} da ${s.recipients} kishiga ketadi (to'lov qilganlar).`
}

function summary(s: PhotosStatus): string {
  const parts = [s.url ? "rasmlar joyida" : "rasmlar kutilmoqda"]
  if (s.state === "expired" && s.sent === 0) parts.push("SMS bekor bo'ldi")
  else if (s.sent + s.waiting === 0 && failedCount(s) > 0) parts.push("SMS ketmadi")
  else if (s.state === "held" && s.sent + s.waiting === 0) parts.push("SMS to'xtab turibdi")
  else if (s.sent + s.waiting > 0) parts.push(`SMS: ${s.sent} ta ketdi`, `${s.opens} marta ochildi`)
  else if (s.trigger?.on) parts.push(`SMS: ${s.trigger.days} kundan keyin, ${s.trigger.at}`, `${s.recipients} kishiga`)
  else parts.push("SMS sozlanmagan")
  return parts.join(" · ")
}

/** "Suratlar" on the event page (123): the short link that goes in the SMS, where it leads, what was sent */
export function EventPhotosStrip({ event }: { event: Event }) {
  const [open, setOpen] = useState(false)
  const { data: s } = useQuery({ queryKey: [...KEY, event.id], queryFn: () => getPhotosStatus(event.id), refetchOnMount: true })
  if (!s) return null
  return (
    <div className="flex flex-wrap items-center gap-2 px-1">
      <span className="flex items-center gap-1.5 text-sm min-w-0 mr-auto text-ink-muted"><Images size={16} className="shrink-0" /><span className="truncate">Suratlar: {summary(s)}</span></span>
      <button type="button" onClick={() => setOpen(true)} className="h-8 px-3 inline-flex items-center gap-1.5 rounded-full bg-surface-sunken text-sm font-medium text-ink hover:bg-surface-sunken-hover whitespace-nowrap"><Images size={16} />Suratlar</button>
      <Sheet open={open} onClose={() => setOpen(false)} title="Suratlar" className="sm:max-w-lg">
        <Form key={`${s.code}|${s.url}`} event={event} s={s} />
      </Sheet>
    </div>
  )
}

function Form({ event, s }: { event: Event; s: PhotosStatus }) {
  const qc = useQueryClient()
  const [code, setCode] = useState(s.code)
  const [url, setUrl] = useState(s.url ?? "")
  const [copied, setCopied] = useState(false)
  const [checked, setChecked] = useState<{ url: string; ok: boolean; detail?: string } | null>(null)
  const check = useMutation({ mutationFn: checkPhotosUrl, meta: { silent: true } })
  const save = useMutation({ mutationFn: savePhotos, meta: { success: "Suratlar saqlandi" }, onSuccess: () => qc.invalidateQueries({ queryKey: KEY }) })
  // "drive.google.com/…" pasted without https:// is still an address
  const address = url.trim() && !/^[a-z][a-z0-9+.-]*:/i.test(url.trim()) ? `https://${url.trim()}` : url.trim()
  const dirty = code.trim() !== s.code || address !== (s.url ?? "")
  const result = checked && checked.url === address ? checked : null

  async function run() {
    const u = address
    try { const r = await check.mutateAsync(u); setChecked({ url: u, ...r }); return r.ok }
    catch (e) { toast.error("Tekshirib bo'lmadi", errorDetail(e)); return null }
  }
  async function submit() {
    const u = address
    // a new address is tried first: clients will open it from an SMS
    if (u && u !== s.url && result?.ok !== true && await run() === false
      && !await confirmAction({ title: "Havola ochilmadi", message: "Mijozlar ham ocha olmasligi mumkin. Baribir saqlansinmi?", confirmLabel: "Saqlash" })) return
    save.mutate({ eventId: event.id, code: code.trim(), url: u })
  }
  async function copy() {
    try { await navigator.clipboard.writeText(photosLink(s.code)); setCopied(true); setTimeout(() => setCopied(false), 1500) } catch { toast.error("Nusxalab bo'lmadi") }
  }

  return (
    <div className="flex flex-col gap-5">
      <div className="flex flex-col gap-1.5">
        <span className={LABEL}>Qisqa havola — SMS matnida shu turadi</span>
        <div className="flex gap-2">
          <span className="flex-1 min-w-0 flex items-center rounded-control bg-surface-sunken px-3 text-base text-ink">
            <span className="shrink-0 text-ink-muted max-sm:hidden">{photosLink("").replace(/^https?:\/\//, "")}</span><span className="shrink-0 text-ink-muted sm:hidden">…/r/</span>
            <input value={code} disabled={s.locked} aria-label="Qisqa havola kodi" onChange={(e) => setCode(e.target.value.toLowerCase().replace(/[^a-z0-9-]/g, ""))}
              className="flex-1 min-w-0 h-control-md max-sm:h-12 bg-transparent text-ink focus:outline-none" />
          </span>
          <button type="button" onClick={() => void copy()} disabled={code.trim() !== s.code} title={code.trim() !== s.code ? "Avval saqlang" : undefined} className={`${pill} bg-surface-sunken text-ink hover:bg-surface-sunken-hover`}>{copied ? <Check size={16} /> : <Copy size={16} />}<span className="max-sm:sr-only">Nusxa olish</span></button>
        </div>
        <span className="text-sm text-ink-muted">{s.locked ? "SMS'da ketgan, endi o'zgarmaydi." : "Tadbirdan oldin shu havola bilan SMS matnini Eskiz tasdig'iga bering. SMS ketgach o'zgarmaydi."}</span>
      </div>

      <div className="flex flex-col gap-1.5">
        <span className={LABEL}>Rasmlar turgan joy</span>
        <div className="flex gap-2">
          <input type="url" inputMode="url" value={url} onChange={(e) => setUrl(e.target.value)} placeholder="https://… (Google Drive, Yandex Disk, Telegram)" aria-label="Rasmlar turgan joy" className={INPUT} />
          <button type="button" onClick={() => void run()} disabled={!url.trim() || check.isPending} className={`${pill} shrink-0 bg-surface-sunken text-ink hover:bg-surface-sunken-hover`}>{check.isPending ? "Tekshirilmoqda…" : "Tekshirish"}</button>
        </div>
        {result && (result.ok
          ? <p className="flex items-center gap-1.5 text-sm text-success-text"><Check size={16} className="shrink-0" />Hammaga ochiladi</p>
          : <p role="alert" className="flex gap-1.5 text-sm text-warning-text"><Warning size={16} className="shrink-0 mt-0.5" />{result.detail ?? "Havola ochilmadi"}</p>)}
        {!url.trim() && <span className="text-sm text-ink-muted">Bo'sh tursa, havolani ochganlar «Rasmlar tayyorlanmoqda» sahifasini ko'radi</span>}
      </div>
      <button type="button" onClick={() => void submit()} disabled={!dirty || code.trim().length < 2 || save.isPending || check.isPending} className={`${pill} bg-accent text-ink-on-accent hover:bg-accent-hover`}>Saqlash</button>

      <div className="rounded-surface bg-surface-sunken p-4 flex flex-col gap-2 text-base text-ink">
        <p>{smsLine(s)}{s.trigger && <> <Link to={`/sotuv/triggerlar?p=${s.trigger.pipeline_id}`} className="underline underline-offset-2">Triggerlar</Link></>}</p>
        {s.sent + s.waiting + s.failed.length > 0 && (
          <dl className="grid grid-cols-[1fr_auto] gap-x-4 gap-y-1 tabular-nums">
            <dt className="text-ink-muted">Ketdi</dt><dd className="text-right">{s.sent}</dd>
            {s.waiting > 0 && <><dt className="text-ink-muted">Navbatda</dt><dd className="text-right">{s.waiting}</dd></>}
            {s.failed.map((f) => <div key={f.reason} className="contents"><dt className="text-ink-muted">Ketmadi: {f.reason}</dt><dd className="text-right">{f.n}</dd></div>)}
          </dl>
        )}
        <dl className="grid grid-cols-[1fr_auto] gap-x-4 tabular-nums"><dt className="text-ink-muted">Havola ochildi</dt><dd className="text-right">{s.opens} marta</dd></dl>
      </div>
    </div>
  )
}
