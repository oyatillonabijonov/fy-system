import { useQuery, useMutation, useQueryClient } from "@tanstack/react-query"
import {
  getEvents,
  getEvent,
  getParticipants,
  getParticipantCounts,
  createEvent,
  updateEvent,
  deleteEvent,
  deleteParticipant,
  reorderParticipants,
  updateParticipant,
  enrollParticipant,
  type Event,
  type Participant,
  type CreateEventInput,
  type EnrollInput,
} from "@/lib/supabase/queries/events"
import { getEventTariffs, type EventTariff } from "@/lib/supabase/queries/tariffs"

export const EVENTS_KEY = ["events"] as const
export const EVENT_COUNTS_KEY = ["event-participant-counts"] as const
export const PARTICIPANTS_KEY = ["participants"] as const
// Prefix of every Moliya query (KPIs, payments log, debtors). Declared here, not in
// useFinance.ts, because useFinance/useCashback/usePayments all import useEvents.
export const FINANCE_KEY = ["finance"] as const
export const TARIFFS_KEY = ["event-tariffs"] as const

export function useEvents() {
  return useQuery({
    queryKey: EVENTS_KEY,
    queryFn: getEvents,
    staleTime: 1000 * 60 * 3,
  })
}

export function useEvent(eventId: string) {
  return useQuery({
    queryKey: [...EVENTS_KEY, eventId],
    queryFn: () => getEvent(eventId),
    staleTime: 1000 * 60 * 3,
    enabled: !!eventId,
  })
}

export function useParticipants(eventId: string) {
  return useQuery({
    queryKey: [...PARTICIPANTS_KEY, eventId],
    queryFn: () => getParticipants(eventId),
    staleTime: 1000 * 60 * 2,
    enabled: !!eventId,
  })
}

export function useParticipantCounts(eventIds: string[]) {
  return useQuery({
    queryKey: [...EVENT_COUNTS_KEY, eventIds],
    queryFn: () => getParticipantCounts(eventIds),
    enabled: eventIds.length > 0,
  })
}

export function useEventTariffs(eventId: string) {
  return useQuery<EventTariff[]>({
    queryKey: [...TARIFFS_KEY, eventId],
    queryFn: () => getEventTariffs(eventId),
    enabled: !!eventId,
  })
}

export function useCreateEvent() {
  const qc = useQueryClient()
  return useMutation({
    meta: { success: "Tadbir yaratildi" },
    mutationFn: (input: CreateEventInput) => createEvent(input),
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: EVENTS_KEY })
      qc.invalidateQueries({ queryKey: EVENT_COUNTS_KEY })
    },
  })
}

/** Put an event away by hand (is_active = false) or bring it back; a past event is archived anyway */
export function useSetEventArchived() {
  const qc = useQueryClient()
  return useMutation({
    meta: { success: (_d, v) => ((v as { archived: boolean }).archived ? "Tadbir arxivga o'tdi" : "Tadbir arxivdan chiqdi") },
    mutationFn: ({ id, archived }: { id: string; archived: boolean }) => updateEvent(id, { is_active: !archived }),
    onSuccess: () => qc.invalidateQueries({ queryKey: EVENTS_KEY }),
  })
}

export function useDeleteEvent() {
  const qc = useQueryClient()
  return useMutation({
    meta: { success: "Tadbir o'chirildi" },
    mutationFn: (id: string) => deleteEvent(id),
    onMutate: async (id) => {
      await qc.cancelQueries({ queryKey: EVENTS_KEY })
      const previous = qc.getQueryData<Event[]>(EVENTS_KEY)
      qc.setQueryData<Event[]>(EVENTS_KEY, (old) =>
        old?.filter((e) => e.id !== id)
      )
      return { previous }
    },
    onError: (_err, _id, context) => {
      if (context?.previous) qc.setQueryData(EVENTS_KEY, context.previous)
    },
    onSettled: () => {
      qc.invalidateQueries({ queryKey: EVENTS_KEY })
      qc.invalidateQueries({ queryKey: EVENT_COUNTS_KEY })
      // Deleting an event cascade-deletes its participants + payments (035),
      // so income and debt both move — keep the Moliya KPIs fresh.
      qc.invalidateQueries({ queryKey: FINANCE_KEY })
    },
  })
}

