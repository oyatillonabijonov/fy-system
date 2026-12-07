import { useEffect, useRef, useState } from "react"
import { Archive, Check } from "@phosphor-icons/react"
import { Sheet } from "@/components/ui/Sheet"

export interface ArchiveItem { id: string; name: string; hint?: string | null; dot?: string }

/** Past / put-away events and voronkalar: one "Arxiv · N" button instead of a tab each.
 *  Desktop: a dropdown; phone (`mobile`): a chip that opens a bottom sheet. */
export function ArchivePicker({ items, selectedId, onPick, mobile, chipClass }: {
  items: ArchiveItem[]; selectedId: string; onPick: (id: string) => void; mobile?: boolean; chipClass?: string
}) {
  const [open, setOpen] = useState(false)
  const ref = useRef<HTMLDivElement>(null)

  useEffect(() => {
    if (!open || mobile) return
    const onDoc = (e: MouseEvent) => { if (ref.current && !ref.current.contains(e.target as Node)) setOpen(false) }
    document.addEventListener("mousedown", onDoc)
    return () => document.removeEventListener("mousedown", onDoc)
  }, [open, mobile])

  if (items.length === 0) return null
  const pick = (id: string) => { onPick(id); setOpen(false) }
  const label = <><Archive size={16} />Arxiv · {items.length}</>

  if (mobile) return (
    <>
      <button type="button" onClick={() => setOpen(true)} className={chipClass}>{label}</button>
      <Sheet open={open} onClose={() => setOpen(false)} title="Arxiv">
        <div className="rounded-surface bg-surface-sunken overflow-hidden">
          {items.map((it) => (
            <button key={it.id} type="button" onClick={() => pick(it.id)}
              className="w-full min-h-14 px-4 py-2 flex items-center gap-3 text-left border-b border-line last:border-0 active:bg-surface-sunken-hover">
              {it.dot && <span className="size-2 rounded-full shrink-0" style={{ backgroundColor: it.dot }} />}
              <span className="flex-1 min-w-0 flex flex-col">
                <span className="text-base font-medium text-ink truncate">{it.name}</span>
                {it.hint && <span className="text-sm text-ink-muted tabular-nums">{it.hint}</span>}
              </span>
              {it.id === selectedId && <Check size={18} className="text-ink shrink-0" />}
            </button>
          ))}
        </div>
      </Sheet>
    </>
  )

  return (
    <div className="relative shrink-0" ref={ref}>
      <button type="button" onClick={() => setOpen((o) => !o)} aria-expanded={open}
        className={`shrink-0 inline-flex items-center gap-1.5 h-9 px-3 rounded-full text-base font-medium whitespace-nowrap transition-colors ${
          open ? "bg-mute-soft text-ink" : "text-ink-muted hover:text-ink hover:bg-mute-ghost-hover"}`}>
        {label}
      </button>
      {open && (
        <div className="absolute right-0 top-full mt-1.5 p-1 bg-surface-raised border border-line rounded-menu z-20 min-w-[240px] max-h-[320px] overflow-y-auto no-scrollbar">
          {items.map((it) => (
            <button key={it.id} type="button" onClick={() => pick(it.id)}
              className="w-full flex items-center gap-2.5 px-2.5 py-2 rounded-item hover:bg-mute-ghost-hover transition-colors text-left">
              {it.dot && <span className="size-2 rounded-full shrink-0" style={{ backgroundColor: it.dot }} />}
              <span className="flex-1 min-w-0 flex flex-col">
                <span className="text-base font-medium text-ink truncate">{it.name}</span>
                {it.hint && <span className="text-sm text-ink-muted tabular-nums">{it.hint}</span>}
              </span>
              {it.id === selectedId && <Check size={16} className="text-ink shrink-0" />}
            </button>
          ))}
        </div>
      )}
    </div>
  )
}
