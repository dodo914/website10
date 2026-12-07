import React, { useState } from 'react'
import { useNavigate, Link } from 'react-router-dom'
import { supabase } from '../supabase'
import { useStore } from '../store.jsx'
import { useQuote } from '../lib/useQuote'
import { useAction } from '../lib/hooks'
import { validEmail, validPhone } from '../lib/errors'
import Notice from '../components/Notice.jsx'

export default function Checkout() {
  const { cart, cartPayload, clearCart, money, session, profile } = useStore(); const nav = useNavigate()
  const [f, setF] = useState({ name: profile?.full_name || '', email: session?.user.email || '', phone: profile?.phone || '', address: '', city: '', notes: '' })
  const [coupon, setCoupon] = useState(''); const [applied, setApplied] = useState('')
  const [fieldErr, setFieldErr] = useState('')
  const { quote, error: quoteErr, loading } = useQuote(cartPayload, applied)
  const place = useAction(); const cpn = useAction()
  if (!cart.length) return <p>Your cart is empty. <Link to="/shop">Shop</Link></p>
  const set = (k) => (e) => setF({ ...f, [k]: e.target.value })
  const check = () => {
    if (f.name.trim().length < 2) return 'Please enter your full name.'
    if (!validPhone(f.phone)) return 'Please enter a valid phone number.'
    if (f.email.trim() && !validEmail(f.email.trim())) return 'Please enter a valid email or leave it empty.'
    if (f.address.trim().length < 5) return 'Please enter your full address.'
    if (f.city.trim().length < 2) return 'Please enter your city.'
    if (f.notes.length > 500) return 'Notes are too long (500 characters max).'
    return ''
  }
  const applyCoupon = () => cpn.run(async () => {
    if (!coupon.trim()) { setApplied(''); return }
    const { data, error } = await supabase.rpc('quote_cart', { p_items: cartPayload, p_coupon: coupon.trim() })
    if (error) throw error
    if (!data.coupon_valid) { setApplied(''); throw Object.assign(new Error(data.coupon_error || 'This coupon can\'t be applied.'), { code: 'P0001' }) }
    setApplied(coupon.trim())
  }, coupon.trim() ? 'Coupon applied.' : '')
  const submit = async (e) => {
    e.preventDefault()
    const p = check(); setFieldErr(p); if (p) return
    await place.run(async () => {
      const { data, error } = await supabase.rpc('place_order', {
        p_name: f.name.trim(), p_email: f.email.trim(), p_phone: f.phone.trim(), p_address: f.address.trim(), p_city: f.city.trim(),
        p_notes: f.notes.trim(), p_coupon: applied, p_items: cartPayload })
      if (error) throw error
      if (!data.ok) { setApplied(''); throw Object.assign(new Error(data.coupon_error || 'This coupon can\'t be applied.'), { code: 'P0001' }) }
      clearCart(); nav(`/success/${data.order_number}`)
    })
  }
  return (
    <form onSubmit={submit} className="form narrow">
      <h1>Checkout</h1>
      <input required maxLength={100} placeholder="Full name" value={f.name} onChange={set('name')} autoComplete="name" />
      <input type="email" maxLength={254} placeholder="Email (optional)" value={f.email} onChange={set('email')} autoComplete="email" />
      <input required maxLength={20} inputMode="tel" placeholder="Phone" value={f.phone} onChange={set('phone')} autoComplete="tel" />
      <input required maxLength={300} placeholder="Address" value={f.address} onChange={set('address')} autoComplete="street-address" />
      <input required maxLength={80} placeholder="City" value={f.city} onChange={set('city')} />
      <textarea maxLength={500} placeholder="Notes (optional)" value={f.notes} onChange={set('notes')} />
      <div className="row"><input placeholder="Coupon code" maxLength={40} value={coupon} onChange={(e) => setCoupon(e.target.value)} />
        <button type="button" className="btn ghost" disabled={cpn.busy} onClick={applyCoupon}>{cpn.busy ? '...' : 'Apply'}</button></div>
      <Notice msg={cpn.msg} />
      <p>Payment: Cash on delivery</p>
      {quote ? <p>Subtotal {money(quote.subtotal)}<br />{quote.discount > 0 && <>Discount -{money(quote.discount)}<br /></>}Shipping {money(quote.shipping)}<br /><strong>Total {money(quote.total)}</strong></p>
        : <p className="muted">{loading ? 'Calculating total...' : ''}</p>}
      {quoteErr && <p className="error">{quoteErr}</p>}
      {fieldErr && <p className="error">{fieldErr}</p>}
      <Notice msg={place.msg} />
      <button className="btn" disabled={place.busy || !quote}>{place.busy ? 'Placing order...' : 'Place order'}</button>
    </form>
  )
}
