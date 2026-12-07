# Website: clothing store (React + Vite + Supabase, no Express)

One standalone store for one client. Cash on delivery only. Backend, auth, database and image storage are all Supabase.

## Setup
1. Create a Supabase project.
2. Run the migrations (see docs/MIGRATION.md): 001, 002 (optional sample data), 003, 004, 005 and 006.
3. Copy `.env.example` to `.env`; fill the Project URL and the public anon key (Settings > API). Never put a service_role key or any SMTP secret here.
4. `npm install`, then `npm run dev`.
5. Create the FIRST account on /login. It becomes the admin automatically (intentional). Do this before sharing the site.
6. Email verification and password reset codes: follow docs/BREVO_SMTP_SETUP.md (needs your Brevo and Supabase dashboards).
7. Deploy on Vercel with the same two env vars. `vercel.json` makes page refresh and direct links work.

## Commands
`npm run build` builds. `npm test` runs the SQL/RLS tests (in-memory Postgres via PGlite) and the helper tests. `npm run test:concurrency` runs race-condition tests on a real local Postgres (needs `pip install pgserver psycopg2-binary`).

## Admin can change
Products (images, variants, stock, sale price, featured, hide), categories, orders (guarded status flow; cancel before shipment only; undelivered parcel return), returns and exchanges (customer request page with optional private photo, approve, receive, restock, refund record), social profile links, coupons (percent, expiry, max uses, minimum order), users (promote/demote), site settings (name, colors, hero, announcement, shipping, contact, footer, about).

See docs/CHANGES.md for what changed and docs/KNOWN_ISSUES.md for what is still open.
