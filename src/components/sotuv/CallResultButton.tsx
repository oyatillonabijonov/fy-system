import { Phone } from "@phosphor-icons/react"
import { useRecordCallResult } from "@/hooks/useSotuv"
import { askCallResult } from "@/lib/callResult"
import type { Lead } from "@/lib/supabase/queries/sotuv"

/** On a bitim standing in a stage that asks (121): what the last call gave, through the same dialog. Cards open on
 *  click, so the button keeps its own clicks and keys to itself. */
export function CallResultButton({ lead, className }: { lead: Lead; className: string }) {
  const record = useRecordCallResult()
  return (
    <button type="button" disabled={record.isPending} onKeyDown={(e) => e.stopPropagation()}
      onClick={async (e) => { e.stopPropagation(); const call = await askCallResult(lead.client?.full_name ?? lead.name); if (call) record.mutate({ id: lead.id, call }) }}
      className={`inline-flex items-center justify-center whitespace-nowrap rounded-full text-ink transition-colors disabled:opacity-40 ${className}`}>
      <Phone size={className.includes("h-6") ? 12 : 16} weight={className.includes("h-6") ? "bold" : "regular"} />Qo'ng'iroq natijasi
    </button>
  )
}
