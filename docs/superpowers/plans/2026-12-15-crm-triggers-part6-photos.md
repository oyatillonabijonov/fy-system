# CRM triggers — Part 6: event photos link — Implementation Plan

> REQUIRED SUB-SKILL: superpowers:executing-plans. Spec: owner's §7.1; design "Event photos", call 3.

## Decisions
- Table `event_photos (event_id PK, code UNIQUE, url, url_at, opens, warned_at)` — not columns on `events`: an UPDATE there would wake the FY app push, the activity log and `updated_at`. A row per event (backfilled; new events by trigger), code = initials + first number (`bn13`, `-2` when taken). `set_event_photos` (module `tadbirlar`); the code locks once an SMS with it exists.
- A photo trigger = `event_after` + participants + SMS with `event_cfg.photos = true` (preset "Tadbir suratlari": 4 days, 11:00, Muhim). It can't be switched on unless the chosen text holds this event's `/r/<code>` (DB guard; re-checked when sending).
- `crm_photos_scan()` (worker tick): daily slots at the trigger's time from day N to day 14 after the LAST day; the link must be there before the slot. Empty at day 2 → one task "Rasmlar havolasini qo'ying" for the event's responsible person; empty at the first slot → one message to them and the admins, and a "kutilmoqda" line in the history; nothing by day 14 → cancelled line.
- `GET /r/<code>` → amo-sync: 302 to the photos (counted), "Rasmlar tayyorlanmoqda" while empty. `POST /hooks/photos/check` opens the link as a stranger: public hosts only (no request to private addresses, each redirect re-checked), login pages recognised.
- Web: "Suratlar" block on the event page; photo checkbox + preset in the trigger form.
