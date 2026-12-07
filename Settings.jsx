import React, { useEffect, useState } from 'react'
import { supabase, uploadImage } from '../supabase'
import { useStore } from '../store.jsx'
import { useAction } from '../lib/hooks'
import { isHttpsUrl } from '../lib/errors'
import { invalidate } from '../lib/cache'
import Notice from '../components/Notice.jsx'

const PLATFORMS = ['instagram','facebook','tiktok','youtube','x','whatsapp','snapchat','telegram']
const FIELDS = [
  ['store_name', 'Store name', 'text', 60], ['tagline', 'Tagline', 'text', 120], ['announcement', 'Announcement bar (empty to hide)', 'text', 160],
  ['hero_title', 'Hero title', 'text', 100], ['hero_subtitle', 'Hero subtitle', 'text', 200], ['hero_button', 'Hero button text', 'text', 30],
  ['currency', 'Currency label', 'text', 8], ['shipping_fee', 'Shipping fee', 'number'], ['free_shipping_over', 'Free shipping over (0 = never)', 'number'], ['return_window_days', 'Return window (days after delivery)', 'number'],
  ['primary_color', 'Primary color', 'color'], ['accent_color', 'Accent color', 'color'], ['background_color', 'Background color', 'color'],
  ['contact_phone', 'Phone', 'text', 30], ['contact_email', 'Email', 'text', 120],
  ['footer_text', 'Footer text', 'text', 200], ['about_text', 'About page text', 'area', 3000],
]
export default function Settings() {
  const { settings, loadSettings } = useStore(); const [v, setV] = useState({ ...settings, social_links: Array.isArray(settings.social_links) ? settings.social_links : ['instagram','facebook'].filter((p) => settings[p]).map((platform) => ({ platform, url: settings[platform] })) }); const act = useAction(); const upl = useAction()
  useEffect(() => { setV((cur) => ({ ...cur, ...settings, social_links: Array.isArray(settings.social_links) ? settings.social_links : (['instagram','facebook'].filter((p) => settings[p]).map((platform) => ({ platform, url: settings[platform] }))) })) }, [settings])
  const bad = (t) => Object.assign(new Error(t), { code: 'P0001' })
  const save = () => act.run(async () => {
    const rows = []
    for (const [k, label, type, max] of FIELDS) {
      let val = v[k] ?? ''
      if (type === 'number') { val = Number(val); const cap = { shipping_fee: 100000, free_shipping_over: 10000000, return_window_days: 365 }[k] || 1000000
        if (!Number.isFinite(val) || val < 0 || val > cap || Math.abs(val * 100 - Math.round(val * 100)) > 1e-6 || (k === 'return_window_days' && !Number.isInteger(val))) throw bad(`${label}: enter a number from 0 to ${cap}${k === 'return_window_days' ? ' (whole days)' : ''}.`) }
      else if (type === 'color') { if (!/^#[0-9a-fA-F]{6}$/.test(val)) throw bad(`${label}: use a color like #112233.`) }
      else if (type === 'url') { if (val && !isHttpsUrl(val)) throw bad(`${label}: must start with https://`) }
      else if (String(val).length > max) throw bad(`${label}: too long (${max} characters max).`)
      rows.push({ key: k, value: val })
    }
    if (v.hero_image && !isHttpsUrl(v.hero_image)) throw bad('Hero image must be an https URL.')
    rows.push({ key: 'hero_image', value: v.hero_image || '' })
    const socials = (v.social_links || []).filter((x) => x?.platform && x?.url?.trim())
    if (socials.length > 12 || socials.some((x) => !PLATFORMS.includes(x.platform) || !isHttpsUrl(x.url.trim()) || x.url.trim().length > 500)) throw bad('Social links must use a supported platform and a valid HTTPS URL (maximum 12).')
    rows.push({ key: 'social_links', value: socials.map((x) => ({ platform: x.platform, url: x.url.trim() })) })
    const { error } = await supabase.from('site_settings').upsert(rows); if (error) throw error
    invalidate(); await loadSettings(true)
  }, 'Settings saved.')
  return (
    <div className="form">
      <h1>Site settings</h1>
      <label>Hero image</label>
      {v.hero_image && <img className="mini wide" src={v.hero_image} alt="" />}
      <input type="file" accept="image/jpeg,image/png,image/webp,image/gif" disabled={upl.busy} onChange={(e) => { const f = e.target.files[0]; if (f) upl.run(async () => setV({ ...v, hero_image: await uploadImage(f) })) }} />
      <Notice msg={upl.msg} />
      {FIELDS.map(([k, label, type, max]) => (
        <div key={k}><label>{label}</label>
          {type === 'area' ? <textarea rows={4} maxLength={max} value={v[k] ?? ''} onChange={(e) => setV({ ...v, [k]: e.target.value })} />
            : <input type={type === 'number' ? 'number' : type === 'color' ? 'color' : 'text'} min={type === 'number' ? 0 : undefined} maxLength={max} value={v[k] ?? ''} onChange={(e) => setV({ ...v, [k]: e.target.value })} />}</div>))}
      <section className="social-editor"><h2>Social media links</h2><p className="muted">Add up to 12 profiles. Only valid HTTPS links are displayed in the footer.</p>
        {(v.social_links || []).map((item, index) => <div className="social-edit-row" key={index}><select aria-label="Social platform" value={item.platform} onChange={(e) => setV({ ...v, social_links: v.social_links.map((x, i) => i === index ? { ...x, platform: e.target.value } : x) })}>{PLATFORMS.map((p) => <option key={p} value={p}>{p === 'x' ? 'X' : p[0].toUpperCase() + p.slice(1)}</option>)}</select><input type="url" maxLength={500} placeholder="https://..." value={item.url} onChange={(e) => setV({ ...v, social_links: v.social_links.map((x, i) => i === index ? { ...x, url: e.target.value } : x) })} /><button type="button" className="link" onClick={() => setV({ ...v, social_links: v.social_links.filter((_, i) => i !== index) })}>Remove</button></div>)}
        <button type="button" className="btn ghost" disabled={(v.social_links || []).length >= 12} onClick={() => setV({ ...v, social_links: [...(v.social_links || []), { platform: 'instagram', url: '' }] })}>Add social profile</button></section>
      <Notice msg={act.msg} />
      <button className="btn" disabled={act.busy || upl.busy} onClick={save}>{act.busy ? 'Saving...' : 'Save settings'}</button>
    </div>
  )
}
