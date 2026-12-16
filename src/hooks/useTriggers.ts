import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query"
import { SOTUV_KEY } from "@/hooks/useSotuv"
import {
  applyToExisting, getSmsPreview, getTriggerRuns, getTriggers, getTriggerTexts, patchTrigger, saveTrigger, sendTestSms, setPipelineTriggers,
} from "@/lib/supabase/queries/triggers"

// Under SOTUV_KEY: LiveSync's "crm_triggers" refetches the section when a colleague edits
const KEY = [...SOTUV_KEY, "triggers"] as const

export const useTriggers = (pipelineId: string | null) =>
  useQuery({ queryKey: [...KEY, pipelineId], queryFn: () => getTriggers(pipelineId!), enabled: !!pipelineId, refetchOnMount: true })
export const useTriggerTexts = (pipelineId: string, on: boolean) =>
  useQuery({ queryKey: [...KEY, "texts", pipelineId], queryFn: () => getTriggerTexts(pipelineId), enabled: on, refetchOnMount: true })
export const useSmsPreview = (pipelineId: string, templateId: string | undefined) =>
  useQuery({ queryKey: [...KEY, "preview", pipelineId, templateId], queryFn: () => getSmsPreview(pipelineId, templateId!), enabled: !!templateId, refetchOnMount: true })
export const useTriggerRuns = (pipelineId: string, page: number, on: boolean) =>
  useQuery({ queryKey: [...KEY, "runs", pipelineId, page], queryFn: () => getTriggerRuns(pipelineId, page), enabled: on, refetchOnMount: true, refetchInterval: 30_000 })

function useTriggerMutation<V, R = void>(fn: (v: V) => Promise<R>, success?: string) {
  const qc = useQueryClient()
  return useMutation({ mutationFn: fn, meta: success ? { success } : undefined, onSettled: () => qc.invalidateQueries({ queryKey: SOTUV_KEY }) })
}
export const useSaveTrigger = () => useTriggerMutation(saveTrigger)
export const usePatchTrigger = () => useTriggerMutation(({ id, ...patch }: { id: string } & Parameters<typeof patchTrigger>[1]) => patchTrigger(id, patch))
export const useSetPipelineTriggers = () => useTriggerMutation(({ id, on }: { id: string; on: boolean }) => setPipelineTriggers(id, on))
export const useApplyToExisting = () => useTriggerMutation(({ id }: { id: string }) => applyToExisting(id, true))
export const useSendTestSms = () => useMutation({ mutationFn: sendTestSms, meta: { silent: true } })
