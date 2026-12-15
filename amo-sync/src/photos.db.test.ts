// The short link on the throwaway stand (TEST_DATABASE_URL with 123).
import { afterAll, beforeAll, expect, test } from "bun:test"
import { testSql as sql } from "./mcp/testdb"
import { handlePhotoLink } from "./photos"

const run = sql ? test : test.skip
const E = crypto.randomUUID()
let code = ""
beforeAll(async () => {
  if (!sql) return
  await sql`insert into events (id, name, date) values (${E}, 'Foto <sinov> 777', now())`
  ;[{ code }] = await sql<{ code: string }[]>`select code from event_photos where event_id = ${E}`
})
afterAll(async () => { if (sql) await sql`delete from events where id = ${E}` })
const open = (c: string) => handlePhotoLink(new Request(`https://x/r/${c}`), sql!, c)

run("before the photos: a plain page (the name escaped); after: on to the photos, counted; unknown: 404", async () => {
  const wait = await open(code)
  expect(wait.status).toBe(200)
  const html = await wait.text()
  expect(html).toContain("Rasmlar tayyorlanmoqda"); expect(html).toContain("Foto &lt;sinov&gt; 777")
  await sql!`update event_photos set url = 'https://drive.google.com/x', url_at = now() where event_id = ${E}`
  const go = await open(code)
  expect([go.status, go.headers.get("location"), go.headers.get("cache-control")]).toEqual([302, "https://drive.google.com/x", "no-store"])
  expect((await sql!<{ opens: number }[]>`select opens from event_photos where event_id = ${E}`)[0]!.opens).toBe(1)
  expect((await open("yoq-bunday")).status).toBe(404)
  expect((await open("../etc")).status).toBe(404)
})
