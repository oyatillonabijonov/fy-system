import { createClient } from "@supabase/supabase-js"
import type { Database } from "./types"

const supabaseUrl = import.meta.env.VITE_SUPABASE_URL as string
const supabaseAnonKey = import.meta.env.VITE_SUPABASE_ANON_KEY as string

// A request on a connection that died in the laptop's sleep gets no answer and no error: the page span for good (2026-12-25).
// Sign-in requests and reads give up, so the app says "no connection" and asks again; a write is never cut, it may have been saved.
const LIMIT = { auth: 8_000, read: 25_000 }
const limitedFetch: typeof fetch = (input, init) => {
  const url = input instanceof Request ? input.url : String(input)
  const ms = url.includes("/auth/v1/") ? LIMIT.auth : url.includes("/rest/v1/") && (init?.method ?? "GET") === "GET" ? LIMIT.read : 0
  return fetch(input, ms && !init?.signal ? { ...init, signal: AbortSignal.timeout(ms) } : init)
}

export const supabase = createClient<Database>(supabaseUrl, supabaseAnonKey, { global: { fetch: limitedFetch } })
