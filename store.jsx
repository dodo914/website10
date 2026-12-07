import React, { createContext, useContext, useEffect, useState, useCallback, useMemo } from 'react'
import { supabase } from './supabase'
import { cached, invalidate } from './lib/cache'

const Ctx = createContext(null)
export const useStore = () => useContext(Ctx)

const readCart = () => {
  try {
    const c = JSON.parse(localStorage.getItem('cart') || '[]')
    return Array.isArray(c) ? c.filter((x) => x && typeof x.variant_id === 'string' && Number.isInteger(x.quantity) && x.quantity > 0) : []
  } catch { return [] }
}
const HEX = /^#[0-9a-fA-F]{6}$/

export function StoreProvider({ children }) {
  const [settings, setSettings] = useState({})
  const [settingsError, setSettingsError] = useState('')
  const [ready, setReady] = useState(false)
  const [session, setSession] = useState(null)
  const [authReady, setAuthReady] = useState(false)
  const [profile, setProfile] = useState(null)
  const [cart, setCart] = useState(readCart)

  const loadSettings = useCallback(async (fresh = false) => {
    if (fresh) invalidate('settings')
    try {
      const data = await cached('settings', async () => {
        const { data, error } = await supabase.from('site_settings').select('key,value')
        if (error) throw error
        return data
      }, 120000)
      const s = {}; (data || []).forEach((r) => (s[r.key] = r.value)); setSettings(s); setSettingsError('')
    } catch { setSettingsError('Could not load the store settings. Check your connection.') }
    setReady(true)
  }, [])
  useEffect(() => { loadSettings() }, [loadSettings])

  useEffect(() => {
    let live = true
    supabase.auth.getSession().then(({ data }) => { if (live) { setSession(data.session); if (!data.session) setAuthReady(true) } })
    const { data: sub } = supabase.auth.onAuthStateChange((_e, s) => { setSession(s); if (!s) { setProfile(null); setAuthReady(true) } })
    return () => { live = false; sub.subscription.unsubscribe() }
  }, [])
  const loadProfile = useCallback(async (uid) => {
    const { data } = await supabase.from('profiles').select('*').eq('id', uid).maybeSingle()
    setProfile(data || null); setAuthReady(true)
  }, [])
  useEffect(() => { if (session?.user?.id) loadProfile(session.user.id) }, [session?.user?.id, loadProfile])

  useEffect(() => { try { localStorage.setItem('cart', JSON.stringify(cart)) } catch { /* storage full or blocked */ } }, [cart])

  useEffect(() => {
    const r = document.documentElement.style
    if (HEX.test(settings.primary_color || '')) r.setProperty('--primary', settings.primary_color)
    if (HEX.test(settings.accent_color || '')) r.setProperty('--accent', settings.accent_color)
    if (HEX.test(settings.background_color || '')) r.setProperty('--bg', settings.background_color)
    if (settings.store_name) document.title = settings.store_name
  }, [settings])

  const addToCart = (item) => setCart((c) => {
    const i = c.findIndex((x) => x.variant_id === item.variant_id)
    if (i >= 0) { const n = [...c]; n[i] = { ...n[i], maxQty: item.maxQty, quantity: Math.min(n[i].quantity + item.quantity, item.maxQty) }; return n }
    return [...c, item]
  })
  const setQty = (id, q) => setCart((c) => c.map((x) => (x.variant_id === id ? { ...x, quantity: Math.max(1, Math.min(Math.floor(q) || 1, x.maxQty || 20)) } : x)))
  const removeItem = (id) => setCart((c) => c.filter((x) => x.variant_id !== id))
  const clearCart = () => setCart([])
  const money = useCallback((n) => `${Number(n).toLocaleString('en-US', { maximumFractionDigits: 2 })} ${settings.currency || 'EGP'}`, [settings.currency])
  const cartCount = cart.reduce((a, x) => a + x.quantity, 0)
  const cartPayload = useMemo(() => cart.map((i) => ({ variant_id: i.variant_id, quantity: i.quantity })), [cart])

  return (
    <Ctx.Provider value={{ settings, settingsError, ready, loadSettings, session, authReady, profile, isAdmin: profile?.role === 'admin',
      refreshProfile: () => session?.user?.id && loadProfile(session.user.id),
      cart, cartPayload, addToCart, setQty, removeItem, clearCart, cartCount, money }}>
      {children}
    </Ctx.Provider>
  )
}
