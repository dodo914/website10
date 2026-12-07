import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { friendlyError } from './errors'

// Asks the database for prices/totals. The browser never calculates money.
export function useQuote(items, coupon) {
  const [state, setState] = useState({ quote: null, error: '', loading: false })
  const key = JSON.stringify([items, coupon])
  useEffect(() => {
    if (!items.length) { setState({ quote: null, error: '', loading: false }); return }
    let live = true
    setState((s) => ({ ...s, loading: true }))
    const t = setTimeout(async () => {
      const { data, error } = await supabase.rpc('quote_cart', { p_items: items, p_coupon: coupon || '' })
      if (live) setState({ quote: error ? null : data, error: error ? friendlyError(error) : '', loading: false })
    }, 250)
    return () => { live = false; clearTimeout(t) }
  }, [key]) // eslint-disable-line
  return state
}
