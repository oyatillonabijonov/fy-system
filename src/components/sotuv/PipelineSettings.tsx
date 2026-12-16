import { useId, useState } from "react"
import { motion } from "framer-motion"
import { X, Trash, ArrowUp, ArrowDown, Plus, Copy, Check, Globe, TelegramLogo, Lightning, CaretRight, PhoneX, CalendarCheck } from "@phosphor-icons/react"
import { Link } from "react-router-dom"
import { useDialog } from "@/hooks/useDialog"
import { useMedia } from "@/hooks/useMedia"
import { sheet, sheetMotion } from "@/components/ui/sheetStyles"
import { useRenamePipeline, useDeletePipeline, useSaveStage, useDeleteStage, useSetPipelineEvent, useSetPipelineAutoAssign, useSetPipelineArchived, useSetPipelineDefaultAssignee, useSetPipelineThreshold, usePipelineSellers, useSetPipelineSeller } from "@/hooks/useSotuv"
import { useEvents } from "@/hooks/useEvents"
import { formatDate } from "@/lib/format"
import type { Pipeline, Stage } from "@/lib/supabase/queries/sotuv"
import { INPUT } from "@/components/moliya/PaymentActionModals"
import { Popover } from "@/components/vazifalar/pickers"
import { confirmAction } from "@/lib/confirm"
import { useLeadSources } from "@/hooks/useIntegrations"
import { leadHookUrl } from "@/lib/supabase/queries/integrations"
import { toast } from "@/lib/toast"
import { useUsers } from "@/hooks/useUsers"
import { eventArchived } from "@/lib/archive"
import { tashkentToday } from "@/lib/period"
import { Switch } from "@/components/ui/Switch"
import { useTgTemplates } from "@/hooks/useTelegram"
import { TgSchedules } from "@/components/telegram/TgSchedules"
import type { TgTemplate } from "@/lib/supabase/queries/telegram"

const COLORS = ["#378ADD", "#BA7517", "#7F77DD", "#D4537E", "#1D9E75", "#E24B4A", "#888780", "#D85A30"]

/** Admin: rename/delete the voronka, add/rename/recolour/reorder/delete its bosqichlar.
 *  Every change saves at once. Won/lost stages stay last and can't be removed. */
