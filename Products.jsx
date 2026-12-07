import React, { useState } from 'react'
import { supabase, uploadImage } from '../supabase'
import { useStore } from '../store.jsx'
import { useAsync, useAction } from '../lib/hooks'
import { isHttpsUrl } from '../lib/errors'
import { invalidate } from '../lib/cache'
import Notice, { Loading, ErrorBox, Pager } from '../components/Notice.jsx'

const PAGE = 20
const empty = { name: '', description: '', price: 0, compare_at_price: '', category_id: '', images: [], featured: false, active: true }

function validate(e, variants) {
  if (!e.name.trim() || e.name.length > 200) return 'Name is required (200 characters max).'
  if (e.description.length > 5000) return 'Description is too long.'
  const price = Number(e.price); if (!Number.isFinite(price) || price < 0 || price > 10000000) return 'Enter a valid price.'
  if (e.compare_at_price !== '' && e.compare_at_price != null) { const c = Number(e.compare_at_price); if (!Number.isFinite(c) || c < 0) return 'Enter a valid compare-at price.' }
  if (variants.length === 0) return 'Add at least one size/color variant.'
  const seen = new Set()
  for (const v of variants) {
    if (!v.size.trim() || !v.color.trim() || v.size.length > 40 || v.color.length > 40) return 'Every variant needs a size and a color (40 characters max).'
    if (!Number.isInteger(Number(v.stock)) || Number(v.stock) < 0 || Number(v.stock) > 1000000) return 'Stock must be a whole number, 0 or more.'
    const k = `${v.size.trim().toLowerCase()}|${v.color.trim().toLowerCase()}`; if (seen.has(k)) return `Duplicate variant: ${v.size} / ${v.color}.`; seen.add(k)
  }
  return ''
}

