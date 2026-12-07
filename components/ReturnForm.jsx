import React, { useState } from 'react'
import { supabase } from '../supabase'
import { useAsync, useAction } from '../lib/hooks'
import Notice from './Notice.jsx'

const allowed = ['image/jpeg', 'image/png', 'image/webp']
export default function ReturnForm({ order, admin = false, orderNumber, phone, onDone }) {
  const [kind, setKind] = useState('return'); const [reason, setReason] = useState('')
  const [qty, setQty] = useState({}); const [swap, setSwap] = useState({}); const [photo, setPhoto] = useState(null)
  const act = useAction()
  const items = (order.order_items || []).filter((i) => i.quantity - (i.returned_qty || 0) > 0)
  const opts = useAsync(async () => {
    const out = {}
    for (const i of items) if (Array.isArray(i.variants)) out[i.id] = i.variants
    for (const pid of [...new Set(items.filter((i) => !Array.isArray(i.variants)).map((i) => i.product_id).filter(Boolean))]) {
      const { data, error } = await supabase.rpc('get_product_variants', { p_product: pid }); if (error) throw error; out[pid] = data
    }
    return out
  }, [order.id])
  const bad = (t) => Object.assign(new Error(t), { code: 'P0001' })
  const submit = () => act.run(async () => {
    const chosen = items.filter((i) => Number(qty[i.id]) > 0)
    if (!chosen.length) throw bad('Choose at least one item and a quantity.')
    if (reason.trim().length < 3) throw bad('Please tell us the reason.')
    if (photo && (!allowed.includes(photo.type) || photo.size > 5 * 1024 * 1024)) throw bad('Photo must be JPG, PNG or WebP and no larger than 5 MB.')
    const payload = chosen.map((i) => {
      const row = { order_item_id: i.id, quantity: Number(qty[i.id]) }
      if (kind === 'exchange') { if (!swap[i.id]) throw bad(`Choose the size/color you want instead of ${i.name}.`); row.exchange_variant_id = swap[i.id] }
      return row
    })
    let evidencePath = null
    if (photo && !admin) {
      const ext = ({ 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp' })[photo.type]
      evidencePath = `${(await supabase.auth.getUser()).data.user.id}/${crypto.randomUUID()}.${ext}`
      const { error } = await supabase.storage.from('return-evidence').upload(evidencePath, photo, { contentType: photo.type, upsert: false })
      if (error) throw error
    }
    try {
      const fn = admin ? 'admin_create_return' : (orderNumber && phone ? 'submit_my_return_request' : 'request_return')
      const args = admin || !orderNumber || !phone
        ? { p_order: order.id, p_kind: kind, p_reason: reason.trim(), p_items: payload }
        : { p_order_number: orderNumber, p_phone: phone, p_kind: kind, p_reason: reason.trim(), p_items: payload, p_evidence_path: evidencePath }
      const { error } = await supabase.rpc(fn, args)
      if (error) throw error
    } catch (e) {
      if (evidencePath) await supabase.storage.from('return-evidence').remove([evidencePath]).catch(() => {})
      throw e
    }
    setPhoto(null); onDone && onDone()
  }, 'Request sent.')
  return <div className="panel return-form">
    <strong>{admin ? 'Record a return or exchange' : 'Return or exchange items'}</strong>
    <div className="row"><label><input type="radio" checked={kind === 'return'} onChange={() => setKind('return')} /> Return (refund)</label><label><input type="radio" checked={kind === 'exchange'} onChange={() => setKind('exchange')} /> Exchange (another size/color, same price)</label></div>
    {items.length === 0 && <p className="muted">No items in this order are currently eligible for a new return or exchange.</p>}
    {items.map((i) => {
      const left = i.quantity - (i.returned_qty || 0)
      return <div className="row return-item" key={i.id}><span className="return-item-name">{i.name} ({i.size}/{i.color})</span>
        <select aria-label={`Quantity for ${i.name}`} value={qty[i.id] || 0} onChange={(e) => setQty({ ...qty, [i.id]: e.target.value })}>{Array.from({ length: left + 1 }, (_, n) => <option key={n} value={n}>{n}</option>)}</select>
        {kind === 'exchange' && Number(qty[i.id]) > 0 && <select aria-label={`Replacement for ${i.name}`} value={swap[i.id] || ''} onChange={(e) => setSwap({ ...swap, [i.id]: e.target.value })}><option value="">Replace with...</option>{(opts.data?.[i.id] || opts.data?.[i.product_id] || []).map((v) => <option key={v.id} value={v.id} disabled={v.status === 'out' || v.available === false}>{v.size} / {v.color}{v.status === 'out' || v.available === false ? ' (sold out)' : ''}</option>)}</select>}
      </div>
    })}
    <label>Reason</label><textarea rows={3} maxLength={500} placeholder="Tell us why you want to return or exchange these items" value={reason} onChange={(e) => setReason(e.target.value)} />
    {!admin && orderNumber && phone && <div className="evidence-upload"><label>Photo (optional, JPG/PNG/WebP, up to 5 MB)</label><input type="file" accept="image/jpeg,image/png,image/webp" onChange={(e) => setPhoto(e.target.files?.[0] || null)} />{photo && <span className="muted">Selected: {photo.name}</span>}</div>}
    <Notice msg={act.msg} /><button className="btn" disabled={act.busy || items.length === 0} onClick={submit}>{act.busy ? 'Sending...' : 'Send request'}</button>
  </div>
}