export function PipelineSettings({ pipeline, stages, onClose, onDeleted }: {
  pipeline: Pipeline; stages: Stage[]; onClose: () => void; onDeleted: () => void
}) {
  const titleId = useId()
  const panelRef = useDialog<HTMLDivElement>(onClose, true)
  const phone = useMedia("(width < 40rem)")
  const rename = useRenamePipeline()
  const del = useDeletePipeline()
  const save = useSaveStage()
  const delStage = useDeleteStage()
  const setEvent = useSetPipelineEvent()
  const setArchived = useSetPipelineArchived()
  const { data: events = [] } = useEvents()
  const ev = events.find((e) => e.id === pipeline.event_id)
  const eventGone = !!ev && eventArchived(ev, tashkentToday())
  const [name, setName] = useState(pipeline.name)
  const [newStage, setNewStage] = useState("")
  const [error, setError] = useState<string | null>(null)
  const onError = (e: Error) => setError(e.message)

  const open = stages.filter((s) => !s.is_won && !s.is_lost)
  const closed = stages.filter((s) => s.is_won || s.is_lost)
  // 101: a stage can offer this voronka's (or a general) Telegram template when a bitim enters it
  const { data: allTemplates = [] } = useTgTemplates()
  const templates = allTemplates.filter((t) => !t.pipeline_id || t.pipeline_id === pipeline.id)

  function move(i: number, d: -1 | 1) {
    const a = open[i], b = open[i + d]
    if (!a || !b) return
    save.mutate({ id: a.id, pipeline_id: pipeline.id, sort_order: b.sort_order }, { onError })
    save.mutate({ id: b.id, pipeline_id: pipeline.id, sort_order: a.sort_order }, { onError })
  }
  function add() {
    const v = newStage.trim()
    if (!v) return
    // New stage goes after the open ones; won/lost shift down by one
    const at = (open.at(-1)?.sort_order ?? -1) + 1
    closed.forEach((s) => save.mutate({ id: s.id, pipeline_id: pipeline.id, sort_order: s.sort_order + 1 }, { onError }))
    save.mutate({ pipeline_id: pipeline.id, name: v, color: COLORS[open.length % COLORS.length], sort_order: at }, { onError })
    setNewStage("")
  }
  async function removePipeline() {
    if (!(await confirmAction({ title: "Voronkani o'chirish", message: `"${pipeline.name}" voronkasi o'chirilsinmi?` }))) return
    del.mutate(pipeline.id, { onSuccess: onDeleted, onError })
  }

  return (
    <div className="fixed inset-0 z-[100] flex items-end sm:items-start justify-center sm:p-4 sm:pt-[8vh]">
      <motion.div initial={{ opacity: 0 }} animate={{ opacity: 1 }} onClick={onClose} className="absolute inset-0 bg-surface-overlay backdrop-blur-sm" />
      <motion.div ref={panelRef} role="dialog" aria-modal="true" aria-labelledby={titleId} tabIndex={-1}
        {...(phone ? sheetMotion(true) : { initial: { scale: 0.97, opacity: 0, y: 12 }, animate: { scale: 1, opacity: 1, y: 0 } })}
        className="relative w-full sm:max-w-xl bg-surface-raised rounded-t-[20px] sm:rounded-overlay flex flex-col max-h-[92dvh] sm:max-h-[84vh]">
        <div className={sheet.grabber} />
        <div className="flex items-center justify-between px-5 h-14 border-b border-line shrink-0">
          <h3 id={titleId} className="text-md font-semibold text-ink">Voronka sozlamalari</h3>
          <button onClick={onClose} aria-label="Yopish" className="p-1.5 rounded-full text-ink-muted hover:bg-mute-ghost-hover transition-colors"><X size={20} /></button>
        </div>
        <div className="p-5 max-sm:pb-[calc(20px+env(safe-area-inset-bottom))] flex flex-col gap-5 overflow-y-auto overscroll-contain">
          {error && <div role="alert" className="px-3 py-2 rounded-control text-sm font-medium bg-danger-soft text-danger-dark">{error}</div>}
          <input value={name} onChange={(e) => setName(e.target.value)} aria-label="Voronka nomi"
            onBlur={() => { const v = name.trim(); if (v && v !== pipeline.name) rename.mutate({ id: pipeline.id, name: v }, { onError }); else setName(pipeline.name) }}
            className={`${INPUT} text-md font-semibold`} />

          {/* The voronka's event (081): the bitim page offers "Tadbirga yozish" for it */}
          <label className="flex flex-col gap-1">
            <span className="text-sm font-medium text-ink-muted">Tadbir</span>
            <select value={pipeline.event_id ?? ""} onChange={(e) => setEvent.mutate({ id: pipeline.id, eventId: e.target.value || null }, { onError })} className={INPUT}>
              <option value="">Tadbirga bog'lanmagan</option>
              {events.map((ev) => <option key={ev.id} value={ev.id}>{ev.name}{ev.date ? ` · ${formatDate(ev.date)}` : ""}</option>)}
            </select>
          </label>
          {/* 102: messages tied to that event's date */}
          {pipeline.event_id && <TgSchedules pipelineId={pipeline.id} stages={stages} />}

          <LeadIntake pipeline={pipeline} />
          <LeadSharing pipeline={pipeline} onError={onError} />
          <LeadThreshold pipeline={pipeline} onError={onError} />

          <Link to={`/sotuv/triggerlar?p=${pipeline.id}`} className="flex items-center gap-3 p-3 rounded-control bg-surface-sunken hover:bg-surface-sunken-hover transition-colors">
            <Lightning size={20} className="shrink-0 text-ink-muted" />
            <span className="flex-1 min-w-0"><span className="block text-base font-medium text-ink">Triggerlar</span><span className="block text-sm text-ink-muted">Bosqichga o'tganda avtomatik SMS, vazifa va boshqalar</span></span>
            <CaretRight size={16} className="shrink-0 text-ink-muted" />
          </Link>

          <div className="flex flex-col gap-1">
            <span className="text-sm font-medium text-ink-muted mb-1">Bosqichlar</span>
            {open.map((s, i) => (
              <StageRow key={s.id} stage={s} templates={templates} onSave={(p) => save.mutate({ id: s.id, pipeline_id: pipeline.id, ...p }, { onError })}
                onUp={i > 0 ? () => move(i, -1) : undefined} onDown={i < open.length - 1 ? () => move(i, 1) : undefined}
                onDelete={async () => { if (await confirmAction({ title: "Bosqichni o'chirish", message: `"${s.name}" bosqichi o'chirilsinmi?` })) delStage.mutate(s.id, { onError }) }} />
            ))}
            <div className="flex items-center gap-2 mt-1">
              <input value={newStage} onChange={(e) => setNewStage(e.target.value)} onKeyDown={(e) => { if (e.key === "Enter") add() }}
                placeholder="Yangi bosqich nomi" className={INPUT} />
              <button onClick={add} disabled={!newStage.trim()} aria-label="Bosqich qo'shish"
                className="h-control-md aspect-square shrink-0 flex items-center justify-center rounded-full bg-accent text-ink-on-accent disabled:opacity-40 transition-opacity"><Plus size={16} /></button>
            </div>
            <span className="text-sm font-medium text-ink-muted mt-4 mb-1">Yakuniy bosqichlar</span>
            {closed.map((s) => <StageRow key={s.id} stage={s} templates={templates} onSave={(p) => save.mutate({ id: s.id, pipeline_id: pipeline.id, ...p }, { onError })} />)}
          </div>

          {/* 115: off the tab strip into the "Arxiv" list; a past event's voronka goes there by itself */}
          <label className="flex items-center gap-3 p-3 rounded-control bg-surface-sunken cursor-pointer">
            <span className="flex-1 min-w-0">
              <span className="block text-base font-medium text-ink">Arxivda</span>
              <span className="block text-sm text-ink-muted">
                {eventGone ? "Tadbiri o'tgan — voronka o'zi arxivda turadi" : "Tablarda ko'rinmaydi, «Arxiv» ro'yxatida qoladi. Lidlar tushishda davom etadi"}
              </span>
            </span>
            {!eventGone && <Switch on={pipeline.archived} label="Arxivda"
              onChange={(on) => setArchived.mutate({ id: pipeline.id, archived: on }, { onError })} />}
          </label>

          <button onClick={removePipeline} className="self-start flex items-center gap-1.5 h-control-md px-3 rounded-full text-base font-medium text-danger-text hover:bg-danger-soft transition-colors">
            <Trash size={16} />Voronkani o'chirish
          </button>
        </div>
      </motion.div>
    </div>
  )
}

