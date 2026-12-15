import { useEffect, useId, useMemo, useState } from "react"
import { useNavigate, useSearchParams } from "react-router-dom"
import { useQueryClient } from "@tanstack/react-query"
import { Plus, Kanban, Rows, CheckSquare, GearSix, Lightning, MagnifyingGlass, Funnel, Copy, DotsThree, CaretRight, CalendarBlank } from "@phosphor-icons/react"
import { useAuth } from "@/context/AuthContext"
import { isSeller } from "@/lib/supabase/queries/auth"
import { usePipelines, useStages, useLeads, useCreatePipeline, useDuplicateLeads, SOTUV_KEY } from "@/hooks/useSotuv"
import { subscribeLeads, sourceLabel, type Lead, type Pipeline, type Stage } from "@/lib/supabase/queries/sotuv"
import { eventArchived } from "@/lib/archive"
import { ArchivePicker } from "@/components/ui/ArchivePicker"
import { dayEnd, dayStart, PERIOD_LABELS, periodRange, tashkentToday, type Period } from "@/lib/period"
import { useEvents } from "@/hooks/useEvents"
import { useMedia } from "@/hooks/useMedia"
import { Sheet } from "@/components/ui/Sheet"
import { Fab } from "@/components/ui/Fab"
import { formatDate, formatNumber } from "@/lib/format"
import { tbl } from "@/components/ui/table"
import { Pager, usePaged } from "@/components/ui/Pager"
import { INPUT, LABEL } from "@/components/moliya/PaymentActionModals"
import { FormSheet } from "@/components/sotuv/FormSheet"
import { PersonDot } from "@/components/vazifalar/pickers"
import { Board } from "@/components/sotuv/Board"
import { LeadCreate } from "@/components/sotuv/LeadCreate"
import { PipelineSettings } from "@/components/sotuv/PipelineSettings"
import { SalesTasks } from "@/components/sotuv/SalesTasks"
import { Duplicates } from "@/components/sotuv/Duplicates"
import { LeadCards } from "@/components/sotuv/LeadCards"
import { TaskChip, NoTaskChip, StageDot, SotuvSegments, chip } from "@/components/sotuv/ui"

const LAST_PIPELINE = "fy_last_crm_pipeline_id"
const PERIODS = Object.keys(PERIOD_LABELS) as Period[]
const DATE = "h-control-md max-w-full pl-3 pr-8 rounded-control bg-surface-sunken text-base text-ink border border-transparent outline-none focus:border-line-focus"
const DATE_M = "h-11 min-w-0 px-4 rounded-full bg-surface-sunken text-base text-ink outline-none"
type View = "kanban" | "list" | "tasks"

