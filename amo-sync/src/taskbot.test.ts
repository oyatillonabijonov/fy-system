import { expect, test } from "bun:test"
import { resolveTasks, confirmation, buildPrompt, taskText, taskInput, isDoneReply, isDoneAlone, isNowReply, taskIdsFrom, listsTask, voiceOf } from "./taskbot"

const staff = [
  { id: "s1", full_name: "Jahongir Qahramonov", telegram: "@Jahongir_Qahramonov", role: "xodim" },
  { id: "s2", full_name: "Hikmat Abdurahmonov", telegram: null, role: "xodim" },
]
const events = [{ id: "e1", name: "Tog' safari 7.0 | Amirsoy", start: "2026-10-23", end: "2026-10-25", sections: ["Resort"] }]

test("owner by @username (any case), by exact staff name, or outside; event/date validated", () => {
  const r = resolveTasks({ tasks: [
    { title: " Amirsoy Resort to'lovlarini qilish ", assignee_username: "@jahongir_qahramonov", due_date: "2026-09-30", event: "Tog' safari 7.0 | Amirsoy", section: "Resort" },
    { title: "Spikerlarni tasdiqlatish", assignee_name: "Hikmat Abdurahmonov", due_date: "3-oktabr", event: "Noma'lum tadbir", section: "X" },
    { title: "Banner", assignee_name: "Dizayn agentlik" },
    { title: "  " },
  ] }, staff, events)
  expect(r).toHaveLength(3)
  expect(r[0]).toMatchObject({ title: "Amirsoy Resort to'lovlarini qilish", assignee_id: "s1", assignee_name: null, due_date: "2026-09-30", section: "Resort", owner_label: "@Jahongir_Qahramonov" })
  expect(r[0].event?.id).toBe("e1")
  expect(r[1]).toMatchObject({ assignee_id: "s2", due_date: null, event: null, section: null, owner_label: "Hikmat Abdurahmonov" })
  expect(r[2]).toMatchObject({ assignee_id: null, assignee_name: "Dizayn agentlik" })
})

test("confirmation shows owner, date and event › section, escaped", () => {
  const r = resolveTasks({ tasks: [{ title: "A <b>", assignee_username: "@Jahongir_Qahramonov", due_date: "2026-09-30", event: "Tog' safari 7.0 | Amirsoy", section: "Resort" }] }, staff, events)
  expect(confirmation(r)).toBe("✅ <b>Vazifa qo'shildi</b>\nA &lt;b&gt;\n👤 @Jahongir_Qahramonov · 📅 30-sentyabr · 📌 Tog' safari 7.0 | Amirsoy › Resort")
})

test("prompt carries today's weekday, staff handles and reply context", () => {
  const p = buildPrompt("ertagacha qil", "Resort narxlari keldi", "Oyatillo", "2026-09-29", "19:40", staff, events)
  expect(p).toContain("Bugun: 2026-09-29 (seshanba), hozir soat 19:40")
  expect(p).toContain("Hikmat Abdurahmonov — yo'q")
  expect(p).toContain('"""Resort narxlari keldi"""')
})

test("trigger: /vazifa@bot or @bot mention; bare /vazifa and other commands are left alone", () => {
  expect(taskText("/vazifa@fymoliyabot Resort to'lovi, @Jahongir_Qahramonov, ertaga", "fymoliyabot")).toBe("Resort to'lovi, @Jahongir_Qahramonov, ertaga")
  expect(taskText("/VAZIFA@FYmoliyabot  menyu", "fymoliyabot")).toBe("menyu")
  expect(taskText("@fymoliyabot banner tayyorlash", "fymoliyabot")).toBe("banner tayyorlash")
  expect(taskText("/vazifa Amirsoy to'lovi", "fymoliyabot")).toBeNull()
  expect(taskText("/task Amirsoy to'lovi, ertaga", "fymoliyabot")).toBe("Amirsoy to'lovi, ertaga")
  expect(taskText("/TASK@fymoliyabot banner", "fymoliyabot")).toBe("banner")
  expect(taskText("/task@otherbot banner", "fymoliyabot")).toBeNull()
  expect(taskText("/tasks ro'yxat", "fymoliyabot")).toBeNull()
  expect(taskText("/start@otherbot @fymoliyabot", "fymoliyabot")).toBeNull()
  expect(taskText("э хазлми бу?", "fymoliyabot")).toBeNull()
})

