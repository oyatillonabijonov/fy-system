// "Sinov SMS" on the throwaway stand (TEST_DATABASE_URL with 120): the approved text to a colleague's own phone.
import { afterAll, beforeAll, expect, test } from "bun:test"
import { staff, testSql as sql } from "./mcp/testdb"
import { sendTestSms } from "./triggers"

const run = sql ? test : test.skip
let seller = "", friend = "", outsider = "", tpl = "", blank = "", sums = ""
const live = { dryRun: false, testPhones: [] as string[] }
const dry = { dryRun: true, testPhones: [] as string[] }
const mine = () => sql!<{ phone: string; text: string; any_hour: boolean }[]>`
  select m.phone, m.text, c.any_hour from sms_messages m join sms_campaigns c on c.id = m.campaign_id where c.created_by = ${seller} order by m.id`

beforeAll(async () => {
  if (!sql) return
  seller = await staff(sql, { modules: ["sotuv-crmn"] })
  friend = await staff(sql, {})
  outsider = await staff(sql, {})
  await sql`update profiles set phone = '90 111 00 77' where id = ${friend}`
  ;[{ id: tpl }] = await sql<{ id: string }[]>`insert into sms_templates (title, text, pattern, status, kind) values ('x', 'bizniki', ${"Eskiz\nnusxasi"}, 'approved', 'reminder') returning id`
  ;[{ id: blank }] = await sql<{ id: string }[]>`insert into sms_templates (title, text, pattern, status, kind) values ('y', '{matn1}', '%w', 'approved', 'reminder') returning id`
  ;[{ id: sums }] = await sql<{ id: string }[]>`insert into sms_templates (title, text, pattern, status, kind) values ('z', '{ism}: {tolangan_summa} so''m', '%w: %w{1,10} so''m', 'approved', 'reminder') returning id`
})
afterAll(async () => {
  if (!sql) return
  await sql`delete from sms_campaigns where created_by = ${seller}`
  await sql`delete from sms_templates where id in (${tpl}, ${blank}, ${sums})`
})

run("dry run: nothing queued, says so; a test number or live mode queues Eskiz's text to the colleague", async () => {
  expect(await sendTestSms(sql!, seller, { template_id: tpl, staff_id: friend }, dry)).toEqual({ status: 200, body: { ok: true, dry: true, phone: "+998901110077", send_at: null } })
  expect(await mine()).toHaveLength(0)
  expect((await sendTestSms(sql!, seller, { template_id: tpl, staff_id: friend }, { dryRun: true, testPhones: ["+998901110077"] })).body).toMatchObject({ ok: true, dry: false })
  expect((await sendTestSms(sql!, seller, { template_id: tpl, staff_id: friend }, live)).status).toBe(200)
  expect([...(await mine())]).toEqual([1, 2].map(() => ({ phone: "+998901110077", text: "Eskiz\nnusxasi", any_hour: true })))
})

run("a text with the client's data goes filled, like the form's sample", async () => {
  expect((await sendTestSms(sql!, seller, { template_id: sums, staff_id: friend }, live)).status).toBe(200)
  expect((await mine()).at(-1)!.text).toBe("Ali: 5 000 000 so'm")
})

run("refused: no Sotuv module, a text with blanks, a colleague without a phone", async () => {
  expect((await sendTestSms(sql!, outsider, { template_id: tpl, staff_id: friend }, live)).status).toBe(403)
  expect((await sendTestSms(sql!, seller, { template_id: blank, staff_id: friend }, live)).body).toEqual({ error: "Shablon yaroqsiz" })
  expect((await sendTestSms(sql!, seller, { template_id: tpl, staff_id: seller }, live)).body).toEqual({ error: "Xodimning telefon raqami yo'q" })
})

run("bad input is a plain 400; more than 5 test SMS an hour are refused", async () => {
  expect((await sendTestSms(sql!, seller, { template_id: "x", staff_id: friend }, live)).status).toBe(400)
  expect((await sendTestSms(sql!, seller, null as never, live)).status).toBe(400)
  const sent = (await mine()).length   // from the tests above
  for (let i = sent; i < 5; i++) expect((await sendTestSms(sql!, seller, { template_id: tpl, staff_id: friend }, live)).status).toBe(200)
  expect(await sendTestSms(sql!, seller, { template_id: tpl, staff_id: friend }, live)).toEqual({ status: 429, body: { error: "Soatiga ko'pi bilan 5 ta sinov SMS" } })
})
