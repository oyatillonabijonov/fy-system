import { expect, test } from "bun:test"
import { PRESETS, applyPreset, canEnable, cardWhen, draftError, fireAt, emptiesQueue, emptyDraft, whenLabel } from "./triggers"

test("when a trigger acts, in words", () => {
  expect(whenLabel(0, "min")).toBe("darhol")
  expect(whenLabel(5, "min")).toBe("5 daqiqadan keyin")
  expect(whenLabel(20, "hour")).toBe("20 soatdan keyin")
  expect(whenLabel(2, "day")).toBe("2 kundan keyin")
})

test("a preset only fills the form: the stage stays, the SMS text stays empty", () => {
  const d = applyPreset(emptyDraft("stage-1"), PRESETS.find((p) => p.name === "Ikkinchi urinish")!)
  expect(d).toMatchObject({ stage_id: "stage-1", name: "Ikkinchi urinish", event: "stage_enter", action: "sms", delay_amount: 2, delay_unit: "day", action_cfg: {} })
  const call = applyPreset(emptyDraft("stage-1"), PRESETS.find((p) => p.name === "Qayta qo'ng'iroq")!)
  expect(call.action_cfg).toMatchObject({ kind: "call", due: { type: "next_workday", at: "11:00" } })
})

test("what can't be saved and what can't be switched on", () => {
  const sms = { ...emptyDraft("s"), action: "sms" as const, action_cfg: {} }
  expect(draftError(sms, [])).toBeNull()          // saving without a text is fine…
  expect(canEnable(sms)).toBe(false)              // …switching on isn't
  expect(canEnable({ ...sms, action_cfg: { template_id: "t" } })).toBe(true)
  expect(draftError({ ...emptyDraft("s"), action: "task_open", action_cfg: { text: " " } }, [])).toBe("Vazifa matnini yozing")
  expect(draftError({ ...emptyDraft("s"), action: "stage_set", action_cfg: { stage_id: "lost" } }, [{ id: "lost", is_lost: true }])).toBe("Yutqazish sababini tanlang")
  expect(draftError({ ...emptyDraft("s"), action: "stage_set", action_cfg: { stage_id: "lost", loss_reason: "Narx" } }, [{ id: "lost", is_lost: true }])).toBeNull()
  expect(draftError({ ...emptyDraft("s"), action: "owner_set", action_cfg: { mode: "round_robin", users: [] } }, [])).toBe("Xodim tanlang")
})

test("an edit of a running trigger empties its queue, unless only the name changed", () => {
  const t = { ...emptyDraft("s"), id: "t", enabled: true, name: "a", action_cfg: { template_id: "x" } }
  expect(emptiesQueue(t, { ...t, name: "b" })).toBe(false)
  expect(emptiesQueue(t, { ...t, delay_amount: 3 })).toBe(true)
  expect(emptiesQueue(t, { ...t, action_cfg: { template_id: "y" } })).toBe(true)
  expect(emptiesQueue({ ...t, enabled: false }, { ...t, enabled: false, delay_amount: 3 })).toBe(false)
})

test("the card says when, for every kind of event", () => {
  const t = { delay_amount: 0, delay_unit: "min" as const, event_cfg: {} }
  expect(cardWhen({ ...t, event: "stage_enter", delay_amount: 2, delay_unit: "day" })).toBe("2 kundan keyin")
  expect(cardWhen({ ...t, event: "pay_full" })).toBe("To'liq to'langanda · darhol")
  expect(cardWhen({ ...t, event: "event_before", event_cfg: { days: 1, at: "11:00" } })).toBe("1 kun oldin, 11:00")
  expect(cardWhen({ ...t, event: "event_after", event_cfg: { days: 0, at: "18:00" } })).toBe("tadbir tugagan kuni, 18:00")
  expect(cardWhen({ ...t, event: "at_datetime", event_cfg: { at: "2026-12-20T10:00" } })).toBe("20-dek, 10:00")
})

test("the all-stages column takes only payment, task and time events; participants get only SMS", () => {
  const all = emptyDraft(null)
  expect(all.event).toBe("pay_full")
  expect(draftError({ ...all, event: "stage_enter" }, [])).toBe("Bu voqea uchun bosqichni tanlang")
  expect(draftError({ ...all, event: "event_after", event_cfg: { days: 4, at: "11:00", audience: "participants" }, action: "task_open", action_cfg: { text: "x" } }, [])).toBe("Tadbir ishtirokchilariga faqat SMS yuboriladi")
  expect(draftError({ ...all, event: "at_datetime" }, [])).toBe("Sana va soatni tanlang")
  expect(draftError({ ...all, action: "notify_staff", action_cfg: { to: "users", text: "x", users: [] } }, [])).toBe("Xodim tanlang")
  // a preset for a stage event opened from that column lands in the first stage; a payment/time one stays
  expect(applyPreset(all, PRESETS.find((p) => p.name === "Bog'lana olmadik")!, "s1").stage_id).toBe("s1")
  expect(applyPreset(all, PRESETS.find((p) => p.name === "Tadbir eslatmasi")!, "s1").stage_id).toBeNull()
})

test("when a time trigger acts: from the first day back, from the LAST day on, in Tashkent days", () => {
  const ev = { date: "2026-12-23T20:00:00Z", end_date: "2026-12-26T03:00:00Z" }   // 24 Dec 01:00 … 26 Dec in Tashkent
  expect(fireAt({ event: "event_before", event_cfg: { days: 1, at: "11:00" } }, ev)!.toISOString()).toBe("2026-12-23T06:00:00.000Z")
  expect(fireAt({ event: "event_after", event_cfg: { days: 4, at: "02:00" } }, ev)!.toISOString()).toBe("2026-12-29T21:00:00.000Z")
  expect(fireAt({ event: "event_after", event_cfg: { days: 1, at: "11:00" } }, { date: ev.date, end_date: null })!.toISOString()).toBe("2026-12-25T06:00:00.000Z")
  expect(fireAt({ event: "event_before", event_cfg: { days: 1, at: "11:00" } }, null)).toBeNull()
  const exact = { ...emptyDraft(null), event: "at_datetime" as const, event_cfg: { at: "2026-12-20T10:00" } }
  expect(draftError(exact, [], Date.parse("2026-12-20T05:00:01Z"))).toBe("Bu sana va soat o'tib ketgan")
  expect(draftError(exact, [], Date.parse("2026-12-20T04:59:00Z"))).toBeNull()
})
