import { expect, test } from "bun:test"
import { checkLink, isPrivateIp, judge } from "./photos"

test("addresses inside our network are never opened", () => {
  for (const ip of ["127.0.0.1", "10.0.3.4", "172.18.0.5", "192.168.1.1", "169.254.169.254", "100.64.0.1", "0.0.0.0", "::1", "fd00::1", "fe80::1", "::ffff:10.0.0.1", "224.0.0.1", "2002:7f00:1::", "2001:0:7f00:1::", "64:ff9b::7f00:1"]) expect(isPrivateIp(ip)).toBe(true)
  for (const ip of ["8.8.8.8", "172.32.0.1", "142.250.1.1", "2a00:1450::1"]) expect(isPrivateIp(ip)).toBe(false)
})

test("a login page or a refusal is not an open link", () => {
  expect(judge("https://drive.google.com/drive/folders/x", 200)).toEqual({ ok: true })
  expect(judge("https://accounts.google.com/v3/signin/identifier?x", 200)).toMatchObject({ ok: false, reason: "login" })
  expect(judge("https://site.uz/login", 200)).toMatchObject({ ok: false, reason: "login" })
  expect(judge("https://site.uz/x", 403)).toMatchObject({ ok: false, reason: "login" })
  expect(judge("https://t.me/c/123/4", 200)).toMatchObject({ ok: false, reason: "login" })   // a closed channel
  expect(judge("https://site.uz/x", 404)).toMatchObject({ ok: false, reason: "http" })
})

const pub = async () => ["93.184.216.34"]
const answers = (map: Record<string, Response>) => (async (u: string | URL | Request) => map[String(u)] ?? new Response("", { status: 404 })) as unknown as typeof fetch
const to = (l: string) => new Response(null, { status: 302, headers: { location: l } })

test("redirects are followed, and each hop's address is checked", async () => {
  expect(await checkLink("https://a.uz/x", answers({ "https://a.uz/x": to("/y"), "https://a.uz/y": new Response("ok") }), pub)).toEqual({ ok: true })
  expect(await checkLink("https://a.uz/x", answers({ "https://a.uz/x": to("https://accounts.google.com/signin") , "https://accounts.google.com/signin": new Response("ok") }), pub)).toMatchObject({ ok: false, reason: "login" })
  const inside = async (h: string) => (h === "a.uz" ? ["93.184.216.34"] : ["172.18.0.2"])
  let opened = 0
  const spy = (async (u: string | URL | Request) => { opened++; return String(u) === "https://a.uz/x" ? to("http://supabase-db-1:5432/") : new Response("secret") }) as unknown as typeof fetch
  expect(await checkLink("https://a.uz/x", spy, inside)).toMatchObject({ ok: false, reason: "address" })
  expect(opened).toBe(1)
})

test("not a web address, and an endless redirect", async () => {
  expect(await checkLink("ftp://a.uz", answers({}), pub)).toMatchObject({ ok: false, reason: "address" })
  expect(await checkLink("https://a.uz:5432/", answers({}), pub)).toMatchObject({ ok: false, reason: "address" })
  expect(await checkLink("salom", answers({}), pub)).toMatchObject({ ok: false, reason: "address" })
  expect(await checkLink("https://u:p@a.uz/", answers({}), pub)).toMatchObject({ ok: false, reason: "address" })
  expect(await checkLink("https://a.uz/x", answers({ "https://a.uz/x": to("https://a.uz/x") }), pub)).toMatchObject({ ok: false, reason: "http" })
})
