// The bot's jokes about tasks (2026-12-28; the main lines are the owner's picks). About one message in three carries
// one, so they don't wear out: under an overdue reminder and under "Bajarildi deb belgilandi". Always: the answer to
// "hozir qilaman", the fifth task closed in a day, and Friday evening's hero and turtle.
// Lines are fixed text on purpose — they go to a group about real people. Names come in escaped / as mentions.

const hash = (s: string) => [...s].reduce((h, c) => (Math.imul(h, 31) + c.codePointAt(0)!) >>> 0, 7)
/** One in three, the same answer for the same day and task */
export const sometimes = (day: string, seed: string): boolean => hash(`${seed}|${day}`) % 3 === 0
/** A different line each day for the same task */
const pick = <T>(list: T[], day: string, seed: string): T =>
  list[(Math.floor(Date.parse(`${day}T00:00:00Z`) / 86_400_000) + hash(seed)) % list.length]!

const LATE = [
  "Task sizni so'rayapti. Sog'inibdi 🥲",
  "Vazifa choy ichib o'tiribdi, sizni kutyapti ☕️",
  "Vazifa o'zi bajarilib qolmas ekan, tekshirib ko'rdim 🔍",
]
const SILENT = [   // a week and more
  "Tirikmisiz? Bitta plyus tashlab qo'ying.",
  "Bu vazifa tez orada maktabga boradi, sumka tayyorlab qo'yaylik 🎒",
  "Arxeologlar bu vazifaga qiziqib qolishdi 🏺",
]
const HOJIMUQON = "Shuncha vaqt o'tib ketdi... Hojimuqon ham bizdan tez ishlaydi 🐢"
/** Under an overdue reminder; late = days, people = who is on the task (Hojimuqon isn't compared with himself) */
export function lateJoke(late: number, day: string, seed: string, people: (string | null)[] = []): string | null {
  if (!sometimes(day, seed)) return null
  if (late < 7) return pick(LATE, day, seed)
  return pick(people.some((p) => p?.includes("Hojimuqon")) ? SILENT : [...SILENT, HOJIMUQON], day, seed)
}

const YOGE = "Yoooooggeeeeee"
/** Under a closed task. early: before its deadline, false: after it, null: it had none */
export function doneJoke(name: string, early: boolean | null, day: string, seed: string): string | null {
  if (!sometimes(day, seed)) return null
  const lines = early === null ? [YOGE, "Bitta kamaydi, kayfiyat bitta ko'paydi 🎉"]
    : early ? [`Muddatidan oldin-a? Kim bu, ${name}ni qayerga yashirdingiz?`, YOGE]
    : ["Bo'ldimi? Men bu taskka tug'ilgan kun qilmoqchi edim 🎂", YOGE, "Nihoyat! Eslatma yozishdan men ham dam olaman 😌"]
  return pick(lines, day, seed)
}

export const NOW_JOKE = "Hozir — bu Hojimuqonni hozirimi yoki rostdan hozirmi?"
export const FIVE_JOKE = "Sekinroq, boshqalar yomon ko'rinib qolyapti 😄"

/** Friday evening: who closed the most this week, and whose tasks are the most overdue. Null when neither exists. */
export function buildWeek(hero: { name: string; done: number } | null, turtle: { name: string; overdue: number } | null): string | null {
  const parts = [
    hero && `🏆 Hafta qahramoni: ${hero.name}, 7 kunda ${hero.done} ta vazifa yopdi. Qarsaklar 👏`,
    turtle && `🐢 Hafta toshbaqasi: ${turtle.name}, ${turtle.overdue} ta vazifa hali yo'lda. Toshbaqa ham marraga yetgan, sizga ishonamiz!`,
  ].filter(Boolean)
  return parts.length ? ["😄 <b>Hafta yakuni</b>", ...parts].join("\n\n") : null
}
