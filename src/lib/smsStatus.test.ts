import { expect, test } from "bun:test"
import { SMS_STATUS } from "./supabase/queries/sms"

// sms_messages_status_check (119): every status the database can hold has a label, or the feed/history crash on it
test("every SMS status the database allows has a label", () => {
  for (const s of ["queued", "sent", "delivered", "failed", "cancelled", "check"]) expect(SMS_STATUS[s as keyof typeof SMS_STATUS]).toBeDefined()
})
