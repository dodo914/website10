import React from 'react'
import { Link } from 'react-router-dom'
import { supabase } from '../supabase'
import { cached } from '../lib/cache'
import { useAsync } from '../lib/hooks'
import { useStore } from '../store.jsx'
import { isHttpsUrl } from '../lib/errors'
import ProductCard from '../components/ProductCard.jsx'
import { Loading, ErrorBox } from '../components/Notice.jsx'

export default function Home() {
  const { settings: s } = useStore()
  const { data, error, loading, reload } = useAsync(() => cached('home', async () => {
    const [f, c] = await Promise.all([
      supabase.from('products').select('*').eq('active', true).eq('featured', true).limit(8),
      supabase.from('categories').select('*').eq('active', true).order('sort_order')])
    if (f.error) throw f.error; if (c.error) throw c.error
    return { featured: f.data, cats: c.data }
  }, 60000), [])
  const bg = isHttpsUrl(s.hero_image) ? `linear-gradient(#0006,#0006),url("${encodeURI(s.hero_image)}")` : undefined
  return (
    <>
      <section className="hero" style={{ backgroundImage: bg }}>
        <h1>{s.hero_title}</h1><p>{s.hero_subtitle}</p>
        <Link className="btn" to="/shop">{s.hero_button || 'Shop now'}</Link>
      </section>
      {loading && <Loading />}<ErrorBox error={error} onRetry={reload} />
      {data && <>
        <div className="chips">{data.cats.map((c) => <Link key={c.id} className="chip" to={`/shop?cat=${c.slug}`}>{c.name}</Link>)}</div>
        <h2>Featured</h2>
        {data.featured.length === 0 ? <p className="muted">No featured products yet.</p> :
          <div className="grid">{data.featured.map((p) => <ProductCard key={p.id} p={p} />)}</div>}
      </>}
    </>
  )
}
