import React, { useState } from 'react'
import { Link, Outlet, NavLink } from 'react-router-dom'
import { useStore } from '../store.jsx'
import { supabase } from '../supabase'
import SocialIcon from './SocialIcon.jsx'

const platforms = ['instagram','facebook','tiktok','youtube','x','whatsapp','snapchat','telegram']
export default function Layout() {
  const { settings: s, settingsError, cartCount, session, isAdmin } = useStore()
  const [menuOpen, setMenuOpen] = useState(false)
  const socials = Array.isArray(s.social_links) ? s.social_links : platforms.filter((p) => s[p]).map((platform) => ({ platform, url: s[platform] }))
  const close = () => setMenuOpen(false)
  return <>
    {s.announcement && <div className="announce">{s.announcement}</div>}
    <header className="header">
      <button className="menu-toggle" aria-label={menuOpen ? 'Close menu' : 'Open menu'} aria-expanded={menuOpen} onClick={() => setMenuOpen(!menuOpen)}><span/><span/><span/></button>
      <Link to="/" className="logo" onClick={close}>{s.store_name || 'Website'}</Link>
      <nav className={menuOpen ? 'nav-open' : ''}>
        <NavLink to="/shop" onClick={close}>Shop</NavLink><NavLink to="/about" onClick={close}>About</NavLink>
        <NavLink to="/returns" onClick={close}>Returns & Exchanges</NavLink>
        {isAdmin && <NavLink to="/admin" onClick={close}>Admin</NavLink>}
        {session ? <NavLink to="/account" onClick={close}>Account</NavLink> : <NavLink to="/login" onClick={close}>Login</NavLink>}
        <NavLink to="/cart" className="cartlink" onClick={close}>Cart <span className="badge">{cartCount}</span></NavLink>
      </nav>
      {menuOpen && <button className="nav-scrim" aria-label="Close menu" onClick={close}/>}
    </header>
    <main className="container">{settingsError && <p className="error">{settingsError}</p>}<Outlet /></main>
    <footer className="footer">
      <div className="footer-grid">
        <section><h3>{s.store_name || 'Website'}</h3><p>{s.footer_text}</p></section>
        <section><h4>Explore</h4><Link to="/shop">Shop</Link><Link to="/about">About us</Link><Link to="/returns">Returns & exchanges</Link><Link to="/account">My account</Link><Link to="/cart">Shopping cart</Link></section>
        <section><h4>Contact</h4>{s.contact_phone && <a href={`tel:${s.contact_phone}`}>{s.contact_phone}</a>}{s.contact_email && <a href={`mailto:${s.contact_email}`}>{s.contact_email}</a>}</section>
      </div>
      {socials.length > 0 && <div className="social-links" aria-label="Social media">{socials.filter((x) => x && platforms.includes(x.platform) && /^https:\/\//i.test(x.url || '')).map((x, i) => <a key={`${x.platform}-${i}`} href={x.url} target="_blank" rel="noopener noreferrer" aria-label={x.platform}><SocialIcon platform={x.platform}/></a>)}</div>}
      <div className="footer-bottom">© {new Date().getFullYear()} {s.store_name || 'Website'}. All rights reserved.</div>
      {session && <button className="link" onClick={() => supabase.auth.signOut()}>Sign out</button>}
    </footer>
  </>
}
