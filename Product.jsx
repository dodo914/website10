import React, { useState } from 'react'
import { useParams, useNavigate, Link } from 'react-router-dom'
import { supabase } from '../supabase'
import { useAsync } from '../lib/hooks'
import { useStore } from '../store.jsx'
import { Loading, ErrorBox } from '../components/Notice.jsx'

export default function Product() {
  const { slug } = useParams(); const nav = useNavigate(); const { addToCart, money } = useStore()
  const { data, error, loading, reload } = useAsync(async () => {
    const { data: p, error: e } = await supabase.from('products').select('*').eq('slug', slug).eq('active', true).maybeSingle()
    if (e) throw e
    if (!p) return { missing: true }
    const v = await supabase.rpc('get_product_variants', { p_product: p.id })
    if (v.error) throw v.error
    return { p, variants: v.data || [] }
  }, [slug])
  const [img, setImg] = useState(0); const [size, setSize] = useState(''); const [color, setColor] = useState(''); const [qty, setQty] = useState(1); const [err, setErr] = useState(''); const [added, setAdded] = useState(false)
  if (loading) return <Loading />
  if (error) return <ErrorBox error={error} onRetry={reload} />
  if (data.missing) return <div className="center"><h1>Product not found</h1><Link className="btn" to="/shop">Back to shop</Link></div>
  const { p, variants } = data
  const sizes = [...new Set(variants.map((v) => v.size))]
  const colors = [...new Set(variants.filter((v) => !size || v.size === size).map((v) => v.color))]
  const chosen = variants.find((v) => v.size === size && v.color === color)
  const add = (go) => {
    if (!chosen) return setErr('Choose a size and color.')
    if (chosen.max_qty < 1) return setErr('Out of stock.')
    const q = Math.min(Math.max(1, qty), chosen.max_qty)
    addToCart({ variant_id: chosen.id, product_id: p.id, name: p.name, slug: p.slug, image: p.images?.[0], size: chosen.size, color: chosen.color, price: p.price, quantity: q, maxQty: chosen.max_qty })
    setErr(''); setAdded(true); setTimeout(() => setAdded(false), 2000); if (go) nav('/cart')
  }
  return (
    <div className="pdp">
      <div>
        <div className="imgwrap big">{p.images?.[img] && <img src={p.images[img]} alt={p.name} />}</div>
        <div className="thumbs">{(p.images || []).map((u, i) => <img key={i} src={u} alt="" onClick={() => setImg(i)} className={i === img ? 'on' : ''} />)}</div>
      </div>
      <div>
        <h1>{p.name}</h1>
        <p className="price">{money(p.price)} {p.compare_at_price > p.price && <s className="muted">{money(p.compare_at_price)}</s>}</p>
        <p style={{ whiteSpace: 'pre-wrap' }}>{p.description}</p>
        <label>Size</label>
        <div className="opts">{sizes.map((x) => <button key={x} className={'opt' + (x === size ? ' on' : '')} onClick={() => { setSize(x); setColor(''); setQty(1) }}>{x}</button>)}</div>
        <label>Color</label>
        <div className="opts">{colors.map((x) => {
          const v = variants.find((y) => y.size === size && y.color === x)
          return <button key={x} disabled={!size || (v && v.max_qty < 1)} className={'opt' + (x === color ? ' on' : '')} onClick={() => { setColor(x); setQty(1) }}>{x}</button>
        })}</div>
        {!size && <p className="muted">Pick a size first.</p>}
        {chosen && <p className="muted">{chosen.status === 'out' ? 'Out of stock' : chosen.status === 'low' ? `Only ${chosen.max_qty} left` : 'In stock'}</p>}
        <label>Quantity</label>
        <input type="number" min="1" max={chosen?.max_qty || 10} value={qty} onChange={(e) => setQty(Math.max(1, Math.floor(+e.target.value) || 1))} style={{ width: 80 }} />
        {err && <p className="error">{err}</p>}{added && <p className="success">Added to cart.</p>}
        <div className="row"><button className="btn" onClick={() => add(false)}>Add to cart</button>
          <button className="btn ghost" onClick={() => add(true)}>Buy now</button></div>
      </div>
    </div>
  )
}
