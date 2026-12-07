import React, { useState } from 'react'
import { useNavigate, useLocation, Navigate } from 'react-router-dom'
import { supabase } from '../supabase'
import { useStore } from '../store.jsx'
import { useAction, useCooldown } from '../lib/hooks'
import { passwordProblem, validEmail } from '../lib/errors'
import Notice from '../components/Notice.jsx'

// modes: login | signup | verify (email OTP after signup) | forgot | reset (OTP + new password)
export default function Auth() {
  const nav = useNavigate(); const loc = useLocation(); const { session, authReady } = useStore()
  const [mode, setMode] = useState('login')
  const [email, setEmail] = useState(''); const [password, setPassword] = useState(''); const [name, setName] = useState(''); const [code, setCode] = useState('')
  const act = useAction(); const [left, startCooldown] = useCooldown(60)
  const dest = loc.state?.from || '/account'
  if (authReady && session && mode !== 'reset') return <Navigate to={dest} replace />

  const go = (m) => { setMode(m); act.setMsg(null); setCode('') }
  const need = (cond, text) => { if (!cond) { act.setMsg({ type: 'error', text }); return false } return true }

  const login = (e) => { e.preventDefault(); if (!need(validEmail(email.trim()), 'Enter a valid email.')) return
    act.run(async () => {
      const { error } = await supabase.auth.signInWithPassword({ email: email.trim(), password })
      if (error) {
        if (/not confirmed/i.test(error.message)) { await supabase.auth.resend({ type: 'signup', email: email.trim() }); startCooldown(); go('verify'); act.setMsg({ type: 'ok', text: 'Your email is not verified yet. We sent you a new 6-digit code.' }); return }
        throw error
      }
      nav(dest, { replace: true })
    }) }
  const signup = (e) => { e.preventDefault()
    if (!need(validEmail(email.trim()), 'Enter a valid email.') || !need(!passwordProblem(password), passwordProblem(password)) || !need(name.trim().length <= 100, 'Name is too long.')) return
    act.run(async () => {
      const { data, error } = await supabase.auth.signUp({ email: email.trim(), password, options: { data: { full_name: name.trim() } } })
      if (error) throw error
      if (data.session) { nav(dest, { replace: true }); return }     // email confirmation is switched off in Supabase
      startCooldown(); setMode('verify'); setCode('')
    }) }
  const verify = (e) => { e.preventDefault(); if (!need(/^[0-9]{6,10}$/.test(code.trim()), 'Enter the code from your email (digits only).')) return
    act.run(async () => {
      const { error } = await supabase.auth.verifyOtp({ email: email.trim(), token: code.trim(), type: 'signup' })
      if (error) throw error
      nav(dest, { replace: true })
    }) }
  const resend = () => act.run(async () => {
    const { error } = await supabase.auth.resend({ type: 'signup', email: email.trim() })
    if (error) throw error
    startCooldown()
  }, 'A new code was sent. Check your inbox and spam folder.')
  const forgot = (e) => { e.preventDefault(); if (!need(validEmail(email.trim()), 'Enter a valid email.')) return
    act.run(async () => {
      const { error } = await supabase.auth.resetPasswordForEmail(email.trim(), { redirectTo: `${window.location.origin}/reset-password` })
      if (error) throw error
      startCooldown(); setMode('reset'); setCode('')
    }) }
  const reset = (e) => { e.preventDefault()
    if (!need(/^[0-9]{6,10}$/.test(code.trim()), 'Enter the code from your email (digits only).') || !need(!passwordProblem(password), passwordProblem(password))) return
    act.run(async () => {
      const v = await supabase.auth.verifyOtp({ email: email.trim(), token: code.trim(), type: 'recovery' })
      if (v.error) throw v.error
      const u = await supabase.auth.updateUser({ password })
      if (u.error) throw u.error
      nav('/account', { replace: true })
    }) }
  const resendReset = () => act.run(async () => {
    const { error } = await supabase.auth.resetPasswordForEmail(email.trim(), { redirectTo: `${window.location.origin}/reset-password` })
    if (error) throw error
    startCooldown()
  }, 'If this email has an account, a new code was sent.')

  const title = { login: 'Login', signup: 'Create account', verify: 'Verify your email', forgot: 'Reset password', reset: 'Choose a new password' }[mode]
  return (
    <form className="form narrow" onSubmit={{ login, signup, verify, forgot, reset }[mode]} noValidate>
      <h1>{title}</h1>
      {mode === 'verify' && <p>We sent a 6-digit code to <strong>{email}</strong>. Enter it below.</p>}
      {mode === 'forgot' && <p className="muted">Enter your email and we will send you a code.</p>}
      {mode === 'reset' && <p>If <strong>{email}</strong> has an account, we sent it a code. Enter it with your new password.</p>}
      {mode === 'signup' && <input placeholder="Full name" maxLength={100} value={name} onChange={(e) => setName(e.target.value)} autoComplete="name" />}
      {['login', 'signup', 'forgot'].includes(mode) && <input type="email" required placeholder="Email" value={email} onChange={(e) => setEmail(e.target.value)} autoComplete="email" />}
      {['verify', 'reset'].includes(mode) && <input inputMode="numeric" autoComplete="one-time-code" maxLength={10} placeholder="Code from email" value={code} onChange={(e) => setCode(e.target.value.replace(/\D/g, ''))} />}
      {['login', 'signup', 'reset'].includes(mode) && <input type="password" required placeholder={mode === 'reset' ? 'New password' : 'Password'} value={password} onChange={(e) => setPassword(e.target.value)} autoComplete={mode === 'login' ? 'current-password' : 'new-password'} />}
      {mode === 'signup' && <p className="muted">At least 8 characters, with letters and numbers.</p>}
      <Notice msg={act.msg} />
      <button className="btn" disabled={act.busy}>{act.busy ? 'Please wait...' : { login: 'Login', signup: 'Sign up', verify: 'Verify', forgot: 'Send code', reset: 'Change password' }[mode]}</button>
      {mode === 'verify' && <button type="button" className="link" disabled={left > 0 || act.busy} onClick={resend}>{left > 0 ? `Resend code in ${left}s` : 'Resend code'}</button>}
      {mode === 'reset' && <button type="button" className="link" disabled={left > 0 || act.busy} onClick={resendReset}>{left > 0 ? `Resend code in ${left}s` : 'Resend code'}</button>}
      {mode === 'login' && <><button type="button" className="link" onClick={() => go('forgot')}>Forgot password?</button>
        <button type="button" className="link" onClick={() => go('signup')}>New here? Create an account</button></>}
      {mode !== 'login' && <button type="button" className="link" onClick={() => go('login')}>Back to login</button>}
    </form>
  )
}