function StageRow({ stage, templates, onSave, onUp, onDown, onDelete }: {
  stage: Stage; templates: TgTemplate[]; onSave: (p: Partial<Stage>) => void; onUp?: () => void; onDown?: () => void; onDelete?: () => void
}) {
  const [name, setName] = useState(stage.name)
  const iconBtn = "p-2.5 sm:p-1.5 rounded-full text-ink-muted hover:text-ink hover:bg-mute-ghost-hover transition-colors disabled:opacity-30 disabled:pointer-events-none"
  return (
    <div className="rounded-control bg-surface-sunken">
    {/* a phone has no room for the name beside five controls: they go under it */}
    <div className="flex items-center gap-2 min-h-11 px-2 max-sm:flex-wrap max-sm:gap-1 max-sm:py-1.5">
      <Popover width={176} trigger={(_, toggle) => (
        <button type="button" onClick={toggle} aria-label={`${stage.name} rangi`} className="w-4 h-4 rounded-full shrink-0 block" style={{ backgroundColor: stage.color }} />
      )}>
        {(close) => (
          <div className="grid grid-cols-4 gap-2 p-1">
            {COLORS.map((c) => (
              <button key={c} type="button" aria-label={c} onClick={() => { onSave({ color: c }); close() }}
                className={`w-8 h-8 rounded-full ${c === stage.color ? "ring-2 ring-offset-2 ring-ink ring-offset-surface-raised" : ""}`} style={{ backgroundColor: c }} />
            ))}
          </div>
        )}
      </Popover>
      <input value={name} onChange={(e) => setName(e.target.value)} aria-label="Bosqich nomi"
        onBlur={() => { const v = name.trim(); if (v && v !== stage.name) onSave({ name: v }); else setName(stage.name) }}
        className="flex-1 min-w-0 max-sm:min-w-[calc(100%-2rem)] bg-transparent text-base text-ink focus:outline-none" />
      {templates.length > 0 && (
        <label className={`shrink-0 h-8 pl-2 pr-1 inline-flex items-center gap-1 rounded-full text-sm ${stage.tg_template_id ? "bg-[#2AABEE] text-white" : "bg-surface text-ink-muted"}`}
          title="Bitim shu bosqichga o'tganda mijozga Telegramda yuborishni taklif qiladi">
          <TelegramLogo size={16} weight={stage.tg_template_id ? "fill" : "regular"} />
          <select value={stage.tg_template_id ?? ""} onChange={(e) => onSave({ tg_template_id: e.target.value || null })} aria-label={`${stage.name}: Telegram xabari`}
            className="max-w-32 max-sm:w-20 bg-transparent text-sm focus:outline-none truncate">
            <option value="">Xabarsiz</option>
            {templates.map((t) => <option key={t.id} value={t.id}>{t.title}</option>)}
          </select>
        </label>
      )}
      {!stage.is_won && !stage.is_lost && (
        <button type="button" aria-pressed={!!stage.ask_call_result} onClick={() => onSave({ ask_call_result: !stage.ask_call_result, ask_next_step: false })}
          aria-label={`${stage.name}: o'tkazganda qo'ng'iroq natijasi so'ralsin`}
          title={stage.ask_call_result ? "Bitim shu bosqichga o'tkazilganda qo'ng'iroq natijasi so'raladi. O'chirish uchun bosing" : "O'tkazganda qo'ng'iroq natijasi so'ralsin (ko'tarmadi / keyinroq dedi)"}
          className={`shrink-0 size-8 rounded-full flex items-center justify-center transition-colors ${stage.ask_call_result ? "bg-accent text-ink-on-accent" : "bg-surface text-ink-muted hover:text-ink"}`}><PhoneX size={16} /></button>
      )}
      {!stage.is_won && !stage.is_lost && (
        <button type="button" aria-pressed={stage.ask_next_step} onClick={() => onSave({ ask_next_step: !stage.ask_next_step, ask_call_result: false })}
          aria-label={`${stage.name}: o'tkazganda keyingi qadam sanasi so'ralsin`}
          title={stage.ask_next_step ? "Bitim shu bosqichga o'tkazilganda keyingi qadam sanasi so'raladi. O'chirish uchun bosing" : "O'tkazganda keyingi qadam sanasi so'ralsin"}
          className={`shrink-0 size-8 rounded-full flex items-center justify-center transition-colors ${stage.ask_next_step ? "bg-accent text-ink-on-accent" : "bg-surface text-ink-muted hover:text-ink"}`}><CalendarCheck size={16} /></button>
      )}
      {stage.is_won && <span className="text-sm text-success-text">Yutildi</span>}
      {stage.is_lost && <span className="text-sm text-danger-text">Yutqazildi</span>}
      {(onUp || onDown) && <>
        <button onClick={onUp} disabled={!onUp} aria-label="Yuqoriga" className={iconBtn}><ArrowUp size={16} /></button>
        <button onClick={onDown} disabled={!onDown} aria-label="Pastga" className={iconBtn}><ArrowDown size={16} /></button>
      </>}
      {onDelete && <button onClick={onDelete} aria-label="O'chirish" className={`${iconBtn} hover:text-danger-text`}><Trash size={16} /></button>}
    </div>
    {stage.ask_next_step && (
      <div className="flex flex-col gap-2 px-2 pb-3 pt-1">
        <StageText label="Oynadagi savol" value={stage.next_step_question} placeholder="Mijoz qachon to'lov qiladi?" onSave={(v) => onSave({ next_step_question: v })} />
        <StageText label="Ochiladigan vazifa" value={stage.next_step_task} placeholder="Qayta xabar olish: to'lov" onSave={(v) => onSave({ next_step_task: v })} />
        <span className="text-sm text-ink-muted">Bitim triggerdan o'tsa oyna chiqmaydi: mas'ulga «Keyingi qadam sanasini belgilash» vazifasi ochiladi</span>
      </div>
    )}
    </div>
  )
}

