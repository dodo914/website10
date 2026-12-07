// Tiny in-memory cache so the same query is not repeated on every page change.
const store = new Map()
export async function cached(key, fn, ttlMs = 60000) {
  const hit = store.get(key)
  if (hit && Date.now() - hit.t < ttlMs) return hit.v
  const v = await fn()
  store.set(key, { t: Date.now(), v })
  return v
}
export const invalidate = (prefix = '') => { for (const k of [...store.keys()]) if (k.startsWith(prefix)) store.delete(k) }
