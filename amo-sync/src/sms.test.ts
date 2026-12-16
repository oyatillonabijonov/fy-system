import { expect, test } from "bun:test"
import { eskizState, importText, mapStatus, sameText, toPattern } from "./sms"

test("Eskiz statuses map to ours", () => {
  expect(mapStatus("DELIVRD")).toBe("delivered")
  expect(mapStatus("undeliv")).toBe("failed")
  expect(mapStatus("REJECTD")).toBe("failed")
  expect(mapStatus("TRANSMTD")).toBeNull()
  expect(mapStatus("")).toBeNull()
})

test("our template → Eskiz pattern: {ism} one word, other blanks up to 10 words", () => {
  expect(toPattern("Salom, {ism}! {sana} kuni")).toBe("Salom, %w! %w{1,10} kuni")
  expect(toPattern("Tayyor matn")).toBe("Tayyor matn")
})

test("Eskiz states: service and reklama are both approved (which is advertising is ours to say), the rest by name", () => {
  expect(eskizState("service")).toBe("approved")
  expect(eskizState("reklama")).toBe("approved")
  expect(eskizState("moderation")).toBe("moderation")
  expect(eskizState("rejected")).toBe("rejected")
  expect(eskizState("inproccess")).toBe("moderation")   // an unknown state is still waiting, not refused
})

test("an Eskiz template made on my.eskiz.uz becomes our text with named blanks", () => {
  expect(importText("Salom %w! %d{1,3} ga qo'ng'iroq: %w{1,15}")).toBe("Salom {matn1}! {matn2} ga qo'ng'iroq: {matn3}")
})

test("texts compare without caring about spacing and line breaks", () => {
  expect(sameText("Joylar tez to'lib boryapti!\n\nJoy band  qiling", "Joylar tez to'lib boryapti! Joy band qiling")).toBe(true)
  expect(sameText("A b", "A c")).toBe(false)
})
