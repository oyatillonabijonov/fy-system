/* eslint-disable react-refresh/only-export-components -- useAuth hook is co-located with the AuthProvider component */
import { createContext, useContext, useEffect, useState, useCallback, useRef, type ReactNode } from "react"
import { useQueryClient } from "@tanstack/react-query"
import { supabase } from "../lib/supabase/client"
import {
  getCurrentProfile,
  getCurrentPermissions,
  Unreachable,
  type UserProfile,
  type UserPermission,
  type ModuleName,
} from "../lib/supabase/queries/auth"

interface AuthContextType {
  user: UserProfile | null
  permissions: UserPermission[]
  loading: boolean
  /** The server couldn't be asked who is signed in: with no `user` that is "unknown", not "signed out" */
  offline: boolean
  retry: () => void
  isAdmin: boolean
  hasAccess: (module: ModuleName) => boolean
  canEdit: (module: ModuleName) => boolean
  refreshProfile: () => Promise<void>
}

const AuthContext = createContext<AuthContextType | null>(null)

export function AuthProvider({ children }: { children: ReactNode }) {
  const [user, setUser] = useState<UserProfile | null>(null)
  const [permissions, setPermissions] = useState<UserPermission[]>([])
  const [loading, setLoading] = useState(true)
  const [offline, setOffline] = useState(false)
  // Tracks the currently-loaded user id so we can ignore SIGNED_IN echoes
  // that Supabase fires every time the tab regains focus.
  const currentUserIdRef = useRef<string | null>(null)

  // `quiet`: a retry behind the "no connection" screen — no loading orb over it
  const pending = useRef(0)
  const loadUser = useCallback(async (quiet = false) => {
    if (!quiet) setLoading(true)
    pending.current++
    // The library keeps trying for half a minute before it answers: say "no connection" sooner, it goes on asking behind
    const slow = setTimeout(() => { setOffline(true); setLoading(false) }, 10_000)
    try {
      let profile = await getCurrentProfile()
      // A session that outlived its account's deactivation is ended here (RLS already blocks the data)
      if (profile && !profile.is_active) {
        await supabase.auth.signOut()
        profile = null
      }
      // both answers first, then the state: a connection lost between them must not leave a user with no rights
      const perms = profile ? await getCurrentPermissions() : []
      setUser(profile)
      currentUserIdRef.current = profile?.id ?? null
      setPermissions(perms)
      setOffline(false)
    } catch (e) {
      // Any failure = "couldn't ask", never "signed out": besides Unreachable, a sign-in request that waits over 5 s has its
      // lock taken by the next one (or by another tab) and fails with an AbortError — that opened the login page.
      // The session is still in the browser; whoever was loaded stays loaded
      if (!(e instanceof Unreachable)) console.error(e)
      setOffline(true)
    } finally {
      clearTimeout(slow)
      pending.current--
      setLoading(false)
    }
  }, [])

  // No connection: keep asking, so the page comes back by itself and nobody has to sign in again
  useEffect(() => {
    if (!offline) return
    const again = () => { if (!pending.current) void loadUser(true) }   // two at once take the lock from each other
    const id = setInterval(again, 5000)
    window.addEventListener("online", again)
    return () => { clearInterval(id); window.removeEventListener("online", again) }
  }, [offline, loadUser])

  useEffect(() => {
    void loadUser()

    const { data: subscription } = supabase.auth.onAuthStateChange((event, session) => {
      const newUserId = session?.user?.id ?? null

      if (event === "SIGNED_OUT") {
        currentUserIdRef.current = null
        void loadUser()
        return
      }

      if (event === "USER_UPDATED") {
        void loadUser()
        return
      }

      if (event === "SIGNED_IN") {
        // Only reload if this is a genuine sign-in (different user), not a
        // tab-refocus echo. Supabase fires SIGNED_IN every visibility change
        // when the session is still valid.
        if (newUserId !== currentUserIdRef.current) {
          currentUserIdRef.current = newUserId
          void loadUser()
        }
        return
      }

      // Ignore: TOKEN_REFRESHED, INITIAL_SESSION, PASSWORD_RECOVERY, MFA_CHALLENGE_VERIFIED
    })

    return () => subscription.subscription.unsubscribe()
  }, [loadUser])

  const isAdmin = user?.role === "admin"

  const hasAccess = useCallback(
    (module: ModuleName): boolean => {
      if (!user) return false
      if (user.role === "admin") return true
      return permissions.some((p) => p.module === module && p.can_view)
    },
    [user, permissions],
  )

  const canEdit = useCallback(
    (module: ModuleName): boolean => {
      if (!user) return false
      if (user.role === "admin") return true
      return permissions.some((p) => p.module === module && p.can_edit)
    },
    [user, permissions],
  )

  // Name/photo also live in the staff list and in every task's owner — refetch them
  // at once, even on pages not open right now (global refetchOnMount is off)
  const qc = useQueryClient()
  const refreshProfile = useCallback(async () => {
    await loadUser()
    qc.invalidateQueries({ queryKey: ["users"], refetchType: "all" })
    qc.invalidateQueries({ queryKey: ["tasks"], refetchType: "all" })
  }, [loadUser, qc])

  return (
    <AuthContext.Provider
      value={{
        user,
        permissions,
        loading,
        offline,
        retry: () => void loadUser(),
        isAdmin,
        hasAccess,
        canEdit,
        refreshProfile,
      }}
    >
      {children}
    </AuthContext.Provider>
  )
}

export function useAuth() {
  const ctx = useContext(AuthContext)
  if (!ctx) throw new Error("useAuth must be used inside AuthProvider")
  return ctx
}
