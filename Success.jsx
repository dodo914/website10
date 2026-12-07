import React from 'react'
import { useParams, Link } from 'react-router-dom'
export default function Success() {
  const { num } = useParams()
  return <div className="narrow center"><h1>Thank you!</h1><p>Your order <strong>#{num}</strong> was received. We will contact you to confirm.</p><Link className="btn" to="/shop">Keep shopping</Link></div>
}
