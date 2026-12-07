import React from 'react'
import { NavLink, Outlet, Link } from 'react-router-dom'
import { useStore } from '../store.jsx'
import { Loading } from '../components/Notice.jsx'

// UI gate only. The real protection is Row Level Security and admin-only SQL functions in the database.
export default function AdminLayout() {
  const { session, authReady, isAdmin, settings } = useStore()
  if (!authReady) return <Loading />
  if (!session) return <div className="narrow center"><h1>Admin</h1><p>Please log in first.</p><Link className="btn" to="/login" state={{ from: '/admin' }}>Login</Link></div>
  if (!isAdmin) return <div className="narrow center"><h1>No access</h1><p>This account is not an admin.</p><Link to="/">Back to store</Link></div>
  return (
    <div className="admin">
      <aside>
        <div className="logo">{settings.store_name} admin</div>
        {[['', 'Dashboard'], ['products', 'Products'], ['categories', 'Categories'], ['orders', 'Orders'], ['returns', 'Returns'], ['coupons', 'Coupons'], ['users', 'Users'], ['settings', 'Site settings']]
          .map(([p, l]) => <NavLink key={p} end={p === ''} to={`/admin/${p}`}>{l}</NavLink>)}
        <Link to="/">View store</Link>
      </aside>
      <section className="adminmain"><Outlet /></section>
    </div>
  )
}