/** Saved on leaving the field; an emptied one goes back */
function StageText({ label, value, placeholder, onSave }: { label: string; value: string; placeholder: string; onSave: (v: string) => void }) {
  const [text, setText] = useState(value)
  return (
    <label className="flex flex-col gap-1">
      <span className="text-sm text-ink-muted">{label}</span>
      <input value={text} maxLength={120} placeholder={placeholder} onChange={(e) => setText(e.target.value)} onKeyDown={(e) => { if (e.key === "Enter") e.currentTarget.blur() }}
        onBlur={() => { const v = text.trim(); if (v && v !== value) onSave(v); else setText(value) }} className={INPUT} />
    </label>
  )
}

/** The prompt a site builder (Claude) gets: everything it needs, the address written in */
const sitePrompt = (url: string) => `Saytdagi formani bizning CRM'ga ulab ber. Hamma narsa shu yerda, mendan boshqa narsa so'rama.

Forma yuborilganda brauzerning o'zidan (fetch) shu manzilga POST qilinsin:
${url}

- Content-Type: application/json
- Maydonlar:
  - "name" — ism (majburiy)
  - "phone" — telefon (majburiy)
  - formadagi qolgan savollar o'zbekcha kalit bilan, masalan: "Lavozim", "Soha", "Kompaniya"
- Sahifa manzilida utm_source, utm_medium, utm_campaign, utm_content, utm_term yoki fbclid bo'lsa, ularni ham xuddi shu nom bilan JSON'ga qo'shib yubor — reklama qaysi lidni olib kelganini bilish uchun.
- Bu manzil brauzerdan so'rov qabul qiladi (CORS ochiq), server, endpoint yoki env kerak emas. Manzilni to'g'ridan-to'g'ri kodga yoz.
- Javob {"ok":true} bo'lsa, formani yashirib "Rahmat! Tez orada siz bilan bog'lanamiz" deb ko'rsat.
- Xato bo'lsa "Xatolik yuz berdi, qayta urinib ko'ring" deb ko'rsat.
- Yuborilayotganda tugmani o'chirib qo'y, ikki marta lid ketmasin.`

