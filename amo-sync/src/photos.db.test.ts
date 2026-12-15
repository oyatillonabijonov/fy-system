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

run("before the photos: a plain page (no event name: it may not be announced); after: on to the photos, counted; unknown: 404", async () => {
  const wait = await open(code)
  expect(wait.status).toBe(200)
  const html = await wait.text()
  expect(html).toContain("Rasmlar tayyorlanmoqda"); expect(html).not.toContain("777")
  await sql!`update event_photos set url = 'https://disk.yandex.ru/d/Фото', url_at = now() where event_id = ${E}`
  const go = await open(code)
  expect([go.status, go.headers.get("location"), go.headers.get("cache-control")]).toEqual([302, "https://disk.yandex.ru/d/%D0%A4%D0%BE%D1%82%D0%BE", "no-store"])
  expect((await sql!<{ opens: number }[]>`select opens from event_photos where event_id = ${E}`)[0]!.opens).toBe(1)
  await handlePhotoLink(new Request(`https://x/r/${code}`, { method: "HEAD" }), sql!, code)   // a probe isn't a visit
  expect((await sql!<{ opens: number }[]>`select opens from event_photos where event_id = ${E}`)[0]!.opens).toBe(1)
  const down = await handlePhotoLink(new Request("https://x/r/ab"), (() => { throw new Error("db down") }) as never, "ab")
  expect(down.status).toBe(503)
  expect(await down.text()).not.toContain("db down")
  expect((await open("yoq-bunday")).status).toBe(404)
  expect((await open("../etc")).status).toBe(404)
})
