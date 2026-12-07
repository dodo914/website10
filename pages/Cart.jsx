import React from 'react'
import { Link } from 'react-router-dom'
import { useStore } from '../store.jsx'
import { useQuote } from '../lib/useQuote'

export default function Cart() {
  const { cart, cartPayload, setQty, removeItem, money } = useStore()
  const { quote, error, loading } = useQuote(cartPayload, '')
  if (!cart.length) return <><h1>Your cart</h1><p>Your cart is empty.</p><Link className="btn" to="/shop">Continue shopping</Link></>
  const price = (id, fallback) => quote?.lines.find((l) => l.variant_id === id)?.price ?? fallback
  return (
    <>
      <h1>Your cart</h1>
      {cart.map((i) => (
        <div className="cartrow" key={i.variant_id}>
          {i.image && <img src={i.image} alt="" />}
          <div style={{ flex: 1 }}><Link to={`/product/${i.slug}`}>{i.name}</Link><div className="muted">{i.size} / {i.color}</div><div>{money(price(i.variant_id, i.price))}</div></div>
          <input type="number" min="1" max={i.maxQty || 20} value={i.quantity} onChange={(e) => setQty(i.variant_id, +e.target.value)} style={{ width: 70 }} />
          <button className="link" onClick={() => removeItem(i.variant_id)}>Remove</button>
        </div>
      ))}
      {error && <p className="error">{error}</p>}
      {quote && <h3>Subtotal: {money(quote.subtotal)}</h3>}
      {loading && !quote && <p className="muted">Checking prices...</p>}
      <p className="muted">Shipping and discounts are calculated at checkout.</p>
      <Link className="btn" to="/checkout" aria-disabled={!!error}>Checkout</Link>
    </>
  )
}
