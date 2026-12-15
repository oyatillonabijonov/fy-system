import { useState } from "react"
import { Routes, Route, Navigate, Outlet, useLocation, useNavigate, useParams } from "react-router-dom"
import { Sidebar } from "./components/layout/Sidebar"
import { MobileNav } from "./components/layout/MobileNav"
import { Dashboard } from "./components/pages/Dashboard"
import { HomeDashboard } from "./components/pages/HomeDashboard"
import { Mijozlar } from "./components/pages/Mijozlar"
import { EventsBoshqaruv } from "./components/pages/EventsBoshqaruv"
import { EventsMoliya } from "./components/pages/EventsMoliya"
import { Sozlamalar } from "./components/pages/Sozlamalar"
import { Hodimlar } from "./components/pages/Hodimlar"
import { HodimDetail } from "./components/pages/HodimDetail"
import { Faollik } from "./components/pages/Faollik"
import { Vazifalar } from "./components/pages/Vazifalar"
import { Sotuv } from "./components/pages/Sotuv"
import { PhoneProvider, usePhone } from "./context/PhoneContext"
import { PhoneWidget } from "./components/sotuv/PhoneWidget"
import { DialSheet } from "./components/sotuv/DialPad"
import { SalesReminders } from "./components/sotuv/SalesReminders"
import { LiveSync } from "./components/layout/LiveSync"
import { useFreshBuild } from "./hooks/useFreshBuild"
import { SotuvLead } from "./components/pages/SotuvLead"
import { SotuvCalls } from "./components/pages/SotuvCalls"
import { SotuvTelegram } from "./components/pages/SotuvTelegram"
import { SotuvTriggerlar } from "./components/pages/SotuvTriggerlar"
import { Bugun } from "./components/pages/Bugun"
import { isSeller } from "./lib/supabase/queries/auth"
import { Integratsiyalar } from "./components/pages/Integratsiyalar"
import { Sms } from "./components/pages/Sms"
import { Ilova } from "./components/pages/Ilova"
import { Login } from "./components/pages/Login"
import { Anketa } from "./components/pages/Anketa"
import { ProtectedRoute } from "./components/auth/ProtectedRoute"
import { ThemeProvider } from "./context/ThemeContext"
import { motion, AnimatePresence } from "framer-motion"
import {
  Warning,
  Phone,
} from "@phosphor-icons/react"
import { useAuth } from "./context/AuthContext"
import { useMedia } from "./hooks/useMedia"
import { useMainScroll } from "./hooks/useMainScroll"


interface PageMeta {
  title: string
  desc: string
  /** Phone/tablet header: the tab bar's word for the page */
  short?: string
}

