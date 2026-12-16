// The staff app: everything behind the sign-in (and the sign-in page). main.tsx loads this for every address
// except the public anketa page, which has its own small entry (anketaMain.tsx).
import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import { MutationCache, QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { ReactQueryDevtools } from '@tanstack/react-query-devtools'
import { BrowserRouter } from 'react-router-dom'
import { MotionConfig } from 'framer-motion'
import App from './App.tsx'
import { AuthProvider } from './context/AuthContext'
import { Toaster } from './components/ui/Toaster'
import { ConfirmHost } from './components/ui/ConfirmHost'
import { LossReasonHost } from './components/sotuv/LossReasonHost'
import { CallResultHost } from './components/sotuv/CallResultHost'
import { NextStepHost } from './components/sotuv/NextStepHost'
import { SmsHost } from './components/sms/SmsHost'
import { toast, errorDetail } from './lib/toast'

const queryClient = new QueryClient({
  // App-wide notifications: a mutation's `meta.success` on success, and every failure
  // unless it sets `meta.silent` (the caller then shows its own error)
  mutationCache: new MutationCache({
    onSuccess: (data, vars, _ctx, mutation) => {
      const s = mutation.meta?.success
      const msg = typeof s === 'function' ? s(data, vars) : s
      if (msg) toast.success(msg)
    },
    onError: (err, _vars, _ctx, mutation) => {
      if (!mutation.meta?.silent) toast.error('Saqlanmadi', errorDetail(err))
    },
  }),
  defaultOptions: {
    queries: {
      // Data is "fresh" for 5 minutes — no refetch within this window
      staleTime: 1000 * 60 * 5,
      // Cache stays in memory for 30 minutes
      gcTime: 1000 * 60 * 30,
      // Retry failed requests once (faster failure feedback)
      retry: 1,
      // Don't refetch on tab focus — this is what caused the "refresh on tab return" flicker.
      // Per-query opt-in via `refetchOnWindowFocus: true` if a screen needs near-real-time data.
      refetchOnWindowFocus: false,
      // Reconnect: always refetch (network came back, data probably stale)
      refetchOnReconnect: 'always',
      // Don't refetch on mount if data is still within staleTime
      refetchOnMount: false,
      networkMode: 'online',
    },
    mutations: {
      retry: 0,
    },
  },
})

export function mount(): void {
  // installed app (PWA): lets it open without a network — see public/sw.js
  if ('serviceWorker' in navigator && import.meta.env.PROD) void navigator.serviceWorker.register('/sw.js')

  createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <QueryClientProvider client={queryClient}>
      <BrowserRouter>
        <AuthProvider>
          <MotionConfig reducedMotion="user">
            <App />
            <Toaster />
            <ConfirmHost />
            <LossReasonHost />
            <CallResultHost />
            <NextStepHost />
            <SmsHost />
          </MotionConfig>
        </AuthProvider>
      </BrowserRouter>
      <ReactQueryDevtools initialIsOpen={false} />
    </QueryClientProvider>
  </StrictMode>,
)
}
