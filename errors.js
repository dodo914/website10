// Turns raw Supabase/network errors into messages that are safe and useful to show.
// Database errors raised on purpose by our SQL use code P0001 and carry a safe, human message.
// Anything else is logged to the console and replaced by a generic text (no SQL details leak to the UI).
const AUTH = [
  [/invalid login credentials/i, 'Wrong email or password.'],
  [/email not confirmed/i, 'Please verify your email first. We can send you a new code.'],
  [/user already registered|already been registered/i, 'This email already has an account. Try logging in.'],
  [/token has expired|otp.*expired|invalid.*(token|otp)|expired or is invalid/i, 'The code is wrong or has expired. Request a new one.'],
  [/rate limit|too many|security purposes|after \d+ seconds/i, 'Too many attempts. Please wait a minute and try again.'],
  [/password should be at least|weak password|password is too short/i, 'Password is too weak. Use at least 8 characters with letters and numbers.'],
  [/different from the old password/i, 'Your new password must be different from the old one.'],
  [/unable to validate email|invalid format|invalid email/i, 'Please enter a valid email address.'],
  [/signups? not allowed|signup is disabled/i, 'Sign up is currently disabled.'],
  [/session.*missing|not authenticated|jwt/i, 'Your session ended. Please log in again.'],
]
export function friendlyError(err, fallback = 'Something went wrong. Please try again.') {
  if (!err) return ''
  const msg = String(err.message || err)
  if (err.code === 'P0001') return msg
  if (/failed to fetch|networkerror|network request failed|load failed/i.test(msg)) return 'Network problem. Check your connection and try again.'
  for (const [re, text] of AUTH) if (re.test(msg)) return text
  if (err.code === '42501' || /permission denied|row-level security|not authorized/i.test(msg)) return 'You do not have permission to do that.'
  if (err.code === '23505') return 'That value already exists. Choose a different one.'
  if (err.code === '23503') return 'This item is used elsewhere and cannot be changed that way.'
  if (err.code === '23514') return 'One of the values is not allowed. Please check your input.'
  console.error(err)
  return fallback
}
export const isHttpsUrl = (u) => { try { return new URL(u).protocol === 'https:' } catch { return false } }
export const passwordProblem = (p) => (p.length < 8 ? 'Password must be at least 8 characters.' : !/[A-Za-z]/.test(p) || !/[0-9]/.test(p) ? 'Password needs letters and numbers.' : '')
export const validPhone = (p) => /^\+?[0-9][0-9 ()-]{6,19}$/.test(p.trim())
export const validEmail = (e) => e.length <= 254 && /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(e)
