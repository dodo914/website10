import React from 'react'
import { Link } from 'react-router-dom'
import { useStore } from '../store.jsx'

export default function ProductCard({ p }) {
  const { money } = useStore()
  const sale = p.compare_at_price && p.compare_at_price > p.price
  return (
    <Link to={`/product/${p.slug}`} className="card">
      <div className="imgwrap">{p.images?.[0] ? <img src={p.images[0]} alt={p.name} loading="lazy" /> : <div className="noimg" />}
        {sale && <span className="sale">Sale</span>}</div>
      <div className="cardbody"><div>{p.name}</div>
        <div><strong>{money(p.price)}</strong> {sale && <s className="muted">{money(p.compare_at_price)}</s>}</div></div>
    </Link>
  )
}
