import { expect, test } from "bun:test"
import { PRESETS, applyPreset, canEnable, draftError, emptiesQueue, emptyDraft, whenLabel } from "./triggers"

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
