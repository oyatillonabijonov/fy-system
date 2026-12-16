import { expect, test } from "bun:test"
import { askNextStep, nextStepDays, nextStepStore } from "./nextStep"

test("days are Tashkent's: past 19:00 UTC it is already tomorrow there; today has no hour filled in", () => {
  expect(nextStepDays(new Date("2026-12-31T19:30:00Z"))).toEqual([
    { label: "Bugun", date: "2027-01-01", time: "" },
    { label: "Ertaga", date: "2027-01-02", time: "11:00" },
    { label: "2 kundan keyin", date: "2027-01-03", time: "11:00" },
  ])
})

test("a second question cancels the first; the answer reaches the one that is open", async () => {
  const s = { next_step_question: "Qachon?", next_step_task: "V" }
  const a = askNextStep(s, "a"), b = askNextStep(s, "b")
  expect(nextStepStore.get()?.title).toBe("b")
  nextStepStore.settle("2026-12-20T11:00:00+05:00")
  expect(await a).toBeNull()
  expect(await b).toBe("2026-12-20T11:00:00+05:00")
})
