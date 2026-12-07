import React from 'react'
import { Navigate, useLocation } from 'react-router-dom'
import { useStore } from '../store.jsx'
import { Loading } from './Notice.jsx'
export default function RequireAuth({ children }) {
  const { session, authReady } = useStore(); const loc = useLocation()
  if (!authReady) return <Loading />
  if (!session) return <Navigate to="/login" state={{ from: loc.pathname }} replace />
  return children
}
