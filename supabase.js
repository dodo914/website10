import { createClient } from '@supabase/supabase-js'

const url = import.meta.env.VITE_SUPABASE_URL
const key = import.meta.env.VITE_SUPABASE_ANON_KEY   // the public anon key only. Never put a service_role key or SMTP secret here.
export const configured = Boolean(url && key)
export const supabase = createClient(url || 'https://missing.invalid', key || 'missing', {
  auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true },
})

const IMG_TYPES = ['image/jpeg', 'image/png', 'image/webp', 'image/gif']
export async function uploadImage(file) {
  if (!IMG_TYPES.includes(file.type)) throw new Error('Only JPG, PNG, WebP or GIF images are allowed.')
  if (file.size > 5 * 1024 * 1024) throw new Error('Image is too large (5 MB max).')
  const ext = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp', 'image/gif': 'gif' }[file.type]
  const path = `${Date.now()}-${Math.random().toString(36).slice(2)}.${ext}`
  const { error } = await supabase.storage.from('store-images').upload(path, file, { contentType: file.type })
  if (error) throw error
  return supabase.storage.from('store-images').getPublicUrl(path).data.publicUrl
}
export const slugify = (s) => s.toLowerCase().trim().replace(/[^a-z0-9\u0600-\u06ff]+/g, '-').replace(/^-|-$/g, '') || 'item'
