import { expect, test } from "bun:test"
import { smsSettings } from "./triggers"

test("trigger SMS: dry run unless switched off; test phones normalised", () => {
  expect(smsSettings({})).toEqual({ dryRun: true, testPhones: [] })
  expect(smsSettings({ TRIGGER_SMS_DRY_RUN: "on" }).dryRun).toBe(true)
  expect(smsSettings({ TRIGGER_SMS_DRY_RUN: "OFF" }).dryRun).toBe(false)
  expect(smsSettings({ TRIGGER_SMS_DRY_RUN: "false" }).dryRun).toBe(false)
  expect(smsSettings({ TRIGGER_SMS_DRY_RUN: "off", TRIGGER_SMS_TEST_PHONES: "901112233, +998 90 111 22 44,abc,12345" }))
    .toEqual({ dryRun: false, testPhones: ["+998901112233", "+998901112244"] })
})
