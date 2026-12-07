import React from 'react'
import { useStore } from '../store.jsx'
export default function About() { const { settings: s } = useStore(); return <div className="narrow"><h1>About {s.store_name}</h1><p style={{ whiteSpace: 'pre-wrap' }}>{s.about_text}</p></div> }
