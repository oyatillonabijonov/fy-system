-- A voronka put away by hand (2026-12-07: past events' voronkalar crowded the tab strip so a new one didn't fit).
-- Archived = this flag, or its event (crm_pipelines.event_id) is over or switched off (events.is_active = false).
-- The web works that out; leads still land in an archived voronka, it only leaves the tabs for an "Arxiv" list.
ALTER TABLE public.crm_pipelines ADD COLUMN IF NOT EXISTS archived boolean NOT NULL DEFAULT false;