export function Sotuv() {
  const { isAdmin, user } = useAuth()
  const seller = isSeller(user)
  const [mineOnly, setMineOnly] = useState(seller)   // phone: a seller sees their own bitimlar first
  const navigate = useNavigate()
  const qc = useQueryClient()
  const [params, setParams] = useSearchParams()
  const view = (params.get("v") as View | null) ?? "kanban"
  const mobile = useMedia("(width < 64rem)")
  const { data: pipelines = [], isLoading } = usePipelines()
  const { data: events = [] } = useEvents()
  // 115: put away by hand, or its event is over → off the tab strip into one "Arxiv" list
  const isArchived = (p: Pipeline) => p.archived || (!!p.event_id && events.some((e) => e.id === p.event_id && eventArchived(e, tashkentToday())))
  const live = pipelines.filter((p) => !isArchived(p))
  const saved = (() => { try { return localStorage.getItem(LAST_PIPELINE) } catch { return null } })()
  // the last voronka is remembered only while it's live; a link (?p=) opens an archived one too
  const wanted = params.get("p") ?? (live.some((p) => p.id === saved) ? saved : null)
  const pipeline = pipelines.find((p) => p.id === wanted) ?? live[0] ?? pipelines[0] ?? null
  const tabs = pipeline && !live.includes(pipeline) ? [pipeline, ...live] : live
  const archiveItems = pipelines.filter(isArchived).map((p) => ({ id: p.id, name: p.name }))
  const pid = pipeline?.id ?? null
  const { data: stages = [] } = useStages(pid)
  const { data: leads = [], isLoading: leadsLoading } = useLeads(pid)
  const createPipeline = useCreatePipeline()
  const [q, setQ] = useState("")
  const [creating, setCreating] = useState<{ stageId: string | null } | null>(null)
  const [settings, setSettings] = useState(false)
  const [dups, setDups] = useState(false)
  const [menu, setMenu] = useState(false)
  const { data: duplicates = [] } = useDuplicateLeads()
  const today = tashkentToday()
  const eventName = pipeline?.event_id ? events.find((e) => e.id === pipeline.event_id)?.name : undefined

  const set = (k: string, v: string | null) => setParams((cur) => { const n = new URLSearchParams(cur); if (v) n.set(k, v); else n.delete(k); return n }, { replace: true })
  function pick(id: string) {
    try { localStorage.setItem(LAST_PIPELINE, id) } catch { /* private browsing */ }
    set("p", id)
  }

  // Someone else moves or adds a deal → the board follows
  useEffect(() => {
    if (!pid) return
    return subscribeLeads(pid, () => qc.invalidateQueries({ queryKey: [...SOTUV_KEY, "leads", pid] }))
  }, [pid, qc])

  // Bitimlar by the day they came in (Tashkent days), kept in the URL like the Moliya filters
  const period = PERIODS.find((x) => x === params.get("period")) ?? "all"
  const { from, to } = periodRange(period, params.get("from"), params.get("to"), today)
  const setPeriod = (v: string) => setParams((cur) => {
    const n = new URLSearchParams(cur); n.delete("from"); n.delete("to")
    if (v === "all") n.delete("period"); else n.set("period", v)
    return n
  }, { replace: true })
  const dated = useMemo(() => {
    if (!from && !to) return leads
    const a = from ? Date.parse(dayStart(from)) : -Infinity, b = to ? Date.parse(dayEnd(to)) : Infinity
    return leads.filter((l) => { const t = Date.parse(l.created_at); return t >= a && t <= b })
  }, [leads, from, to])
  const periodSelect = (cls: string) => (
    <select aria-label="Kelgan sanasi" value={period} onChange={(e) => setPeriod(e.target.value)} className={cls}>
      {PERIODS.map((x) => <option key={x} value={x}>{PERIOD_LABELS[x]}</option>)}
    </select>
  )
  const dateInputs = (cls: string) => (
    <>
      <input type="date" aria-label="Boshlanish sanasi" value={params.get("from") ?? ""} max={params.get("to") ?? undefined}
        onChange={(e) => set("from", e.target.value || null)} className={cls} />
      <input type="date" aria-label="Tugash sanasi" value={params.get("to") ?? ""} min={params.get("from") ?? undefined}
        onChange={(e) => set("to", e.target.value || null)} className={cls} />
    </>
  )

  const shown = useMemo(() => {
    const s = q.trim().toLowerCase()
    if (!s) return dated
    const digits = s.replace(/\D/g, "")
    return dated.filter((l) => l.name.toLowerCase().includes(s) || l.client?.full_name.toLowerCase().includes(s)
      || (digits.length >= 3 && l.client?.phone?.includes(digits)))
  }, [dated, q])
  const openLeads = dated.filter((l) => !l.is_won && !l.is_lost)

  const [naming, setNaming] = useState(false)
  const newPipeline = () => setNaming(true)
  const namingDialog = naming && (
    <NewPipeline pending={createPipeline.isPending} onClose={() => setNaming(false)}
      onSubmit={(name, onError) => createPipeline.mutate({ name, sortOrder: pipelines.length }, { onSuccess: (p) => { setNaming(false); pick(p.id) }, onError })} />
  )
  const open = (l: Lead) => navigate(`/sotuv/bitim/${l.id}`)

  if (!isLoading && pipelines.length === 0) {
    return (
      <div className="bg-surface-sunken rounded-surface py-12 px-6 text-center flex flex-col items-center gap-3">
        <Funnel size={32} weight="thin" className="text-ink-muted" />
        <p className="text-base text-ink-muted">Hali voronka yo'q.</p>
        {isAdmin && <button onClick={newPipeline} className="h-control-md px-4 rounded-full bg-accent text-ink-on-accent text-base font-medium hover:bg-accent-hover transition-colors">Voronka yaratish</button>}
        {namingDialog}
      </div>
    )
  }

  const dialogs = (
    <>
      {creating && pipeline && (
        <LeadCreate pipelineId={pipeline.id} stages={stages} stageId={creating.stageId}
          onClose={() => setCreating(null)} onCreated={(id) => navigate(`/sotuv/bitim/${id}`)} />
      )}
      {dups && <Duplicates onClose={() => setDups(false)} />}
      {namingDialog}
      {settings && pipeline && (
        <PipelineSettings pipeline={pipeline} stages={stages} onClose={() => setSettings(false)} onDeleted={() => { setSettings(false); set("p", null) }} />
      )}
    </>
  )

  if (mobile) {
    // The phone shows cards unless Kanban was asked for; "list" (the desktop table) is the same cards
    const mview = view === "tasks" ? "tasks" : params.get("v") === "kanban" ? "board" : "cards"
    const cards = mineOnly ? shown.filter((l) => l.responsible_user_id === user?.id) : shown
    return (
      <div className="flex flex-col gap-3 pb-20">
        {/* a seller has these as tabs at the bottom */}
        {!seller && <SotuvSegments active={mview === "tasks" ? "tasks" : "deals"}
          onPick={(t) => t === "calls" ? navigate("/sotuv/qongiroqlar") : set("v", t === "tasks" ? "tasks" : null)} />}

        {mview !== "tasks" && (
          <>
            <div role="tablist" aria-label="Voronkalar" className="flex items-center gap-2 overflow-x-auto no-scrollbar -mx-4 px-4 sm:-mx-6 sm:px-6">
              <button type="button" aria-pressed={mineOnly} onClick={() => setMineOnly(!mineOnly)} className={chip(mineOnly)}>Mening</button>
              <label className={`${chip(period !== "all")} relative`}>
                <CalendarBlank size={16} />{period === "all" ? "Sana" : PERIOD_LABELS[period]}
                {periodSelect("absolute inset-0 opacity-0")}
              </label>
              <span className="w-px h-5 bg-line shrink-0" aria-hidden />
              {tabs.map((p) => (
                <button key={p.id} role="tab" aria-selected={p.id === pid} onClick={() => pick(p.id)}
                  className={chip(p.id === pid)}>
                  {p.name}
                </button>
              ))}
              <ArchivePicker mobile items={archiveItems} selectedId={pid ?? ""} onPick={pick} chipClass={chip(false)} />
            </div>
            {period === "custom" && <div className="grid grid-cols-2 gap-2">{dateInputs(DATE_M)}</div>}
            <div className="flex items-center gap-2">
              <label className="flex-1 min-w-0 flex items-center gap-2 h-11 px-4 rounded-full bg-surface-sunken">
                <MagnifyingGlass size={18} className="text-ink-muted shrink-0" />
                <input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Ism, bitim yoki telefon" aria-label="Qidirish"
                  className="flex-1 min-w-0 bg-transparent text-base text-ink placeholder:text-ink-muted focus:outline-none" />
              </label>
              <button type="button" onClick={() => set("v", mview === "board" ? null : "kanban")}
                aria-label={mview === "board" ? "Ro'yxat ko'rinishi" : "Kanban ko'rinishi"}
                className="size-11 shrink-0 rounded-full flex items-center justify-center bg-surface-sunken text-ink active:opacity-80">
                {mview === "board" ? <Rows size={20} /> : <Kanban size={20} />}
              </button>
              {(isAdmin || duplicates.length > 0 || eventName) && (
                <button type="button" onClick={() => setMenu(true)} aria-label="Yana"
                  className="relative size-11 shrink-0 rounded-full bg-surface-sunken text-ink flex items-center justify-center active:opacity-80">
                  <DotsThree size={22} weight="bold" />
                  {duplicates.length > 0 && <span className="absolute top-2 right-2 size-2 rounded-full bg-warning" />}
                </button>
              )}
            </div>
          </>
        )}

        {mview === "tasks" ? <SalesTasks today={today} />
          : leadsLoading || !pipeline ? <div className="bg-surface-sunken rounded-surface py-12 text-center text-base text-ink-muted">Yuklanmoqda…</div>
          : mview === "board" ? <Board stages={stages} leads={cards} today={today} onOpen={open} onAdd={(stageId) => setCreating({ stageId })} />
          : <LeadCards stages={stages} leads={cards} today={today} onOpen={open} />}

        {mview !== "tasks" && pipeline && <Fab icon={<Plus size={20} weight="bold" />} label="Bitim" onClick={() => setCreating({ stageId: null })} />}

        <Sheet open={menu} onClose={() => setMenu(false)} title={pipeline?.name ?? "Voronka"}>
          <div className="flex flex-col gap-2">
            {eventName && (
              <div className="flex items-center gap-3 min-h-14 px-4 rounded-surface bg-surface-sunken">
                <CalendarBlank size={20} className="text-ink-muted shrink-0" />
                <span className="flex-1 min-w-0"><span className="block text-sm text-ink-muted">Tadbir</span><span className="block text-base font-medium text-ink line-clamp-2">{eventName}</span></span>
              </div>
            )}
            {duplicates.length > 0 && (
              <MenuRow icon={<Copy size={20} />} label={`Dublikatlar · ${duplicates.length}`} tone="warning" onClick={() => { setMenu(false); setDups(true) }} />
            )}
            {pipeline && <MenuRow icon={<Lightning size={20} />} label="Triggerlar" onClick={() => navigate(`/sotuv/triggerlar?p=${pipeline.id}`)} />}
            {isAdmin && pipeline && <MenuRow icon={<GearSix size={20} />} label="Voronka sozlamalari" onClick={() => { setMenu(false); setSettings(true) }} />}
            {isAdmin && <MenuRow icon={<Plus size={20} />} label="Yangi voronka" onClick={() => { setMenu(false); newPipeline() }} />}
          </div>
        </Sheet>
        {dialogs}
      </div>
    )
  }

  return (
    <div className="flex flex-col gap-5 pb-10">
      {/* Voronkalar */}
      <div className="flex items-center gap-1.5">
      <div role="tablist" aria-label="Voronkalar" className="flex-1 min-w-0 flex items-center gap-1.5 overflow-x-auto no-scrollbar">
        {tabs.map((p) => (
          <button key={p.id} role="tab" aria-selected={p.id === pid} onClick={() => pick(p.id)}
            className={`shrink-0 h-9 px-4 rounded-full text-base font-medium transition-colors ${p.id === pid ? "bg-accent text-ink-on-accent" : "text-ink-muted hover:text-ink hover:bg-mute-ghost-hover"}`}>
            {p.name}
          </button>
        ))}
        {isAdmin && (
          <button onClick={newPipeline} aria-label="Yangi voronka" title="Yangi voronka"
            className="shrink-0 h-9 w-9 flex items-center justify-center rounded-full text-ink-muted hover:text-ink hover:bg-mute-ghost-hover transition-colors"><Plus size={16} /></button>
        )}
      </div>
        <ArchivePicker items={archiveItems} selectedId={pid ?? ""} onPick={pick} />
      </div>

      {/* Toolbar */}
      <div className="flex flex-wrap items-center gap-3">
        {view !== "tasks" && (
          <label className="flex items-center gap-2 h-control-md px-3 rounded-full bg-surface-sunken w-full sm:w-72">
            <MagnifyingGlass size={16} className="text-ink-muted" />
            <input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Ism, bitim yoki telefon"
              className="flex-1 min-w-0 bg-transparent text-base text-ink placeholder:text-ink-muted focus:outline-none" />
          </label>
        )}
        {view !== "tasks" && periodSelect(DATE)}
        {view !== "tasks" && period === "custom" && dateInputs(DATE)}
        {view !== "tasks" && (
          <span className="text-sm text-ink-muted tabular-nums">
            {openLeads.length} ta ochiq · {formatNumber(openLeads.reduce((a, l) => a + l.price, 0))} so'm
            {eventName && <> · Tadbir: <span className="text-ink">{eventName}</span></>}
          </span>
        )}
        <div className="flex-1 max-sm:hidden" />
        <div role="radiogroup" aria-label="Ko'rinish" className="inline-flex gap-1 p-1 rounded-control bg-surface-sunken">
          {([["kanban", "Kanban", Kanban], ["list", "Ro'yxat", Rows], ["tasks", "Vazifalar", CheckSquare]] as const).map(([id, label, Icon]) => (
            <button key={id} role="radio" aria-checked={view === id} onClick={() => set("v", id === "kanban" ? null : id)}
              className={`h-7 px-3 flex items-center gap-1.5 rounded-item text-sm font-medium transition-colors ${view === id ? "bg-surface text-ink" : "text-ink-muted hover:text-ink"}`}>
              <Icon size={16} />{label}
            </button>
          ))}
        </div>
        {duplicates.length > 0 && (
          <button onClick={() => setDups(true)} title="Bir mijozning bir nechta ochiq bitimi"
            className="h-control-md px-3 flex items-center gap-1.5 rounded-full bg-warning-soft text-warning-dark text-sm font-medium hover:opacity-90 transition-opacity">
            <Copy size={16} />Dublikatlar · {duplicates.length}
          </button>
        )}
        {pipeline && (
          <button onClick={() => navigate(`/sotuv/triggerlar?p=${pipeline.id}`)} aria-label="Triggerlar" title="Triggerlar — avtomatik SMS va vazifalar"
            className="h-control-md aspect-square flex items-center justify-center rounded-full text-ink-muted hover:text-ink hover:bg-mute-ghost-hover transition-colors"><Lightning size={20} /></button>
        )}
        {isAdmin && pipeline && (
          <button onClick={() => setSettings(true)} aria-label="Voronka sozlamalari" title="Voronka sozlamalari"
            className="h-control-md aspect-square flex items-center justify-center rounded-full text-ink-muted hover:text-ink hover:bg-mute-ghost-hover transition-colors"><GearSix size={20} /></button>
        )}
        <button onClick={() => setCreating({ stageId: null })} disabled={!pipeline}
          className="h-control-md px-4 flex items-center gap-1.5 rounded-full bg-accent text-ink-on-accent text-base font-medium hover:bg-accent-hover transition-colors">
          <Plus size={16} />Bitim
        </button>
      </div>

      {view === "tasks" ? (
        <SalesTasks today={today} />
      ) : leadsLoading || !pipeline ? (
        <div className="bg-surface-sunken rounded-surface py-12 text-center text-base text-ink-muted">Yuklanmoqda…</div>
      ) : view === "list" ? (
        <LeadTable leads={shown} stages={stages} today={today} onOpen={open} />
      ) : (
        <Board stages={stages} leads={shown} today={today} onOpen={open} onAdd={(stageId) => setCreating({ stageId })} />
      )}

      {dialogs}
    </div>
  )
}

