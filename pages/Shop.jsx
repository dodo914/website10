import React from 'react'
import { useSearchParams } from 'react-router-dom'
import { supabase } from '../supabase'
import { cached } from '../lib/cache'
import { useAsync } from '../lib/hooks'
import ProductCard from '../components/ProductCard.jsx'
import { Loading, ErrorBox, Pager } from '../components/Notice.jsx'

const PAGE = 12
export default function Shop() {
  const [params, setParams] = useSearchParams()
  const cat = params.get('cat') || ''; const q = (params.get('q') || '').slice(0, 60); const sort = params.get('sort') || 'new'
  const page = Math.max(1, parseInt(params.get('page') || '1', 10) || 1)
  const cats = useAsync(() => cached('cats', async () => { const { data, error } = await supabase.from('categories').select('*').eq('active', true).order('sort_order'); if (error) throw error; return data }, 60000), [])
  const list = useAsync(async () => {
    let query = supabase.from('products').select('*', { count: 'exact' }).eq('active', true)
    if (cat) {
      const c = (cats.data || []).find((x) => x.slug === cat)
      if (!c) return cats.loading ? null : { rows: [], count: 0 }
      query = query.eq('category_id', c.id)
    }
    if (q) query = query.ilike('name', `%${q.replace(/[%_\\]/g, '')}%`)
    query = sort === 'low' ? query.order('price') : sort === 'high' ? query.order('price', { ascending: false }) : query.order('created_at', { ascending: false })
    const { data, error, count } = await query.range((page - 1) * PAGE, page * PAGE - 1)
    if (error) throw error
    return { rows: data, count: count || 0 }
  }, [cat, q, sort, page, cats.data])
  const set = (k, v) => { const n = new URLSearchParams(params); v ? n.set(k, v) : n.delete(k); if (k !== 'page') n.delete('page'); setParams(n) }
  return (
    <>
      <h1>Shop</h1>
      <div className="filters">
        <input placeholder="Search..." maxLength={60} defaultValue={q} onKeyDown={(e) => e.key === 'Enter' && set('q', e.target.value.trim())} />
        <select value={cat} onChange={(e) => set('cat', e.target.value)}><option value="">All categories</option>
          {(cats.data || []).map((c) => <option key={c.id} value={c.slug}>{c.name}</option>)}</select>
        <select value={sort} onChange={(e) => set('sort', e.target.value)}>
          <option value="new">Newest</option><option value="low">Price: low to high</option><option value="high">Price: high to low</option></select>
      </div>
      <ErrorBox error={list.error} onRetry={list.reload} />
      {list.loading && !list.data ? <Loading /> : list.data && (list.data.rows.length === 0 ? <p>No products found.</p> :
        <><div className="grid">{list.data.rows.map((p) => <ProductCard key={p.id} p={p} />)}</div>
          <Pager page={page} pageSize={PAGE} total={list.data.count} onPage={(p) => set('page', String(p))} /></>)}
    </>
  )
}
