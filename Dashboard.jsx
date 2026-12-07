import React from 'react'
import { supabase } from '../supabase'
import { useAsync } from '../lib/hooks'
import { useStore } from '../store.jsx'
import { Loading, ErrorBox } from '../components/Notice.jsx'

export default function Dashboard() {
  const { money } = useStore()
  const { data: st, error, loading, reload } = useAsync(async () => {
    const { data, error } = await supabase.rpc('admin_dashboard_stats'); if (error) throw error; return data
  }, [])
  if (loading) return <Loading />
  if (error) return <ErrorBox error={error} onRetry={reload} />
  return (
    <>
      <h1>Dashboard</h1>
      <div className="stats">
        <div className="panel"><div className="muted">Orders</div><h2>{st.orders}</h2></div>
        <div className="panel" title="Sum of order totals (shipping included) for every order that is not cancelled"><div className="muted">Total non-cancelled order value</div><h2>{money(st.non_cancelled_order_value)}</h2></div>
        <div className="panel" title="Pending + confirmed + shipped orders: not delivered yet"><div className="muted">Open order value</div><h2>{money(st.open_order_value)}</h2></div>
        <div className="panel" title="Delivered orders. Cash on delivery is collected at delivery."><div className="muted">Delivered order value</div><h2>{money(st.delivered_order_value)}</h2></div>
        <div className="panel" title="Refunds recorded on completed returns. Shipping is never refunded."><div className="muted">Refunds recorded</div><h2>{money(st.refunds_total)}</h2></div>
        <div className="panel" title="Delivered order value minus refunds"><div className="muted">Net collected</div><h2>{money(st.net_collected)}</h2></div>
        <div className="panel"><div className="muted">Open returns</div><h2>{st.open_returns}</h2></div>
        <div className="panel"><div className="muted">Pending</div><h2>{st.pending}</h2></div>
        <div className="panel"><div className="muted">Products</div><h2>{st.products}</h2></div>
        <div className="panel"><div className="muted">Low stock variants</div><h2>{st.low_stock}</h2></div>
      </div>
      <h2>Recent orders</h2>
      {st.recent.length === 0 ? <p className="muted">No orders yet.</p> :
        <table><tbody>{st.recent.map((o) => <tr key={o.id}><td>#{o.order_number}</td><td>{o.customer_name}</td><td>{money(o.total)}</td><td><span className={'status ' + o.status}>{o.status}</span></td></tr>)}</tbody></table>}
    </>
  )
}
