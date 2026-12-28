import { expect, test } from "bun:test"
import { buildWeek, doneJoke, lateJoke } from "./humor"

const days = Array.from({ length: 300 }, (_, i) => new Date(Date.UTC(2026, 11, 1 + i)).toISOString().slice(0, 10))

test("about one message in three carries a joke, and every line gets its turn", () => {
  const late = days.map((d) => lateJoke(3, d, "Banner")).filter(Boolean)
  expect(late.length).toBeGreaterThan(70)
  expect(late.length).toBeLessThan(130)
  expect(new Set(late).size).toBe(3)
  const done = new Set(days.map((d) => doneJoke("Nuriddin", true, d, "Banner")))
  expect(done).toEqual(new Set([null, "Yoooooggeeeeee", "Muddatidan oldin-a? Kim bu, Nuriddinni qayerga yashirdingiz?"]))
})

test("the Hojimuqon line comes only after a week, and never on his own task", () => {
  const seen = (late: number, who: string) => days.some((d) => lateJoke(late, d, "Banner", [who])?.includes("Hojimuqon"))
  expect(seen(7, "Nuriddin Mo'sajonov")).toBe(true)
  expect(seen(6, "Nuriddin Mo'sajonov")).toBe(false)
  expect(seen(7, "Hojimuqon Xalilov")).toBe(false)
})

test("Friday's message leaves out whoever is missing", () => {
  expect(buildWeek(null, null)).toBeNull()
  expect(buildWeek({ name: "@a", done: 7 }, null)).not.toContain("🐢")
  expect(buildWeek({ name: "@a", done: 7 }, { name: "@b", overdue: 4 })).toContain("🐢 Hafta toshbaqasi: @b, 4 ta")
})