// Enroll a client (existing or new) with a tariff + seller. Price comes from the
// tariff inside the RPC; money is recorded later in Moliya, never here.
export function useEnrollParticipant(eventId: string) {
  const qc = useQueryClient()
  return useMutation({
    meta: { success: "Ishtirokchi qo'shildi", silent: true },
    mutationFn: (vars: Omit<EnrollInput, "eventId">) => enrollParticipant({ ...vars, eventId }),
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: [...PARTICIPANTS_KEY, eventId] })
      qc.invalidateQueries({ queryKey: EVENT_COUNTS_KEY })
      qc.invalidateQueries({ queryKey: EVENTS_KEY })
      qc.invalidateQueries({ queryKey: ["clients"] })
      qc.invalidateQueries({ queryKey: ["client-journey"] })
      qc.invalidateQueries({ queryKey: ["client-participations"] })
      qc.invalidateQueries({ queryKey: FINANCE_KEY }) // new price → new debt
    },
  })
}

// Update a participant (e.g. inline-edit the agreed price). Debt = price - paid
// is derived, so the log/table refresh on price change too.
export function useUpdateParticipant(eventId: string) {
  const qc = useQueryClient()
  return useMutation({
    meta: { success: "Saqlandi" },
    mutationFn: (vars: { id: string; updates: Parameters<typeof updateParticipant>[1] }) =>
      updateParticipant(vars.id, vars.updates),
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: [...PARTICIPANTS_KEY, eventId] })
      qc.invalidateQueries({ queryKey: EVENT_COUNTS_KEY })
      qc.invalidateQueries({ queryKey: ["clients"] })
      qc.invalidateQueries({ queryKey: ["recent-payments"] })
      qc.invalidateQueries({ queryKey: ["event-payments"] })
      qc.invalidateQueries({ queryKey: FINANCE_KEY })
    },
  })
}

export function useDeleteParticipant(eventId: string) {
  const qc = useQueryClient()
  return useMutation({
    meta: { success: "Ishtirokchi o'chirildi" },
    mutationFn: (id: string) => deleteParticipant(id),
    onMutate: async (id) => {
      await qc.cancelQueries({ queryKey: [...PARTICIPANTS_KEY, eventId] })
      const previous = qc.getQueryData<Participant[]>([...PARTICIPANTS_KEY, eventId])
      qc.setQueryData<Participant[]>([...PARTICIPANTS_KEY, eventId], (old) =>
        old?.filter((p) => p.id !== id)
      )
      return { previous }
    },
    onError: (_err, _id, context) => {
      if (context?.previous) qc.setQueryData([...PARTICIPANTS_KEY, eventId], context.previous)
    },
    onSettled: () => {
      qc.invalidateQueries({ queryKey: [...PARTICIPANTS_KEY, eventId] })
      qc.invalidateQueries({ queryKey: EVENT_COUNTS_KEY })
      qc.invalidateQueries({ queryKey: FINANCE_KEY })
    },
  })
}

export function useReorderParticipants(eventId: string) {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: (items: { id: string; sort_order: number }[]) => reorderParticipants(items),
    onMutate: async (items) => {
      await qc.cancelQueries({ queryKey: [...PARTICIPANTS_KEY, eventId] })
      const previous = qc.getQueryData<Participant[]>([...PARTICIPANTS_KEY, eventId])
      // Apply optimistic reorder
      qc.setQueryData<Participant[]>([...PARTICIPANTS_KEY, eventId], (old) => {
        if (!old) return old
        const orderMap = new Map(items.map((i) => [i.id, i.sort_order]))
        return [...old].sort((a, b) => (orderMap.get(a.id) ?? a.sort_order) - (orderMap.get(b.id) ?? b.sort_order))
      })
      return { previous }
    },
    onError: (_err, _items, context) => {
      if (context?.previous) qc.setQueryData([...PARTICIPANTS_KEY, eventId], context.previous)
    },
    onSettled: () => {
      qc.invalidateQueries({ queryKey: [...PARTICIPANTS_KEY, eventId] })
    },
  })
}