const PAGE_META: Record<string, PageMeta> = {
  '/dashboard':     { title: 'Dashboard',       desc: "Tizimdagi barcha asosiy ko'rsatkichlar va statistika.", short: 'Bosh sahifa' },
  '/mijozlar':      { title: 'Mijozlar',        desc: "Barcha mijozlar bazasi va ular bilan ishlash bo'limi." },
  '/sotuv':         { title: "Sotuv bo'limi",   desc: "Voronkalar, bitimlar va sotuv vazifalari.", short: 'Sotuv' },
  '/bugun':         { title: 'Bugun',           desc: "Qayta qo'ng'iroq, bugungi vazifalar va yangi bitimlar." },
  '/sotuv/qongiroqlar': { title: "Qo'ng'iroqlar", desc: "Kiruvchi va chiquvchi qo'ng'iroqlar — qayta qo'ng'iroq, yozuv, bitim." },
  '/sotuv/triggerlar': { title: 'Triggerlar', desc: "Bitim bosqichga o'tganda ERP o'zi bajaradigan ishlar: SMS, vazifa, bosqich, mas'ul.", short: 'Triggerlar' },
  '/sotuv/telegram': { title: 'Telegram', desc: "Kompaniya Telegram akkauntidagi barcha suhbatlar.", short: 'Telegram' },
  '/sms':           { title: 'SMS',             desc: "Mijozlarga reklama va eslatma SMS'lari — matn, tanlash, yuborish." },
  '/vazifalar':     { title: 'Vazifalar',       desc: "Jamoa vazifalari: tadbirlar bo'yicha va shaxsiy." },
  '/tadbirlar/boshqaruv': { title: 'Tadbirlar — Boshqaruv', desc: "Tadbirlar, ishtirokchilar va booklet.", short: 'Tadbirlar' },
  '/tadbirlar/moliya':    { title: 'Tadbirlar — Moliya',    desc: "To'lovlar, qarzdorlik va keshbek.", short: 'Moliya' },
  '/ilova':         { title: 'Ilova',           desc: "FY ilovasi: tadbirlarni chiqarish, yozilganlar va e'lonlar." },
  '/hodimlar':      { title: 'Hodimlar',        desc: "Tizim foydalanuvchilari va ularning ruxsatnomalari." },
  '/faollik':       { title: 'Faollik tarixi',  desc: "Tizimda kim nima qilgan — to'liq audit jurnali.", short: 'Faollik' },
  '/sozlamalar':    { title: 'Sozlamalar',      desc: "Tizim sozlamalari va shaxsiy ma'lumotlarni tahrirlash.", short: 'Profilim' },
  '/sozlamalar/integratsiyalar': { title: 'Integratsiyalar', desc: "Tashqi xizmatlar: Telegram, telefoniya, lid manbalari va anketa." },
}

function pageMetaFor(pathname: string): PageMeta {
  if (/^\/hodimlar\/[^/]+/.test(pathname)) {
    return { title: 'Xodim tafsilotlari', desc: "Profil, statistika va ruxsatnomalar.", short: 'Hodim' }
  }
  if (pathname.startsWith('/sotuv/bitim/')) return { title: 'Bitim', desc: "Mijoz, bosqich, vazifalar va lenta." }
  return PAGE_META[pathname] ?? { title: '', desc: '' }
}

// ─── Route adapters that turn callback-based pages into router-aware ones ──

// ─── Shell layout (sidebar + header + outlet) ───────────────────────────

/** AmoCRM analytics for the `dashboard` module; everyone else gets the general home page */
function DashboardRoute() {
  const { user, hasAccess } = useAuth()
  const phone = useMedia("(width < 64rem)")
  // A seller's phone opens on their day (the app's start page is /dashboard)
  if (phone && isSeller(user) && hasAccess("sotuv-crmn")) return <Navigate to="/bugun" replace />
  return hasAccess("dashboard") ? <Dashboard /> : <HomeDashboard />
}

/** Links from before "Sdelka" became "Bitim" */
function OldDealLink() {
  const { id } = useParams()
  return <Navigate to={`/sotuv/bitim/${id}`} replace />
}

/** Header chip: the browser phone's line (only for staff with an internal number) */
function PhoneStatus() {
  const { status, ext, call } = usePhone()
  const [dialing, setDialing] = useState(false)
  if (status === "off" || !ext) return null
  const [dot, text] = status === "ready" ? ["bg-success", "Tayyor"] : status === "connecting" ? ["bg-warning", "Ulanmoqda"] : ["bg-danger", "Aloqa yo'q"]
  return (
    <>
      <button type="button" disabled={status !== "ready" || !!call} onClick={() => setDialing(true)} aria-label="Raqam terish" title={`Telefon: ichki raqam ${ext} · ${text}${status === "ready" ? " · Raqam terish" : ""}`}
        className="inline-flex items-center gap-2 h-control-md px-3 rounded-full bg-surface-sunken max-lg:bg-card text-sm text-ink-muted tabular-nums enabled:hover:bg-surface-sunken-hover transition-colors">
        <Phone size={16} className="text-ink" /><span className="max-sm:hidden">{ext}</span><span className={`size-2 rounded-full ${dot}`} />
      </button>
      <DialSheet open={dialing} onClose={() => setDialing(false)} />
    </>
  )
}

