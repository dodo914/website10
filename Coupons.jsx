import React, { useState } from 'react'
import { supabase } from '../supabase'
import { useAsync, useAction } from '../lib/hooks'
import { useStore } from '../store.jsx'
import Notice, { Loading, ErrorBox } from '../components/Notice.jsx'

const blank = { code: '', pct: 10, expires: '', max: '', min: '' }
export default function Coupons() {
  const { money } = useStore()
  const list = useAsync(async () => { const { data, error } = await supabase.from('coupons').select('*').order('code'); if (error) throw error; return data }, [])
  const [f, setF] = useState(blank); const act = useAction()
  const bad = (t) => Object.assign(new Error(t), { code: 'P0001' })
  const add = () => act.run(async () => {
    const code = f.code.trim().toUpperCase(); const pct = Number(f.pct)
    if (!/^[A-Z0-9_-]{2,40}$/.test(code)) throw bad('Code: 2 to 40 letters, numbers, - or _.')
    if (!Number.isInteger(pct) || pct < 1 || pct > 100) throw bad('Discount must be a whole number from 1 to 100.')
    if (f.max !== '' && (!Number.isInteger(Number(f.max)) || Number(f.max) < 1)) throw bad('Max uses must be a whole number, 1 or more.')
    if (f.min !== '' && (!(Number(f.min) >= 0))) throw bad('Minimum order must be 0 or more.')
    const { error } = await supabase.from('coupons').insert({ code, percent_off: pct, expires_at: f.expires ? new Date(f.expires + 'T23:59:59').toISOString() : null,
      max_uses: f.max === '' ? null : Number(f.max), min_subtotal: f.min === '' ? 0 : Number(f.min) })
    if (error) throw error
    setF(blank); list.reload()
  }, 'Coupon added.')
  const patch = (c, p) => act.run(async () => { const { error } = await supabase.from('coupons').update(p).eq('code', c.code); if (error) throw error; list.reload() })
  const del = (c) => { if (confirm(`Delete ${c.code}?`)) act.run(async () => { const { error } = await supabase.from('coupons').delete().eq('code', c.code); if (error) throw error; list.reload() }, 'Deleted.') }
  return (
    <>
      <h1>Coupons</h1>
      <div className="row">
        <input placeholder="CODE" maxLength={40} value={f.code} onChange={(e) => setF({ ...f, code: e.target.value })} />
        <input type="number" min="1" max="100" value={f.pct} onChange={(e) => setF({ ...f, pct: e.target.value })} style={{ width: 80 }} title="Percent off" />%
        <input type="date" value={f.expires} onChange={(e) => setF({ ...f, expires: e.target.value })} title="Expires (optional)" />
        <input type="number" min="1" placeholder="Max uses" value={f.max} onChange={(e) => setF({ ...f, max: e.target.value })} style={{ width: 100 }} />
        <input type="number" min="0" placeholder="Min order" value={f.min} onChange={(e) => setF({ ...f, min: e.target.value })} style={{ width: 100 }} />
        <button className="btn" disabled={act.busy} onClick={add}>Add</button>
      </div>
      <Notice msg={act.msg} />{list.loading && <Loading />}<ErrorBox error={list.error} onRetry={list.reload} />
      {list.data && (list.data.length === 0 ? <p className="muted">No coupons yet.</p> :
        <table><thead><tr><th>Code</th><th>Off</th><th>Used</th><th>Expires</th><th>Min order</th><th></th><th></th></tr></thead><tbody>{list.data.map((c) => (
          <tr key={c.code}><td>{c.code}</td><td>{c.percent_off}%</td><td>{c.used_count}{c.max_uses ? ` / ${c.max_uses}` : ''}</td>
            <td>{c.expires_at ? new Date(c.expires_at).toLocaleDateString() : '-'}</td><td>{Number(c.min_subtotal) > 0 ? money(c.min_subtotal) : '-'}</td>
            <td><label><input type="checkbox" checked={c.active} onChange={(e) => patch(c, { active: e.target.checked })} /> Active</label></td>
            <td><button className="link" disabled={act.busy} onClick={() => del(c)}>Delete</button></td></tr>))}</tbody></table>)}
    </>
  )
}
