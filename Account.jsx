import React, { useState } from 'react'
import { supabase } from '../supabase'
import { useStore } from '../store.jsx'
import { useAsync, useAction } from '../lib/hooks'
import { passwordProblem, validPhone } from '../lib/errors'
import ReturnForm from '../components/ReturnForm.jsx'
import Notice, { Loading, ErrorBox, Pager } from '../components/Notice.jsx'

const PAGE = 10
export default function Account() {
  const { session, money, profile, refreshProfile, settings } = useStore()
  const windowDays = Number(settings.return_window_days ?? 14); const [retFor, setRetFor] = useState(null)
  const [page, setPage] = useState(1)
  const orders = useAsync(async () => {
    const { data, error, count } = await supabase.from('orders').select('*, order_items(*)', { count: 'exact' })
      .eq('user_id', session.user.id).order('created_at', { ascending: false }).range((page - 1) * PAGE, page * PAGE - 1)
    if (error) throw error
    return { rows: data, count: count || 0 }
  }, [session.user.id, page])
  const returns = useAsync(async () => {
    const { data, error } = await supabase.from('return_requests').select('*, orders(order_number), return_items(*, order_items(name, size, color))')
      .eq('user_id', session.user.id).order('created_at', { ascending: false }).limit(50)
    if (error) throw error
    return data
  }, [session.user.id])
  const cancelReturn = (r) => { if (!confirm(`Cancel request #${r.return_number}?`)) return
    cancel.run(async () => { const { error } = await supabase.rpc('cancel_my_return', { p_return: r.id }); if (error) throw error; returns.reload() }, 'Request cancelled.') }
  const inWindow = (o) => o.status === 'delivered' && Date.now() <= new Date(o.delivered_at || o.created_at).getTime() + windowDays * 86400000
  const [name, setName] = useState(profile?.full_name || ''); const [phone, setPhone] = useState(profile?.phone || ''); const prof = useAction()
  const [pw, setPw] = useState(''); const pass = useAction(); const cancel = useAction()
  const saveProfile = (e) => { e.preventDefault()
    if (phone && !validPhone(phone)) return prof.setMsg({ type: 'error', text: 'Enter a valid phone number.' })
    prof.run(async () => { const { error } = await supabase.from('profiles').update({ full_name: name.trim().slice(0, 100), phone: phone.trim() || null }).eq('id', session.user.id); if (error) throw error; refreshProfile() }, 'Saved.') }
  const savePass = (e) => { e.preventDefault()
    const p = passwordProblem(pw); if (p) return pass.setMsg({ type: 'error', text: p })
    pass.run(async () => { const { error } = await supabase.auth.updateUser({ password: pw }); if (error) throw error; setPw('') }, 'Password changed.') }
  const cancelOrder = (o) => { if (!confirm(`Cancel order #${o.order_number}?`)) return
    cancel.run(async () => { const { error } = await supabase.rpc('cancel_my_order', { p_order: o.id }); if (error) throw error; orders.reload() }, 'Order cancelled.') }
  return (
    <>
      <h1>My account</h1><p className="muted">{session.user.email}</p>
      <form className="form" onSubmit={saveProfile}>
        <h2>Details</h2>
        <input placeholder="Full name" maxLength={100} value={name} onChange={(e) => setName(e.target.value)} />
        <input placeholder="Phone" maxLength={20} value={phone} onChange={(e) => setPhone(e.target.value)} />
        <Notice msg={prof.msg} /><button className="btn" disabled={prof.busy}>{prof.busy ? 'Saving...' : 'Save'}</button>
      </form>
      <form className="form" onSubmit={savePass}>
        <h2>Change password</h2>
        <input type="password" placeholder="New password" value={pw} onChange={(e) => setPw(e.target.value)} autoComplete="new-password" />
        <Notice msg={pass.msg} /><button className="btn" disabled={pass.busy}>{pass.busy ? 'Saving...' : 'Change password'}</button>
      </form>
      <h2>My orders</h2><Notice msg={cancel.msg} />
      {orders.loading && !orders.data ? <Loading /> : <ErrorBox error={orders.error} onRetry={orders.reload} />}
      {orders.data && orders.data.rows.length === 0 && <p>No orders yet.</p>}
      {orders.data?.rows.map((o) => (
        <div className="panel" key={o.id}>
          <strong>#{o.order_number}</strong> · {new Date(o.created_at).toLocaleDateString()} · <span className={'status ' + o.status}>{o.status}</span> · {money(o.total)}
          <ul>{o.order_items.map((i) => <li key={i.id}>{i.quantity} x {i.name} ({i.size}/{i.color})</li>)}</ul>
          {o.status === 'pending' && <button className="link" disabled={cancel.busy} onClick={() => cancelOrder(o)}>Cancel order</button>}
          {inWindow(o) && <button className="link" onClick={() => setRetFor(retFor === o.id ? null : o.id)}>Return or exchange</button>}
          {o.status === 'delivered' && !inWindow(o) && <span className="muted">Return window closed</span>}
          {retFor === o.id && <ReturnForm order={o} onDone={() => { setRetFor(null); returns.reload(); orders.reload() }} />}
        </div>
      ))}
      <h2>My returns and exchanges</h2>
      {returns.data?.length === 0 && <p className="muted">None yet.</p>}
      {returns.data?.map((r) => (
        <div className="panel" key={r.id}>
          <strong>#{r.return_number}</strong> · order #{r.orders?.order_number} · {r.kind} · <span className="status">{r.status}</span>
          {r.status === 'completed' && r.kind === 'return' && <> · refund {money(r.refund_amount)}</>}
          <ul>{r.return_items.map((i) => <li key={i.id}>{i.quantity} x {i.order_items?.name} ({i.order_items?.size}/{i.order_items?.color}){i.exchange_label && ` -> ${i.exchange_label}`}</li>)}</ul>
          {r.admin_note && <p className="muted">Store note: {r.admin_note}</p>}
          {r.status === 'requested' && <button className="link" disabled={cancel.busy} onClick={() => cancelReturn(r)}>Cancel request</button>}
        </div>))}
      {orders.data && <Pager page={page} pageSize={PAGE} total={orders.data.count} onPage={setPage} />}
    </>
  )
}