function AppShell() {
  const location = useLocation()
  const navigate = useNavigate()
  const { user, hasAccess } = useAuth()
  const meta = pageMetaFor(location.pathname)
  const desktop = useMedia("(min-width: 1024px)")   // below lg the sidebar gives way to the bottom tab bar
  const atTop = useMainScroll() === "top"            // phone header: the hairline shows only once the page scrolls



  return (
    <PhoneProvider>
    <div className="app-ground h-dvh text-ink flex overflow-hidden bg-page">
      {desktop ? <Sidebar /> : <MobileNav />}

      {/* Main content panel — a card inset on the page ground, joined to the sidebar by the shared background */}
      <div className="app-main flex-1 flex flex-col lg:my-2 lg:mr-2 overflow-hidden min-w-0 bg-surface lg:rounded-overlay">
        {/* First login with an admin-issued temporary password */}
        {user?.must_change_password && location.pathname !== "/sozlamalar" && (
          <div role="alert" className="flex items-center gap-3 px-4 sm:px-6 py-2.5 bg-danger text-white text-base flex-shrink-0">
            <Warning size={18} className="flex-shrink-0" />
            <span className="flex-1 min-w-0">Siz vaqtincha parol bilan kirdingiz. Xavfsizlik uchun parolingizni o'zgartiring.</span>
            <button
              type="button"
              onClick={() => navigate("/sozlamalar#parol")}
              className="h-control-sm px-3 rounded-full bg-white/15 hover:bg-white/25 font-medium whitespace-nowrap transition-colors"
            >
              Parolni o'zgartirish
            </button>
          </div>
        )}

        {/* Header */}
        <header className={`box-content h-14 lg:h-16 pt-[env(safe-area-inset-top)] px-4 sm:px-6 flex items-center justify-between gap-3 sm:gap-6 flex-shrink-0 border-b border-line transition-colors ${atTop ? "max-lg:border-transparent" : ""}`}>
          {/* Left: page title */}
          <div className="flex flex-col min-w-0">
            <h1 className="text-lg lg:text-md font-semibold text-ink truncate">{desktop ? meta.title : meta.short ?? meta.title}</h1>
            <p className="text-sm text-ink-muted truncate max-lg:hidden">{meta.desc}</p>
          </div>

          {/* Right: phone, reminders, profile */}
          <div className="flex items-center gap-1.5 sm:gap-2 flex-shrink-0">
            <PhoneStatus />
            {hasAccess("sotuv-crmn") && <SalesReminders />}

            {/* Profile — opens Profilim */}
            <button type="button" onClick={() => navigate('/sozlamalar')} aria-label="Profilim" title={user?.full_name ?? "Profilim"}
              className="size-9 shrink-0 rounded-full overflow-hidden bg-mute-soft flex items-center justify-center text-sm font-semibold text-ink transition-opacity hover:opacity-85">
              {user?.avatar_url
                ? <img src={user.avatar_url} alt="" className="size-full object-cover" />
                : (user?.full_name ?? "?").trim().split(/\s+/).slice(0, 2).map((w) => w[0]?.toUpperCase() ?? "").join("")}
            </button>
          </div>
        </header>

        {/* Main scroll area */}
        <main className="flex-1 px-4 pt-4 sm:px-6 sm:pt-6 pb-[calc(var(--tabbar-h)+24px)] lg:pb-5 overflow-y-auto no-scrollbar relative">
          <div className="max-w-[1400px] mx-auto lg:h-full max-lg:min-h-full">
            <AnimatePresence mode="wait">
              <motion.div
                key={location.pathname}
                initial={{ opacity: 0, y: 4 }}
                animate={{ opacity: 1, y: 0 }}
                exit={{ opacity: 0 }}
                transition={{ duration: 0.15, ease: [0.2, 0, 0, 1] }}
                className="lg:h-full max-lg:min-h-full"
              >
                <Outlet />
              </motion.div>
            </AnimatePresence>
          </div>
        </main>
      </div>
    </div>
    <PhoneWidget />
    <LiveSync />
    </PhoneProvider>
  )
}