test("due time kept only as HH:MM with a date; shown in the confirmation", () => {
  const r = resolveTasks({ tasks: [
    { title: "Jamoa bilan video meet", assignee_username: "@Jahongir_Qahramonov", due_date: "2026-09-30", due_time: "14:00" },
    { title: "Soat noto'g'ri", due_date: "2026-09-30", due_time: "2 da" },
    { title: "Sanasiz soat", due_time: "09:00" },
  ] }, staff, events)
  expect(r.map((t) => t.due_time)).toEqual(["14:00", null, null])
  expect(confirmation([r[0]])).toContain("📅 30-sentyabr, 14:00")
})

test("vazifa turi: an Umumiy task gets a known section; unknown names dropped; event's own list wins", () => {
  const all = ["Marketing", "Resort", "Spikerlar"]
  const r = resolveTasks({ tasks: [
    { title: "Reels tayyorlash", section: "marketing" },
    { title: "Yangi narsa", section: "O'ylab topilgan" },
    { title: "Resort to'lovi", event: "Tog' safari 7.0 | Amirsoy", section: "Spikerlar" },
  ] }, staff, events, all)
  expect(r[0]).toMatchObject({ event: null, section: "Marketing" })
  expect(r[1].section).toBeNull()
  expect(r[2].section).toBeNull()   // the event has its own sections (Resort) — Spikerlar isn't one
  expect(confirmation([r[0]])).toContain("📌 Umumiy › Marketing")
})

const podcast = { id: "p1", name: "Podcast", start: null, end: null, sections: ["Montaj"], kind: "project" as const }

test("a project named in the message is found like an event (085)", () => {
  const r = resolveTasks({ tasks: [{ title: "Mehmonni chaqirish", event: "Podcast", section: "montaj" }] }, staff, [...events, podcast])
  expect(r[0].event).toMatchObject({ id: "p1", kind: "project" })
  expect(r[0].section).toBe("Montaj")
})

test("a group tied to a project files every task there, whatever the model guessed (085)", () => {
  const r = resolveTasks({ tasks: [{ title: "Resort narxi", event: "Tog' safari 7.0 | Amirsoy", section: "Montaj" }] }, staff, [...events, podcast], ["Resort"], podcast)
  expect(r[0].event?.id).toBe("p1")
  expect(r[0].section).toBe("Montaj")
  expect(confirmation(r)).toContain("📌 Podcast › Montaj")
})

test("a bare /task in reply to a message takes that message as the task; with text, the reply is context", () => {
  expect(taskInput("", "Montaj videoni ertagacha tayyorlash")).toEqual({ text: "Montaj videoni ertagacha tayyorlash", context: null })
  expect(taskInput("ertagacha", "Montaj video")).toEqual({ text: "ertagacha", context: "Montaj video" })
  expect(taskInput("", null)).toEqual({ text: "", context: null })
})

test("reports as the team writes them are recognised; promises, refusals and questions aren't", () => {
  for (const t of ["Vazifa yakunlandi", "bajardim", "Bajarildi ✅", "tayyor", "✅", "done", "Done", "Готово", "Bo'ldim", "bo‘lganman", "boldi", "Qiboganman😅",
    "qilib bo'ldim", "bo'ganman aka", "Бўлдим", "қилиб бўлганман", "сделал", "qilingan", "qildim"]) expect([t, isDoneReply(t)]).toEqual([t, true])
  for (const t of ["qachon bajariladi?", "ertaga qilaman", "rahmat", "", "bo'ldimi", "bo'ldimi?", "tayyor emas", "hali bo'lgani yo'q", "bo'lmadi", "bo'ladi", "Bo'pti",
    "Bolishi bn otaman", "bo'ldi, ertaga qilib qo'yaman", "bo'ldi qil", "tayyor bo'lsa aytaman", "qilyapman", "не готово"]) expect([t, isDoneReply(t)]).toEqual([t, false])
})