/** 086: this voronka's own lead address (the "sayt" source + ?voronka=) — works for any form:
 *  our own sites, Tilda, Framer. Meta has one webhook per page, so it keeps its source's voronka. */
function LeadIntake({ pipeline }: { pipeline: Pipeline }) {
  const { data: sources = [] } = useLeadSources(true)
  const [copied, setCopied] = useState<"url" | "prompt" | null>(null)
  const sayt = sources.find((s) => s.id === "sayt")
  if (!sayt) return null
  const url = `${leadHookUrl(sayt)}&voronka=${pipeline.id}`
  const copy = (what: "url" | "prompt") =>
    navigator.clipboard.writeText(what === "url" ? url : sitePrompt(url)).then(() => { setCopied(what); setTimeout(() => setCopied(null), 1500) },
      () => toast.error("Nusxalanmadi", "Brauzer ruxsat bermadi — qayta bosib ko'ring"))
  return (
    <div className="flex flex-col gap-1.5">
      <span className="text-sm font-medium text-ink-muted">Lid qabul qilish</span>
      {!sayt.enabled && <div className="px-3 py-2 rounded-control text-sm bg-danger-soft text-danger-dark">"Boshqa sayt / forma" manbasi o'chiq — Integratsiyalar → Lid manbalari'da yoqing.</div>}
      <div className="flex items-center gap-3 p-3 rounded-control bg-surface-sunken">
        <span className="size-10 shrink-0 rounded-full bg-surface flex items-center justify-center text-ink"><Globe size={20} /></span>
        <span className="flex-1 min-w-0">
          <span className="block text-base font-medium text-ink">Saytni ulash</span>
          <span className="block text-sm text-ink-muted truncate">Arizalar shu voronkaga</span>
        </span>
        <button type="button" onClick={() => copy("prompt")}
          className="h-control-md px-4 shrink-0 rounded-full inline-flex items-center gap-1.5 bg-accent text-ink-on-accent hover:bg-accent-hover text-base font-medium whitespace-nowrap transition-colors">
          {copied === "prompt" ? <Check size={16} /> : <Copy size={16} />}{copied === "prompt" ? "Nusxalandi" : "Prompt"}
        </button>
      </div>
      <button type="button" onClick={() => copy("url")} className="self-start px-1 text-sm text-ink-muted underline underline-offset-2 hover:text-ink transition-colors">
        {copied === "url" ? "Manzil nusxalandi" : "Tilda / Framer uchun manzilni nusxalash"}
      </button>
    </div>
  )
}

/** 093: a site application scores 0–7 (position, turnover, company); this many points = a qualified lead,
 *  the only kind Meta hears about as "Lead". Applies to applications that arrive after the change. */
