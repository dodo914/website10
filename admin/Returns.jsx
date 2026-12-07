import React, { useState } from 'react'
import { supabase } from '../supabase'
import { useAsync, useAction } from '../lib/hooks'
import { useStore } from '../store.jsx'
import ReturnForm from '../components/ReturnForm.jsx'
import Notice, { Loading, ErrorBox } from '../components/Notice.jsx'

export default function Returns() {
  const { money } = useStore()
  const [open, setOpen] = useState(null)
  const act = useAction()
  const list = useAsync(async () => {
    const { data, error } = await supabase
      .from('orders')
      .select('*, order_items(*)')
      .eq('status', 'delivered')
      .order('created_at', { ascending: false })
      .limit(100)
    if (error) throw error
    return data || []
  }, [])

  return (
    <>
      <h1>Returns &amp; exchanges</h1>
      <p className="muted">Choose a delivered order to record a return or exchange request.</p>
      <div className="row">
        <button className="btn ghost" disabled={list.loading} onClick={list.reload}>Refresh</button>
      </div>
      <Notice msg={act.msg} />
      {list.loading && !list.data && <Loading />}
      <ErrorBox error={list.error} onRetry={list.reload} />
      {list.data && list.data.length === 0 && <p className="muted">No delivered orders available.</p>}
      {list.data?.map((order) => (
        <div className="panel" key={order.id}>
          <div className="row between" onClick={() => setOpen(open === order.id ? null : order.id)} style={{ cursor: 'pointer' }}>
            <strong>Order #{order.order_number}</strong>
            <span>{order.customer_name}</span>
            <span>{money(order.total)}</span>
            <span>{new Date(order.created_at).toLocaleDateString()}</span>
            <button className="btn ghost" onClick={(e) => { e.stopPropagation(); setOpen(open === order.id ? null : order.id) }}>
              {open === order.id ? 'Close' : 'Record return'}
            </button>
          </div>
          {open === order.id && (
            <div>
              <p>{order.phone}{order.email ? ` · ${order.email}` : ''}</p>
              <ul>{(order.order_items || []).map((item) => (
                <li key={item.id}>{item.quantity} × {item.name} ({item.size}/{item.color})</li>
              ))}</ul>
              <ReturnForm order={order} admin onDone={() => { setOpen(null); list.reload() }} />
            </div>
          )}
        </div>
      ))}
    </>
  )
}