test("without a reply only a bare report counts", () => {
  for (const t of ["bo'ldim", "Bo'lganman", "men buni qilib bo'ldim", "qiboganman 😅"]) expect([t, isDoneAlone(t)]).toEqual([t, true])
  for (const t of ["5 ta bo'ldi", "rasm tayyor", "ovqat tayyor bo'ldi", "Man keldim"]) expect([t, isDoneAlone(t)]).toEqual([t, false])
})

test("'hozir qilaman' is noticed; a done report or another 'hozir' isn't", () => {
  for (const t of ["Hozir qilaman", "hoz qivoraman", "xozir", "Ҳозир қиламан"]) expect([t, isNowReply(t)]).toEqual([t, true])
  for (const t of ["hozir bo'ldi", "hozir bandman", "hozirmi?", "ertaga qilaman"]) expect([t, isNowReply(t)]).toEqual([t, false])
})

test("task ids come from the confirmation's undo buttons", () => {
  expect(taskIdsFrom({ inline_keyboard: [[{ text: "↩️", callback_data: "u:t1" }], [{ text: "Vazifalarni ochish", url: "https://x" }]] })).toEqual(["t1"])
  expect(taskIdsFrom(undefined)).toEqual([])
})

test("a task is found by its title in a reminder, the morning report and a confirmation — not inside another title", () => {
  expect(listsTask("🔴 Muddati o'tgan\n@Nuriddin_PM\nPlan-fakt 2-qism: dekabr · 22-dekabr 12:00 · 6 kun kechikdi", "Plan-fakt 2-qism: dekabr")).toBe(true)
  expect(listsTask("Bugun e'tibor (2)\n@x\n🔴 CRM shakllantirish · 9 kun kechikdi", "CRM shakllantirish")).toBe(true)
  expect(listsTask("Bugun e'tibor (2)\n@x\n🔴 CRM shakllantirish · 9 kun kechikdi", "CRM")).toBe(false)
  expect(listsTask("Bugun e'tibor (2)\n@x\n🔴 Yangi CRM · bugun", "CRM")).toBe(false)
  expect(listsTask("✅ 2 ta vazifa qo'shildi\n\n1. Banner\n👤 @x", "Banner")).toBe(true)
})

test("a voice or audio file is found on a message; text messages have none", () => {
  expect(voiceOf({ message_id: 1, date: 0, chat: { id: 1 }, voice: { file_id: "v1", duration: 12, mime_type: "audio/ogg" } })).toEqual({ file_id: "v1", duration: 12, mime: "audio/ogg" })
  expect(voiceOf({ message_id: 1, date: 0, chat: { id: 1 }, audio: { file_id: "a1", duration: 30 } })).toEqual({ file_id: "a1", duration: 30, mime: "audio/mpeg" })
  expect(voiceOf({ message_id: 1, date: 0, chat: { id: 1 }, text: "salom" })).toBeNull()
  expect(voiceOf(undefined)).toBeNull()
})

test("confirmation shows what the bot heard in a voice message", () => {
  const r = resolveTasks({ tasks: [{ title: "Mehmonni chaqirish" }] }, staff, events)
  expect(confirmation(r, "Podkast uchun mehmonni chaqirish <ertaga>")).toBe("🎙 <i>Podkast uchun mehmonni chaqirish &lt;ertaga&gt;</i>\n\n✅ <b>Vazifa qo'shildi</b>\nMehmonni chaqirish\n👤 mas'ul belgilanmagan · 📅 muddatsiz · 📌 Umumiy")
})