export default function Products() {
  const { money } = useStore()
  const [page, setPage] = useState(1); const [search, setSearch] = useState(''); const [q, setQ] = useState('')
  const list = useAsync(async () => {
    let query = supabase.from('products').select('*, categories(name)', { count: 'exact' }).order('created_at', { ascending: false })
    if (q) query = query.ilike('name', `%${q.replace(/[%_\\]/g, '')}%`)
    const { data, error, count } = await query.range((page - 1) * PAGE, page * PAGE - 1)
    if (error) throw error
    return { rows: data, count: count || 0 }
  }, [page, q])
  const cats = useAsync(async () => { const { data, error } = await supabase.from('categories').select('*').order('sort_order'); if (error) throw error; return data }, [])
  const [edit, setEdit] = useState(null); const [variants, setVariants] = useState([]); const [loadingEdit, setLoadingEdit] = useState(false)
  const act = useAction(); const del = useAction(); const upl = useAction()

  const open = async (p) => {
    act.setMsg(null)
    if (!p) { setEdit({ ...empty }); setVariants([{ size: 'M', color: 'Black', stock: 10 }]); return }
    setLoadingEdit(true)
    const { data, error } = await supabase.from('product_variants').select('*').eq('product_id', p.id).order('size')
    setLoadingEdit(false)
    if (error) return del.setMsg({ type: 'error', text: 'Could not load this product.' })
    setEdit({ ...p }); setVariants(data || [])
  }
  const upd = (k, v) => setEdit({ ...edit, [k]: v })
  const setVar = (i, k, v) => setVariants(variants.map((x, j) => (j === i ? { ...x, [k]: v } : x)))
  const addImages = (files) => upl.run(async () => {
    const urls = []; for (const f of files) urls.push(await uploadImage(f))
    setEdit((cur) => ({ ...cur, images: [...(cur.images || []), ...urls] }))
  })
  const save = () => act.run(async () => {
    const problem = validate(edit, variants); if (problem) throw Object.assign(new Error(problem), { code: 'P0001' })
    // One call saves the product and its variants together: all or nothing (admin_save_product).
    const product = { id: edit.id || undefined, name: edit.name.trim(), description: edit.description, price: Number(edit.price),
      compare_at_price: edit.compare_at_price === '' || edit.compare_at_price == null ? null : Number(edit.compare_at_price),
      category_id: edit.category_id || null, images: edit.images || [], featured: edit.featured, active: edit.active }
    const vs = variants.map((v) => ({ id: v.id || undefined, size: v.size.trim(), color: v.color.trim(), stock: Number(v.stock) }))
    const { error } = await supabase.rpc('admin_save_product', { p_product: product, p_variants: vs })
    if (error) throw error
    invalidate(); setEdit(null); list.reload()
  }, 'Saved.')
  const remove = (p) => { if (!confirm(`Delete "${p.name}"? Past orders keep their history.`)) return
    del.run(async () => { const { error } = await supabase.rpc('admin_delete_product', { p_product: p.id }); if (error) throw error; invalidate(); list.reload() }, 'Product deleted.') }

  if (edit) return (
    <div className="form">
      <h1>{edit.id ? 'Edit product' : 'New product'}</h1>
      <label>Name</label><input maxLength={200} value={edit.name} onChange={(e) => upd('name', e.target.value)} />
      <label>Description</label><textarea rows={4} maxLength={5000} value={edit.description} onChange={(e) => upd('description', e.target.value)} />
      <div className="row">
        <div><label>Price</label><input type="number" min="0" step="0.01" value={edit.price} onChange={(e) => upd('price', e.target.value)} /></div>
        <div><label>Compare-at price (optional)</label><input type="number" min="0" step="0.01" value={edit.compare_at_price ?? ''} onChange={(e) => upd('compare_at_price', e.target.value)} /></div>
        <div><label>Category</label><select value={edit.category_id || ''} onChange={(e) => upd('category_id', e.target.value)}><option value="">None</option>{(cats.data || []).map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}</select></div>
      </div>
      <label><input type="checkbox" checked={edit.featured} onChange={(e) => upd('featured', e.target.checked)} /> Featured on home page</label>
      <label><input type="checkbox" checked={edit.active} onChange={(e) => upd('active', e.target.checked)} /> Visible in store</label>
      <label>Images</label>
      <div className="thumbs">{(edit.images || []).map((u, i) => <div key={i} className="thumbbox"><img src={u} alt="" /><button type="button" className="link" onClick={() => upd('images', edit.images.filter((_, j) => j !== i))}>remove</button></div>)}</div>
      <input type="file" accept="image/jpeg,image/png,image/webp,image/gif" multiple disabled={upl.busy} onChange={(e) => { addImages([...e.target.files]); e.target.value = '' }} />
      {upl.busy && <p className="muted">Uploading...</p>}<Notice msg={upl.msg} />
      <input placeholder="...or paste an https image URL and press Enter" onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); const v = e.target.value.trim()
        if (!isHttpsUrl(v)) return act.setMsg({ type: 'error', text: 'Image URL must start with https://' })
        upd('images', [...(edit.images || []), v]); e.target.value = '' } }} />
      <label>Variants (size / color / stock)</label>
      {variants.map((v, i) => (
        <div className="row" key={v.id || i}>
          <input value={v.size} maxLength={40} onChange={(e) => setVar(i, 'size', e.target.value)} placeholder="Size" />
          <input value={v.color} maxLength={40} onChange={(e) => setVar(i, 'color', e.target.value)} placeholder="Color" />
          <input type="number" min="0" step="1" value={v.stock} onChange={(e) => setVar(i, 'stock', e.target.value)} placeholder="Stock" />
          <button type="button" className="link" onClick={() => setVariants(variants.filter((_, j) => j !== i))}>Remove</button>
        </div>
      ))}
      <button type="button" className="btn ghost" onClick={() => setVariants([...variants, { size: '', color: '', stock: 0 }])}>+ Add variant</button>
      <Notice msg={act.msg} />
      <div className="row"><button className="btn" disabled={act.busy || upl.busy} onClick={save}>{act.busy ? 'Saving...' : 'Save'}</button><button className="btn ghost" disabled={act.busy} onClick={() => setEdit(null)}>Cancel</button></div>
    </div>
  )
  return (
    <>
      <div className="row between"><h1>Products</h1><button className="btn" onClick={() => open(null)}>+ New product</button></div>
      <div className="row"><input placeholder="Search by name" value={search} maxLength={60} onChange={(e) => setSearch(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter') { setPage(1); setQ(search.trim()) } }} />
        <button className="btn ghost" onClick={() => { setPage(1); setQ(search.trim()) }}>Search</button></div>
      <Notice msg={del.msg} /><ErrorBox error={list.error} onRetry={list.reload} />
      {(list.loading || loadingEdit) && <Loading />}
      {list.data && (list.data.rows.length === 0 ? <p className="muted">No products found.</p> :
        <table><thead><tr><th></th><th>Name</th><th>Category</th><th>Price</th><th>Status</th><th></th></tr></thead>
          <tbody>{list.data.rows.map((p) => (
            <tr key={p.id}><td>{p.images?.[0] && <img className="mini" src={p.images[0]} alt="" />}</td><td>{p.name}</td><td>{p.categories?.name}</td><td>{money(p.price)}</td>
              <td>{p.active ? 'Visible' : 'Hidden'}{p.featured ? ' · Featured' : ''}</td>
              <td><button className="link" onClick={() => open(p)}>Edit</button> <button className="link" disabled={del.busy} onClick={() => remove(p)}>Delete</button></td></tr>))}</tbody></table>)}
      {list.data && <Pager page={page} pageSize={PAGE} total={list.data.count} onPage={setPage} />}
    </>
  )
}
