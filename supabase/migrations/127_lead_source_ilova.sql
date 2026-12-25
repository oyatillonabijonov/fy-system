-- 127: applications from the FY members' app get their own lead source. The app posts to the site's address
-- (/hooks/lead/sayt) with source=ilova; amo-sync then opens the bitim under this row. Without ?voronka= it
-- falls to the voronka the site's leads fall to.
INSERT INTO public.crm_lead_sources (id, label, pipeline_id, enabled)
VALUES ('ilova', 'Ilova', (SELECT pipeline_id FROM public.crm_lead_sources WHERE id = 'sayt'), true)
ON CONFLICT (id) DO NOTHING;
