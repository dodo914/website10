import React from 'react'

const paths = {
  instagram: <><rect x="3" y="3" width="18" height="18" rx="5"/><circle cx="12" cy="12" r="4"/><circle cx="17.5" cy="6.5" r=".8" fill="currentColor" stroke="none"/></>,
  facebook: <path d="M14 8h3V4h-3c-3 0-5 2-5 5v2H6v4h3v5h4v-5h3l1-4h-4V9c0-.7.3-1 1-1Z"/>,
  tiktok: <path d="M14 3v11.2a3.2 3.2 0 1 1-3-3.2M14 3c.5 3 2.2 4.8 5 5"/>,
  youtube: <><rect x="2.5" y="5" width="19" height="14" rx="4"/><path d="m10 9 5 3-5 3z"/></>,
  x: <path d="m4 4 16 16M20 4 4 20"/>,
  whatsapp: <><path d="M20 11.5a8 8 0 0 1-11.8 7L4 20l1.5-4A8 8 0 1 1 20 11.5Z"/><path d="M9 8.5c.5 2 2 3.5 4.5 4.5l1-1 2 1c-.5 2-2 2.5-3 2-3-1-5.5-3.5-6-6-.2-1 0-2 1.5-2.5z"/></>,
  snapchat: <><path d="M12 3c-3 0-4.5 2-4.5 5v3c-.7.5-1.5.7-2.5.7.2 1 1.2 1.5 2.5 1.5-.2 1.5-1.5 2.5-3 3 .5 1 2 1.2 3 1 1 1.5 2.5 2 4.5 2s3.5-.5 4.5-2c1 .2 2.5 0 3-1-1.5-.5-2.8-1.5-3-3 1.3 0 2.3-.5 2.5-1.5-1 0-1.8-.2-2.5-.7V8c0-3-1.5-5-4.5-5Z"/></>,
  telegram: <path d="m3 11 18-7-5 17-4-6-4 3 1-5 9-6-11 5z"/>,
}
const labels = { instagram:'Instagram', facebook:'Facebook', tiktok:'TikTok', youtube:'YouTube', x:'X', whatsapp:'WhatsApp', snapchat:'Snapchat', telegram:'Telegram' }
export default function SocialIcon({ platform, size = 20 }) {
  return <svg aria-label={labels[platform] || 'Social media'} role="img" width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">{paths[platform] || null}</svg>
}
