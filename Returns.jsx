import React, { useState } from 'react'
import { Link } from 'react-router-dom'
import { supabase } from '../supabase'
import { useStore } from '../store.jsx'
import ReturnForm from '../components/ReturnForm.jsx'
import Notice from '../components/Notice.jsx'

const digits = (v) => String(v || '').replace(/\D/g, '')
export default function Returns() {
  const { session, authReady } = useStore()
  const [orderNumber, setOrderNumber] = useState('')
  const [phone, setPhone] = useState('')
  const [order, setOrder] = useState(null)
  const [lookup, setLookup] = useState(null)
  const [submitted, setSubmitted] = useState(false)
  const [busy, setBusy] = useState(false)
  const findOrder = async (e) => {
    e.preventDefault(); setOrder(null); setLookup(null); setSubmitted(false); setBusy(true)
    try {
      if (!/^\d{1,18}$/.test(orderNumber.trim()) || digits(phone).length < 7) throw new Error('Enter a valid order number and phone number.')
      const { data, error } = await supabase.rpc('lookup_my_return_order', { p_order_number: orderNumber.trim(), p_phone: phone.trim() })
      if (error) throw error
      if (!data?.order_id) throw new Error('We could not find an eligible order matching those details.')
      setOrder({ id: data.order_id, order_number: data.order_number, order_items: (data.items || []).map((item) => ({
        id: item.id, name: item.name, size: item.size, color: item.color,
        quantity: Number(item.available || 0), returned_qty: 0, variants: item.variants || []
      })) })
    } catch (err) { setLookup({ type: 'error', text: err.message || 'Could not find that order.' }) }
    finally { setBusy(false) }
  }
  if (!authReady) return <div className="returns-page"><p>Loading…</p></div>
  if (!session) return <div className="returns-page"><h1>Returns & exchanges</h1><p>Log in to your account to submit a return or exchange request for one of your delivered orders.</p><Link className="btn" to="/login" state={{ from: '/returns' }}>Log in</Link></div>
  return <div className="returns-page">
    <div className="returns-intro"><span className="eyebrow">CUSTOMER CARE</span><h1>Returns & exchanges</h1><p>Enter your order number and the phone number used at checkout. You can choose the items, quantities and reason for your request.</p></div>
    <form className="panel form returns-lookup" onSubmit={findOrder}>
      <label>Order number</label><input inputMode="numeric" value={orderNumber} onChange={(e) => setOrderNumber(e.target.value)} placeholder="e.g. 10025" required />
      <label>Phone number</label><input type="tel" value={phone} onChange={(e) => setPhone(e.target.value)} placeholder="Phone used for the order" required />
      <Notice msg={submitted ? { type: 'ok', text: 'Your request has been submitted. You can follow its status from My Account.' } : lookup} />
      <button className="btn" disabled={busy}>{busy ? 'Checking…' : 'Find my order'}</button>
    </form>
    {order && <div className="panel"><div className="row between"><strong>Order #{order.order_number}</strong><span className="status delivered">Delivered</span></div><p className="muted">Ready for return or exchange</p><ReturnForm order={order} orderNumber={orderNumber.trim()} phone={phone.trim()} onDone={() => { setOrder(null); setSubmitted(true) }} /></div>}
    <p className="muted">For help with a request, contact the store.</p>
  </div>
}