function LeadThreshold({ pipeline, onError }: { pipeline: Pipeline; onError: (e: Error) => void }) {
  const save = useSetPipelineThreshold()
  return (
    <div className="flex flex-col gap-1.5">
      <span className="text-sm font-medium text-ink-muted">Sifatli lid chegarasi</span>
      <label className="flex items-center gap-3 p-3 rounded-control bg-surface-sunken">
        <span className="flex-1 min-w-0">
          <span className="block text-base font-medium text-ink">Kamida shuncha ball</span>
          <span className="block text-sm text-ink-muted">Saytdagi ariza 0–7 ball oladi: lavozim, aylanma, kompaniya. Shundan yuqorisi sifatli lid — Meta'ga faqat ular "Lead" bo'lib boradi.</span>
        </span>
        <select value={pipeline.lead_threshold} aria-label="Sifatli lid chegarasi"
          onChange={(e) => save.mutate({ id: pipeline.id, value: Number(e.target.value) }, { onError })}
          className="h-control-md w-20 shrink-0 px-3 rounded-control bg-surface border border-line text-base text-ink tabular-nums">
          {[0, 1, 2, 3, 4, 5, 6, 7].map((n) => <option key={n} value={n}>{n}</option>)}
        </select>
      </label>
    </div>
  )
}

/** 088/114: new form and call leads go to the ticked sellers in turn, else the default assignee */
function LeadSharing({ pipeline, onError }: { pipeline: Pipeline; onError: (e: Error) => void }) {
  const { data: users = [] } = useUsers()
  const { data: ticked = [] } = usePipelineSellers(pipeline.id)
  const setOn = useSetPipelineAutoAssign()
  const setSeller = useSetPipelineSeller()
  const setDefault = useSetPipelineDefaultAssignee()
  const sellers = users.filter((u) => ticked.includes(u.id) || (u.is_active && u.department === "sotuv"))
  const staffList = users.filter((u) => u.is_active || u.id === pipeline.default_assignee_id)
  return (
    <div className="flex flex-col gap-1.5">
      <span className="text-sm font-medium text-ink-muted">Lidlarni taqsimlash</span>
      <div className="flex flex-col rounded-control bg-surface-sunken">
        <label className="flex items-center gap-3 p-3 cursor-pointer">
          <span className="flex-1 min-w-0">
            <span className="block text-base font-medium text-ink">Sotuvchilarga navbat bilan</span>
            <span className="block text-sm text-ink-muted">Saytdan va qo'ng'iroqdan kelgan yangi lidlar</span>
          </span>
          <Switch on={pipeline.auto_assign} label="Lidlarni taqsimlash" onChange={(on) => setOn.mutate({ id: pipeline.id, on }, { onError })} />
        </label>
        {pipeline.auto_assign && sellers.map((u) => (
          <label key={u.id} className="flex items-center gap-3 px-3 h-11 border-t border-line cursor-pointer">
            <input type="checkbox" checked={ticked.includes(u.id)} className="size-4 shrink-0 accent-[var(--ds-color-bg-inverted)]"
              onChange={(e) => setSeller.mutate({ pipelineId: pipeline.id, userId: u.id, on: e.target.checked }, { onError })} />
            <span className="flex-1 min-w-0 text-base text-ink truncate">{u.full_name}</span>
            {!u.pbx_ext && <span className="shrink-0 text-sm text-ink-muted">ichki raqami yo'q</span>}
          </label>
        ))}
        <div className="flex flex-col gap-1.5 p-3 border-t border-line">
          <span className="text-base font-medium text-ink">Standart mas'ul</span>
          <span className="text-sm text-ink-muted">
            {pipeline.auto_assign && ticked.length > 0
              ? "Navbat bilan taqsimlash yoqilgan — avval navbatdagi sotuvchi tanlanadi"
              : "Saytdan, formadan va qo'ng'iroqdan tushgan yangi lidlar avtomatik biriktiriladi"}
          </span>
          <select value={pipeline.default_assignee_id ?? ""} aria-label="Standart mas'ul"
            onChange={(e) => setDefault.mutate({ id: pipeline.id, userId: e.target.value || null }, { onError })}
            className="w-full h-control-md px-3 rounded-control bg-surface border border-line text-base text-ink focus:outline-none focus:border-line-focus transition-colors">
            <option value="">Belgilanmagan</option>
            {staffList.map((u) => (
              <option key={u.id} value={u.id}>{u.full_name}{u.is_active === false ? " (nofaol)" : ""}</option>
            ))}
          </select>
        </div>
      </div>
      {pipeline.auto_assign && ticked.length === 0 && !pipeline.default_assignee_id && (
        <p className="px-1 text-sm text-danger-text">Sotuvchi belgilanmagan — lidlar mas'ulsiz qoladi</p>
      )}
    </div>
  )
}