function MenuRow({ icon, label, tone, onClick }: { icon: React.ReactNode; label: string; tone?: "warning"; onClick: () => void }) {
  return (
    <button type="button" onClick={onClick}
      className={`flex items-center gap-3 min-h-14 px-4 rounded-surface text-left active:opacity-85 ${tone === "warning" ? "bg-warning-soft text-warning-dark" : "bg-surface-sunken text-ink"}`}>
      {icon}<span className="flex-1 text-base font-medium">{label}</span><CaretRight size={16} className="text-ink-faint" />
    </button>
  )
}

function LeadTable({ leads, stages, today, onOpen }: { leads: Lead[]; stages: Stage[]; today: string; onOpen: (l: Lead) => void }) {
  const { page, setPage, pageCount, pageItems } = usePaged(leads)
  const stage = (id: string) => stages.find((s) => s.id === id)
  return (
    <div>
      <div className={tbl.scroll}>
        <table className={tbl.table}>
          <thead>
            <tr>
              <th className={tbl.th}>Bitim</th><th className={tbl.th}>Telefon</th><th className={tbl.th}>Bosqich</th>
              <th className={`${tbl.th} text-right`}>Summa</th><th className={tbl.th}>Keyingi vazifa</th>
              <th className={tbl.th}>Mas'ul</th><th className={tbl.th}>Manba</th><th className={tbl.th}>Yaratildi</th>
            </tr>
          </thead>
          <tbody>
            {pageItems.length === 0 && <tr><td colSpan={8} className={tbl.empty}>Bitim topilmadi</td></tr>}
            {pageItems.map((l) => {
              const s = stage(l.stage_id)
              return (
                <tr key={l.id} className={`${tbl.tr} cursor-pointer`} onClick={() => onOpen(l)}>
                  <td className={tbl.td}>
                    <span className="block font-medium">{l.client?.full_name ?? l.name}</span>
                    {l.client && l.name !== l.client.full_name && <span className="block text-sm text-ink-muted">{l.name}</span>}
                  </td>
                  <td className={`${tbl.td} tabular-nums whitespace-nowrap`}>{l.client?.phone ?? "—"}</td>
                  <td className={tbl.td}><span className="inline-flex items-center gap-2 whitespace-nowrap">{s && <StageDot color={s.color} />}{s?.name}</span></td>
                  <td className={`${tbl.td} text-right tabular-nums whitespace-nowrap`}>{formatNumber(l.price)}</td>
                  <td className={tbl.td}>{l.is_won || l.is_lost ? "—" : l.next_task ? <TaskChip kind={l.next_task.kind} due={l.next_task.due_date} today={today} /> : <NoTaskChip />}</td>
                  <td className={tbl.td}>{l.responsible ? <span className="inline-flex items-center gap-2 whitespace-nowrap"><PersonDot name={l.responsible.full_name} url={l.responsible.avatar_url} />{l.responsible.full_name}</span> : "—"}</td>
                  <td className={`${tbl.td} whitespace-nowrap`}>{sourceLabel(l.source)}</td>
                  <td className={`${tbl.td} tabular-nums whitespace-nowrap text-ink-muted`}>{formatDate(l.created_at)}</td>
                </tr>
              )
            })}
          </tbody>
        </table>
      </div>
      <Pager page={page} pageCount={pageCount} total={leads.length} onPage={setPage} />
    </div>
  )
}

/** Admin: name a new voronka (it opens as soon as it's created) */
function NewPipeline({ pending, onSubmit, onClose }: {
  pending: boolean
  onSubmit: (name: string, onError: (e: Error) => void) => void
  onClose: () => void
}) {
  const [name, setName] = useState("")
  const [error, setError] = useState<string | null>(null)
  const id = useId()
  const submit = () => { if (name.trim()) onSubmit(name.trim(), (e) => setError(e.message)) }
  return (
    <FormSheet title="Yangi voronka" error={error} submitLabel="Yaratish" canSubmit={!!name.trim()} pending={pending} onSubmit={submit} onClose={onClose}>
      <div className="flex flex-col gap-1.5">
        <label htmlFor={id} className={LABEL}>Voronka nomi</label>
        <input id={id} autoFocus value={name} maxLength={60} onChange={(e) => { setName(e.target.value); setError(null) }}
          onKeyDown={(e) => { if (e.key === "Enter") { e.preventDefault(); submit() } }}
          placeholder="Masalan: Tog' safari" className={`${INPUT} max-sm:h-12`} />
      </div>
    </FormSheet>
  )
}
