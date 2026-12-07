import { useCallback, useEffect, useRef, useState } from 'react'
import { friendlyError } from './errors'

// Load data with loading/error state; ignores stale responses.
export function useAsync(fn, deps) {
  const [state, setState] = useState({ data: null, error: '', loading: true })
  const id = useRef(0)
  const run = useCallback(() => {
    const my = ++id.current
    setState((s) => ({ ...s, loading: true, error: '' }))
    Promise.resolve().then(fn).then(
      (data) => my === id.current && setState({ data, error: '', loading: false }),
      (e) => my === id.current && setState({ data: null, error: friendlyError(e), loading: false }))
  }, deps) // eslint-disable-line
  useEffect(() => { run() }, [run])
  return { ...state, reload: run }
}

// Run an async action once at a time (blocks double submits) and show a success/error message.
export function useAction() {
  const [busy, setBusy] = useState(false)
  const [msg, setMsg] = useState(null)
  const lock = useRef(false)
  const run = useCallback(async (fn, okText = '') => {
    if (lock.current) return false
    lock.current = true; setBusy(true); setMsg(null)
    try { await fn(); if (okText) setMsg({ type: 'ok', text: okText }); return true }
    catch (e) { setMsg({ type: 'error', text: friendlyError(e) }); return false }
    finally { lock.current = false; setBusy(false) }
  }, [])
  return { busy, msg, setMsg, run }
}

export function useCooldown(seconds = 60) {
  const [left, setLeft] = useState(0)
  useEffect(() => { if (left <= 0) return; const t = setTimeout(() => setLeft(left - 1), 1000); return () => clearTimeout(t) }, [left])
  return [left, () => setLeft(seconds)]
}
