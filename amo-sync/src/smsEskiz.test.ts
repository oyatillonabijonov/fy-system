import { afterEach, expect, test } from "bun:test"
import { eskiz, EskizUnsure } from "./sms"

const real = globalThis.fetch
afterEach(() => { globalThis.fetch = real })
function answer(status: number, body: unknown) {
  globalThis.fetch = (async (url: string | URL | Request) =>
    String(url).endsWith("/auth/login") ? Response.json({ data: { token: "t" } }) : Response.json(body, { status })) as unknown as typeof fetch
}

test("a 5xx from Eskiz (a proxy timeout) may have sent it: unsure", async () => {
  answer(504, { message: "Gateway Timeout" })
  expect(eskiz("message/sms/send", new FormData())).rejects.toBeInstanceOf(EskizUnsure)
})

test("a 4xx is Eskiz saying no: a plain error, retried as before", async () => {
  answer(400, { message: "bad phone" })
  const e = await eskiz("message/sms/send", new FormData()).catch((x: unknown) => x)
  expect(e).toBeInstanceOf(Error)
  expect(e).not.toBeInstanceOf(EskizUnsure)
})
