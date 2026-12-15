import { expect, test } from "bun:test"
import { canSaveLater, quickTimes } from "./callResult"

const now = new Date("2026-12-15T10:07:00Z")   // 15:07 in Tashkent
test("quick picks: two hours from now (rounded up to 5 minutes) and tomorrow 11:00", () => {
  expect(quickTimes(now)).toEqual([
    { label: "2 soatdan keyin", date: "2026-12-15", time: "17:10" },
    { label: "Ertaga 11:00", date: "2026-12-16", time: "11:00" },
  ])
  expect(quickTimes(new Date("2026-12-15T18:30:00Z"))[0]).toMatchObject({ date: "2026-12-16", time: "01:30" })   // past midnight in Tashkent
})

test("'keyinroq' can't be saved without a time, or with a past one", () => {
  expect(canSaveLater("", "15:30", now)).toBe(false)
  expect(canSaveLater("2026-12-18", "", now)).toBe(false)
  expect(canSaveLater("2026-12-15", "15:07", now)).toBe(false)
  expect(canSaveLater("2026-12-15", "15:08", now)).toBe(true)
})
