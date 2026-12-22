// Eskiz's template list → sms_templates, on the throwaway stand (TEST_DATABASE_URL). Eskiz is a stub.
import { afterAll, beforeAll, expect, test } from "bun:test"
import { testSql as sql } from "./mcp/testdb"
import { syncTemplates } from "./sms"

const run = sql ? test : test.skip
const real = globalThis.fetch
const ASKED = "Menejerimiz Zuhra tez orada qo'ng'iroq qiladi", HOLE = "Menejerimiz %w tez orada qo'ng'iroq qiladi"
const list = [
  { id: 990001, status: "service", template: HOLE, original_text: ASKED },                                             // made on my.eskiz.uz
  { id: 990002, status: "service", template: "Suratlar: %w", original_text: "Suratlar: api.fikryetakchilari.uz/r/bn12" },   // written in the platform, still waiting here
  { id: 990003, status: "service", template: "Salom %w! %w{1,3} kuni", original_text: "Salom %w! %w{1,10} kuni" },     // our own blanks, narrowed by the moderator
  { id: 990004, status: "service", template: HOLE.replace("tez orada", "ertaga"), original_text: ASKED },               // the wording was changed: only Eskiz's goes
]
const rows = () => sql!<{ eskiz_id: number; text: string; pattern: string; status: string; usable: boolean }[]>`
  select eskiz_id, text, pattern, status, crm_sms_usable(text, pattern) as usable from sms_templates where eskiz_id between 990000 and 990099 order by eskiz_id`

beforeAll(async () => {
  if (!sql) return
  globalThis.fetch = (async (url: string | URL | Request) =>
    Response.json(String(url).endsWith("/auth/login") ? { data: { token: "t" } } : { result: list })) as unknown as typeof fetch
  await sql`insert into sms_templates (title, text, pattern, status, submitted_at) values
    ('p', ${list[1]!.original_text}, ${list[1]!.original_text}, 'moderation', now()), ('b', 'Salom {ism}! {sana} kuni', 'Salom %w! %w{1,10} kuni', 'moderation', now())`
})
afterAll(async () => {
  globalThis.fetch = real
  if (!sql) return
  await sql`delete from sms_templates where eskiz_id between 990000 and 990099 or title in ('p', 'b')`
  await sql`delete from sms_eskiz_retired where eskiz_id between 990000 and 990099`   // a deleted template is never imported again
})

run("the text we asked for is kept word for word, stays approved through later syncs, and a trigger may send it", async () => {
  for (let i = 0; i < 2; i++) {
    await syncTemplates(sql!)
    expect([...(await rows())]).toEqual([
      { eskiz_id: 990001, text: ASKED, pattern: ASKED, status: "approved", usable: true },
      { eskiz_id: 990002, text: list[1]!.original_text, pattern: list[1]!.original_text, status: "approved", usable: true },
      { eskiz_id: 990003, text: "Salom {ism}! {sana} kuni", pattern: "Salom %w! %w{1,3} kuni", status: "approved", usable: false },   // {sana} isn't a trigger's blank
      { eskiz_id: 990004, text: "Menejerimiz {matn1} ertaga qo'ng'iroq qiladi", pattern: list[3]!.template, status: "approved", usable: false },
    ])
  }
  expect(await sql!`select 1 from sms_templates where title in ('p', 'b')`).toHaveLength(2)   // linked, not doubled
})

run("a row an earlier sync spoilt: once its text is put back, the sync leaves it alone", async () => {
  await sql!`update sms_templates set text = 'Menejerimiz {matn1} tez orada qo''ng''iroq qiladi', pattern = ${HOLE} where eskiz_id = 990001`
  await syncTemplates(sql!)
  expect((await rows())[0]).toMatchObject({ pattern: HOLE, usable: false })   // someone's blank isn't filled behind their back
  await sql!`update sms_templates set text = ${ASKED}, pattern = ${ASKED} where eskiz_id = 990001`
  await syncTemplates(sql!)
  expect((await rows())[0]).toEqual({ eskiz_id: 990001, text: ASKED, pattern: ASKED, status: "approved", usable: true })
})
