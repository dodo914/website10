import React, { useState } from 'react'
import { supabase } from '../supabase'
import { useStore } from '../store.jsx'
import { useAsync, useAction } from '../lib/hooks'
import ReturnForm from '../components/ReturnForm.jsx'
import Notice, { Loading, ErrorBox, Pager } from '../components/Notice.jsx'

const STATUSES = ['pending', 'confirmed', 'shipped', 'delivered', 'cancelled']
// Mirrors the database rules (the database enforces them; this only hides impossible choices).
const NEXT = { pending: ['confirmed', 'cancelled'], confirmed: ['shipped', 'cancelled'], shipped: ['delivered'], delivered: [], cancelled: [] }
const PAGE = 20

export default function Orders() {
  const { money } = useStore()
  const [page, setPage] = useState(1); const [filter, setFilter] = useState(''); const [search, setSearch] = useState(''); const [q, setQ] = useState(''); const [open, setOpen] = useState(null)
  const act = useAction()
  const list = useAsync(async () => {
    let query = supabase.from('orders').select('*, order_items(*)', { count: 'exact' }).order('created_at', { ascending: false })
    if (filter) query = query.eq('status', filter)
    if (q) { const digits = q.replace(/\D/g, ''); query = /^#?\d{1,9}$/.test(q) ? query.eq('order_number', Number(q.replace('#', ''))) : query.or(`customer_name.ilike.%${q.replace(/[%_,()\\]/g, '')}%,phone.ilike.%${digits || 'x'}%`) }
    const { data, error, count } = await query.range((page - 1) * PAGE, page * PAGE - 1)
    if (error) throw error
    return { rows: data, count: count || 0 }
  }, [page, filter, q])
  const setStatus = (o, status) => {
    if (status === 'cancelled' && !confirm(`Cancel order #${o.order_number}? It has not shipped, so its stock goes back on the shelf.`)) return
    act.run(async () => {
      const { error } = await supabase.rpc('admin_set_order_status', { p_order: o.id, p_status: status }); if (error) throw error
      list.reload()
    }, `Order #${o.order_number} is now ${status}.`)
  }
  const undelivered = (o) => {
    if (!confirm(`Order #${o.order_number} came back undelivered?\nOK = items are fine, put them back in stock.\nCancel = stop here.`)) return
    const restock = confirm('Put the items back in stock?\nOK = yes, restock.\nCancel = no (damaged / written off).')
    act.run(async () => { const { error } = await supabase.rpc('admin_receive_undelivered', { p_order: o.id, p_restock: restock }); if (error) throw error; list.reload() },
      `Order #${o.order_number} was recorded as returned undelivered${restock ? ' and restocked' : ' (not restocked)'}.`)
  }
  const [retFor, setRetFor] = useState(null)
  return (
    <>
      <h1>Orders</h1>
      <div className="row">
        <select value={filter} onChange={(e) => { setPage(1); setFilter(e.target.value) }}><option value="">All statuses</option>{STATUSES.map((s) => <option key={s}>{s}</option>)}</select>
        <input placeholder="Order #, name or phone" maxLength={60} value={search} onChange={(e) => setSearch(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter') { setPage(1); setQ(search.trim()) } }} />
        <button className="btn ghost" onClick={() => { setPage(1); setQ(search.trim()) }}>Search</button>
        <button className="btn ghost" onClick={list.reload}>Refresh</button>
      </div>
      <Notice msg={act.msg} /><ErrorBox error={list.error} onRetry={list.reload} />
      {list.loading && !list.data && <Loading />}
      {list.data && list.data.rows.length === 0 && <p className="muted">No orders found.</p>}
      {list.data?.rows.map((o) => (
        <div className="panel" key={o.id}>
          <div className="row between" onClick={() => setOpen(open === o.id ? null : o.id)} style={{ cursor: 'pointer' }}>
            <strong>#{o.order_number}</strong><span>{o.customer_name}</span><span>{money(o.total)}</span><span>{new Date(o.created_at).toLocaleString()}</span>
            <select value={o.status} disabled={act.busy || NEXT[o.status].length === 0} onClick={(e) => e.stopPropagation()} onChange={(e) => setStatus(o, e.target.value)}>
              <option value={o.status}>{o.status}</option>{NEXT[o.status].map((s) => <option key={s} value={s}>{s}</option>)}</select>
          </div>
          {open === o.id && <div>
            <p>{o.phone} {o.email && `· ${o.email}`}<br />{o.address}, {o.city}{o.notes && <><br />Notes: {o.notes}</>}</p>
            <ul>{o.order_items.map((i) => <li key={i.id}>{i.quantity} x {i.name} ({i.size}/{i.color}) - {money(i.price)}</li>)}</ul>
            {o.status === 'shipped' && <p><button className="btn ghost" disabled={act.busy} onClick={() => undelivered(o)}>Parcel came back undelivered</button> <span className="muted">Shipped orders cannot be cancelled. Use this only when the parcel is physically back.</span></p>}
            {o.status === 'delivered' && <p><button className="link" onClick={() => setRetFor(retFor === o.id ? null : o.id)}>Record a return / exchange</button></p>}
            {retFor === o.id && <ReturnForm order={o} admin onDone={() => { setRetFor(null); list.reload() }} />}
            {o.cancel_reason && <p className="muted">Cancelled: {o.cancel_reason}</p>}
            <p>Subtotal {money(o.subtotal)} · Discount {money(o.discount)}{o.coupon_code && ` (${o.coupon_code})`} · Shipping {money(o.shipping)} · <strong>Total {money(o.total)}</strong> · {o.payment_method}</p>
          </div>}
        </div>))}
      {list.data && <Pager page={page} pageSize={PAGE} total={list.data.count} onPage={setPage} />}
    </>
  )
}
