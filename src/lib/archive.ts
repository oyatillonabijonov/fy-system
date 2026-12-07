type Dated = { date: string | null; end_date: string | null; is_active?: boolean | null }

/** An event goes to the archive by hand (is_active = false) or by itself once its last day is over */
export const eventArchived = (e: Dated, today: string) =>
  e.is_active === false || (!!e.date && (e.end_date ?? e.date).slice(0, 10) < today)
