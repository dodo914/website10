import React from 'react'
import { supabase } from '../supabase'
import { useStore } from '../store.jsx'
import { useAsync, useAction } from '../lib/hooks'
import Notice, { Loading, ErrorBox } from '../components/Notice.jsx'

export default function Users() {
  const { session } = useStore()
  const list = useAsync(async () => { const { data, error } = await supabase.from('profiles').select('*').order('created_at', { ascending: false }).limit(200); if (error) throw error; return data }, [])
  const act = useAction()
  const setRole = (u, role) => { if (!confirm(`${role === 'admin' ? 'Give admin access to' : 'Remove admin access from'} ${u.email}?`)) return
    act.run(async () => { const { error } = await supabase.rpc('admin_set_role', { p_user: u.id, p_role: role }); if (error) throw error; list.reload() }, 'Role updated.') }
  return (
    <>
      <h1>Users</h1><Notice msg={act.msg} />{list.loading && <Loading />}<ErrorBox error={list.error} onRetry={list.reload} />
      {list.data && <table><tbody>{list.data.map((u) => (
        <tr key={u.id}><td>{u.email}</td><td>{u.full_name}</td><td>{u.role}</td>
          <td>{u.id !== session.user.id && <button className="link" disabled={act.busy} onClick={() => setRole(u, u.role === 'admin' ? 'customer' : 'admin')}>{u.role === 'admin' ? 'Remove admin' : 'Make admin'}</button>}</td></tr>))}</tbody></table>}
    </>
  )
}
