import type { SupabaseClient } from "@supabase/supabase-js"
import { supabase } from "../client"

// ponytail: untyped client until `bun run gen:types` picks up migration 123
const db = supabase as unknown as SupabaseClient
const API = (import.meta.env.VITE_SUPABASE_URL as string | undefined ?? "").replace(/\/$/, "")
/** The address clients get by SMS; the gateway hands /r/ to amo-sync */
export const photosLink = (code: string) => `${API}/r/${code}`

export interface PhotosStatus {
  code: string; url: string | null; opens: number; locked: boolean; recipients: number
  trigger: { pipeline_id: string; on: boolean; days: number; at: string } | null
  state: "held" | "expired" | null   // the SMS waits for the link (or the right text) / was dropped after day 14
  sent: number; waiting: number; failed: { reason: string; n: number }[]
}
export async function getPhotosStatus(eventId: string): Promise<PhotosStatus | null> {
  const { data, error } = await db.rpc("event_photos_status", { p_event: eventId })
  if (error) throw error
  return data as PhotosStatus | null
}
export async function savePhotos(v: { eventId: string; code: string; url: string }): Promise<void> {
  const { error } = await db.rpc("set_event_photos", { p_event: v.eventId, p_code: v.code, p_url: v.url })
  if (error) throw error
}
/** Does the address open to someone who isn't signed in? (amo-sync opens it from outside) */
export async function checkPhotosUrl(url: string): Promise<{ ok: boolean; detail?: string }> {
  const { data: { session } } = await supabase.auth.getSession()
  const res = await fetch(`${API}/hooks/photos/check`, {
    method: "POST", headers: { Authorization: `Bearer ${session?.access_token ?? ""}`, "Content-Type": "application/json" }, body: JSON.stringify({ url }),
  })
  const j = (await res.json().catch(() => ({}))) as { ok?: boolean; detail?: string; error?: string }
  if (!res.ok) throw new Error(j.error ?? `HTTP ${res.status}`)
  return { ok: !!j.ok, detail: j.detail }
}
