import { CalendarCheck } from "@phosphor-icons/react"
import { useSetNextStep } from "@/hooks/useSotuv"
import { askNextStep } from "@/lib/nextStep"
import type { Lead, Stage } from "@/lib/supabase/queries/sotuv"

/** On a bitim's page in a stage that asks for the next step (125): set the date (a trigger moved it here) or change it */
export function NextStepButton({ lead, stage, className }: { lead: Lead; stage: Stage; className: string }) {
  const set = useSetNextStep()
  return (
    <button type="button" disabled={set.isPending}
      onClick={async () => { const at = await askNextStep(stage, lead.client?.full_name ?? lead.name); if (at) set.mutate({ id: lead.id, at }) }}
      className={`inline-flex items-center justify-center whitespace-nowrap rounded-full text-ink transition-colors disabled:opacity-40 ${className}`}>
      <CalendarCheck size={16} />Keyingi qadam sanasi
    </button>
  )
}
