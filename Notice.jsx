import React from 'react'
export default function Notice({ msg }) {
  if (!msg) return null
  return <p className={msg.type === 'ok' ? 'success' : 'error'} role={msg.type === 'ok' ? 'status' : 'alert'}>{msg.text}</p>
}
export const Loading = ({ text = 'Loading...' }) => <p className="muted">{text}</p>
export const ErrorBox = ({ error, onRetry }) => error ? <div className="panel"><p className="error">{error}</p>{onRetry && <button className="btn ghost" onClick={onRetry}>Try again</button>}</div> : null
export function Pager({ page, pageSize, total, onPage }) {
  const pages = Math.max(1, Math.ceil(total / pageSize))
  if (pages <= 1) return null
  return <div className="row"><button className="btn ghost" disabled={page <= 1} onClick={() => onPage(page - 1)}>Previous</button>
    <span>Page {page} of {pages}</span><button className="btn ghost" disabled={page >= pages} onClick={() => onPage(page + 1)}>Next</button></div>
}
