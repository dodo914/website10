import React, { useState } from 'react'
import { supabase, slugify } from '../supabase'
import { useAsync, useAction } from '../lib/hooks'
import { invalidate } from '../lib/cache'
import Notice, { Loading, ErrorBox } from '../components/Notice.jsx'

export default function Categories() {
  const list = useAsync(async () => { const { data, error } = await supabase.from('categories').select('*').order('sort_order'); if (error) throw error; return data }, [])
  const [name, setName] = useState(''); const act = useAction()
  const after = () => { invalidate(); list.reload() }
  const add = () => act.run(async () => {
    const n = name.trim(); if (!n || n.length > 80) throw Object.assign(new Error('Enter a category name (80 characters max).'), { code: 'P0001' })
    const { error } = await supabase.from('categories').insert({ name: n, slug: slugify(n), sort_order: (list.data?.length || 0) + 1 }); if (error) throw error
    setName(''); after()
  }, 'Category added.')
  const patch = (c, p) => act.run(async () => { const { error } = await supabase.from('categories').update(p).eq('id', c.id); if (error) throw error; after() }, 'Saved.')
  const del = (c) => { if (confirm(`Delete "${c.name}"? Products in it become uncategorised.`)) act.run(async () => { const { error } = await supabase.from('categories').delete().eq('id', c.id); if (error) throw error; after() }, 'Deleted.') }
  return (
    <>
      <h1>Categories</h1>
      <div className="row"><input value={name} maxLength={80} onChange={(e) => setName(e.target.value)} placeholder="New category" /><button className="btn" disabled={act.busy} onClick={add}>Add</button></div>
      <Notice msg={act.msg} />
      {list.loading && <Loading />}<ErrorBox error={list.error} onRetry={list.reload} />
      {list.data && (list.data.length === 0 ? <p className="muted">No categories yet.</p> :
        <table><tbody>{list.data.map((c) => (
          <tr key={c.id}><td><input defaultValue={c.name} maxLength={80} onBlur={(e) => e.target.value.trim() && e.target.value !== c.name && patch(c, { name: e.target.value.trim() })} /></td>
            <td><input type="number" style={{ width: 70 }} defaultValue={c.sort_order} onBlur={(e) => +e.target.value !== c.sort_order && patch(c, { sort_order: Math.trunc(+e.target.value) || 0 })} /></td>
            <td><label><input type="checkbox" checked={c.active} onChange={(e) => patch(c, { active: e.target.checked })} /> Active</label></td>
            <td><button className="link" disabled={act.busy} onClick={() => del(c)}>Delete</button></td></tr>))}</tbody></table>)}
    </>
  )
}
