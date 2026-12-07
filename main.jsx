import React from 'react'
import { createRoot } from 'react-dom/client'
import { BrowserRouter } from 'react-router-dom'
import App from './App.jsx'
import { StoreProvider } from './store.jsx'
import ErrorBoundary from './components/ErrorBoundary.jsx'
import { configured } from './supabase'
import './styles.css'

createRoot(document.getElementById('root')).render(
  configured ? (
    <ErrorBoundary><BrowserRouter><StoreProvider><App /></StoreProvider></BrowserRouter></ErrorBoundary>
  ) : (
    <div className="narrow center" style={{ padding: 40 }}><h1>Setup needed</h1>
      <p>Set VITE_SUPABASE_URL and VITE_SUPABASE_ANON_KEY (see .env.example), then restart.</p></div>
  )
)
