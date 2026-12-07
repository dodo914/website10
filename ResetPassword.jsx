import React, { useState } from 'react'
import { useNavigate, Link } from 'react-router-dom'
import { supabase } from '../supabase'
import { useStore } from '../store.jsx'
import { useAction } from '../lib/hooks'
import { passwordProblem } from '../lib/errors'
import Notice, { Loading } from '../components/Notice.jsx'

// Landing page for the reset LINK variant of the email (the code variant is handled on /login).
export default function ResetPassword() {
  const nav = useNavigate(); const { session, authReady } = useStore(); const [pw, setPw] = useState(''); const act = useAction()
  if (!authReady) return <Loading />
  if (!session) return <div className="narrow center"><h1>Link expired</h1><p>This reset link is invalid or already used.</p><Link className="btn" to="/login">Request a new one</Link></div>
  const submit = (e) => { e.preventDefault()
    const p = passwordProblem(pw); if (p) return act.setMsg({ type: 'error', text: p })
    act.run(async () => { const { error } = await supabase.auth.updateUser({ password: pw }); if (error) throw error; nav('/account', { replace: true }) }) }
  return (
    <form className="form narrow" onSubmit={submit}>
      <h1>Choose a new password</h1>
      <input type="password" required placeholder="New password" value={pw} onChange={(e) => setPw(e.target.value)} autoComplete="new-password" />
      <Notice msg={act.msg} />
      <button className="btn" disabled={act.busy}>{act.busy ? 'Saving...' : 'Save password'}</button>
    </form>
  )
}
