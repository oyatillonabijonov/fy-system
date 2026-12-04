// CRM lead & voronka write tools for the connector (`sotuv-crmn`). Fixed statements with bound parameters only, through `tx`.
import * as z from "zod"
import type { UserSql } from "./db"
import { tool, ToolError, uuid } from "./def"
import type { ToolDef } from "./def"

interface CopyResult {
  status: "created" | "skipped"
  source_lead_id?: string
  lead_id: string
  client_id?: string
  client_name?: string | null
  existing_lead_id?: string
  responsible_user_id?: string | null
  reason?: string
}

const isPg = (e: unknown): e is Error & { code?: string } => e instanceof Error && e.name === "PostgresError"

export const LEAD_TOOLS: ToolDef[] = [
  tool({
    name: "copy_leads",
    title: "Copy leads to a voronka",
    module: "sotuv-crmn",
    write: true,
    input: {
      lead_ids: z.array(uuid).min(1).max(200),
      to_pipeline_id: uuid,
      to_stage_id: uuid.optional(),
      assignee_id: uuid.optional(),
      note: z.string().trim().min(1).max(2000).optional(),
    },
    description: "Copies existing bitimlar (deals) into another voronka without changing or moving the originals (stage, price and feed on each source bitim stay untouched). For each lead, opens a new bitim in to_pipeline_id for the same client (name, form answers, source, UTM/attribution, lead_score and qualified — price starts at 0, capi is omitted). Skips a lead if that client already has an open bitim in to_pipeline_id (no duplicates), if the source lead is missing, or if it has no client. to_stage_id defaults to the target voronka's first open stage (closed stages are refused). assignee_id defaults to each source bitim's owner (ids: reference → staff). note, if given, is added as the first Izoh on every created bitim. Returns { created, skipped }.",
    run: async (tx: UserSql, a) => {
      const [pipe] = await tx<{ id: string }[]>`select id from public.crm_pipelines where id = ${a.to_pipeline_id}`
      if (!pipe) throw new ToolError("Voronka topilmadi")

      let targetStageId: string
      if (a.to_stage_id !== undefined) {
        const [st] = await tx<{ id: string; is_won: boolean; is_lost: boolean }[]>`
          select id, is_won, is_lost from public.crm_stages
          where id = ${a.to_stage_id} and pipeline_id = ${a.to_pipeline_id}`
        if (!st) throw new ToolError("Bosqich bu voronkaga tegishli emas")
        if (st.is_won || st.is_lost) throw new ToolError("Faqat ochiq bosqichga nusxalash mumkin")
        targetStageId = st.id
      } else {
        const [st] = await tx<{ id: string }[]>`
          select id from public.crm_stages
          where pipeline_id = ${a.to_pipeline_id} and not is_won and not is_lost
          order by sort_order, created_at limit 1`
        if (!st) throw new ToolError("Voronkada ochiq bosqich yo'q")
        targetStageId = st.id
      }

      if (a.assignee_id !== undefined) {
        const [sp] = await tx`select 1 from public.profiles where id = ${a.assignee_id} and is_active is distinct from false`
        if (!sp) throw new ToolError("Xodim topilmadi (assignee_id)")
      }

      // Deduplicate repeated IDs in input while keeping input order in created / skipped
      const seen = new Set<string>()
      const uniqueIds: string[] = []
      for (const id of a.lead_ids) {
        if (!seen.has(id)) { seen.add(id); uniqueIds.push(id) }
      }

      let rows: { id: string; r: CopyResult }[]
      try {
        rows = await tx<{ id: string; r: CopyResult }[]>`
          select u.id, public.copy_crm_lead(
            u.id,
            ${a.to_pipeline_id}::uuid,
            ${targetStageId}::uuid,
            ${a.assignee_id ?? null}::uuid,
            ${a.note ?? null}::text
          ) as r
          from unnest(${tx.array(uniqueIds)}::uuid[]) with ordinality as u(id, ord)
          order by u.ord`
      } catch (e) {
        if (isPg(e)) throw new ToolError(e.message)
        throw e
      }

      const byId = new Map(rows.map((x) => [x.id, x.r]))
      const emitted = new Set<string>()
      const created: Omit<CopyResult, "status">[] = []
      const skipped: Omit<CopyResult, "status">[] = []
      for (const id of a.lead_ids) {
        if (emitted.has(id)) {
          skipped.push({ lead_id: id, reason: "Takroriy lead_id" })
          continue
        }
        emitted.add(id)
        const { status, ...rest } = byId.get(id)!
        if (status === "created") created.push(rest)
        else skipped.push(rest)
      }

      return {
        to_pipeline_id: a.to_pipeline_id,
        to_stage_id: targetStageId,
        created_count: created.length,
        skipped_count: skipped.length,
        created,
        skipped,
      }
    },
  }),

  tool({
    name: "set_pipeline_default_assignee",
    title: "Set a voronka's default assignee",
    module: "sotuv-crmn",
    write: true,
    adminOnly: true,
    input: { pipeline_id: uuid, staff_id: uuid.nullable() },
    description: "Admins only. Sets the default assignee (Standart mas'ul) for a sales voronka, or clears it with staff_id: null. New incoming leads (site, forms, calls, Telegram) in that voronka are assigned to this active staff member unless \"Sotuvchilarga navbat bilan\" (auto_assign) picks a ticked seller first. The ids come from the reference tool (pipelines, staff).",
    run: async (tx: UserSql, a) => {
      const [p] = await tx`select 1 from public.crm_pipelines where id = ${a.pipeline_id}`
      if (!p) throw new ToolError("Voronka topilmadi")

      let staff: { id: string; name: string } | null = null
      if (a.staff_id !== null) {
        const [u] = await tx<{ id: string; name: string }[]>`
          select id, full_name as name from public.profiles
          where id = ${a.staff_id} and is_active is distinct from false`
        if (!u) throw new ToolError("Xodim topilmadi yoki nofaol")
        staff = u
      }

      const [row] = await tx<{ id: string; name: string; auto_assign: boolean }[]>`
        update public.crm_pipelines set default_assignee_id = ${a.staff_id}::uuid
        where id = ${a.pipeline_id}
        returning id, name, auto_assign`
      if (!row) throw new ToolError("Voronka topilmadi")

      return {
        pipeline: { id: row.id, name: row.name, auto_assign: row.auto_assign },
        default_assignee: staff,
      }
    },
  }),
]