function App() {
  useFreshBuild()
  return (
    <ThemeProvider>
      <Routes>
        <Route path="/login" element={<Login />} />
        <Route path="/anketa/:token" element={<Anketa />} />

        {/* All routes below sit inside ProtectedRoute → AppShell */}
        <Route element={<ProtectedRoute><AppShell /></ProtectedRoute>}>
          <Route path="/" element={<Navigate to="/dashboard" replace />} />

          <Route path="/dashboard" element={
            <ProtectedRoute><DashboardRoute /></ProtectedRoute>
          } />

          <Route path="/mijozlar" element={
            <ProtectedRoute module="mijozlar"><Mijozlar /></ProtectedRoute>
          } />

          <Route path="/sotuv" element={
            <ProtectedRoute module="sotuv-crmn"><Sotuv /></ProtectedRoute>
          } />
          <Route path="/sotuv/bitim/:id" element={
            <ProtectedRoute module="sotuv-crmn"><SotuvLead /></ProtectedRoute>
          } />
          <Route path="/bugun" element={
            <ProtectedRoute module="sotuv-crmn"><Bugun /></ProtectedRoute>
          } />
          <Route path="/sotuv/qongiroqlar" element={
            <ProtectedRoute module="sotuv-crmn"><SotuvCalls /></ProtectedRoute>
          } />
          <Route path="/sotuv/telegram" element={
            <ProtectedRoute module="sotuv-crmn"><SotuvTelegram /></ProtectedRoute>
          } />
          <Route path="/sotuv/triggerlar" element={
            <ProtectedRoute module="sotuv-crmn"><SotuvTriggerlar /></ProtectedRoute>
          } />
          <Route path="/sotuv/crm-n" element={<Navigate to="/sotuv" replace />} />
          <Route path="/sotuv/sdelka/:id" element={<OldDealLink />} />

          <Route path="/sms" element={
            <ProtectedRoute module="sms"><Sms /></ProtectedRoute>
          } />

          {/* Every signed-in staff member sees and edits all tasks (066) */}
          <Route path="/vazifalar" element={<Vazifalar />} />

          <Route path="/tadbirlar" element={<Navigate to="/tadbirlar/boshqaruv" replace />} />

          <Route path="/tadbirlar/boshqaruv" element={
            <ProtectedRoute module="tadbirlar"><EventsBoshqaruv /></ProtectedRoute>
          } />

          <Route path="/ilova" element={
            <ProtectedRoute module="tadbirlar"><Ilova /></ProtectedRoute>
          } />

          <Route path="/tadbirlar/moliya" element={
            <ProtectedRoute module="tadbirlar-moliya"><EventsMoliya /></ProtectedRoute>
          } />

          <Route path="/hodimlar" element={
            <ProtectedRoute adminOnly><Hodimlar /></ProtectedRoute>
          } />
          <Route path="/hodimlar/:id" element={
            <ProtectedRoute adminOnly><HodimDetail /></ProtectedRoute>
          } />
          <Route path="/faollik" element={
            <ProtectedRoute adminOnly><Faollik /></ProtectedRoute>
          } />

          <Route path="/sozlamalar" element={
            <ProtectedRoute><Sozlamalar /></ProtectedRoute>
          } />
          <Route path="/sozlamalar/integratsiyalar" element={
            <ProtectedRoute module="integratsiyalar"><Integratsiyalar /></ProtectedRoute>
          } />

          <Route path="*" element={<Navigate to="/dashboard" replace />} />
        </Route>
      </Routes>
    </ThemeProvider>
  )
}

export default App
