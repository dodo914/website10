-- 003: security hardening, server-side orders/inventory, safe cancellation.
-- Safe to re-run. Does not modify 001/002 and never deletes data.
-- Run in the Supabase SQL editor AFTER 001 and 002.

-- Guard: 003 must not run again after 004 (it would put the old functions back next to the new ones).
do $$ begin
  if to_regclass('public.return_requests') is not null then
    raise exception 'Migration 004 is already installed. Do not re-run 003. If you need to repair the database, run 004 again (it is safe to re-run).';
  end if;
end $$;

------------------------------------------------------------------ columns
alter table public.orders  add column if not exists stock_restored boolean not null default false;
alter table public.orders  add column if not exists cancelled_at timestamptz;
alter table public.coupons add column if not exists expires_at timestamptz;
alter table public.coupons add column if not exists max_uses int;
alter table public.coupons add column if not exists used_count int not null default 0;
alter table public.coupons add column if not exists min_subtotal numeric(10,2) not null default 0;

-- Existing rows are left alone (NOT VALID); new/changed rows must satisfy these.
do $$ begin
  alter table public.products add constraint products_sane check (length(name) between 1 and 200 and price <= 10000000 and length(description) <= 5000) not valid;
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.product_variants add constraint variants_sane check (stock <= 1000000 and length(size) <= 40 and length(color) <= 40) not valid;
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.coupons add constraint coupons_sane check (code ~ '^[A-Za-z0-9_-]{2,40}$' and (max_uses is null or max_uses > 0) and min_subtotal >= 0) not valid;
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.categories add constraint categories_sane check (length(name) between 1 and 80) not valid;
exception when duplicate_object then null; end $$;

------------------------------------------------------------------ helper functions
create or replace function public.is_admin() returns boolean
language sql security definer stable set search_path = '' as $$
  select exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.role = 'admin');
$$;

-- First account becomes admin (intentional, approved decision). Advisory lock stops two
-- simultaneous first sign-ups from both becoming admin.
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock(727001);
  insert into public.profiles (id, email, full_name, role)
  values (new.id, new.email, left(coalesce(new.raw_user_meta_data->>'full_name', ''), 100),
    case when exists (select 1 from public.profiles where role = 'admin') then 'customer' else 'admin' end)
  on conflict (id) do nothing;
  return new;
end $$;

-- The store can never end up with zero admins.
create or replace function public._guard_last_admin() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (tg_op = 'DELETE' and old.role = 'admin') or (tg_op = 'UPDATE' and old.role = 'admin' and new.role <> 'admin') then
    if not exists (select 1 from public.profiles where role = 'admin' and id <> old.id) then
      raise exception 'Cannot remove the last admin' using errcode = 'P0001';
    end if;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $$;
drop trigger if exists guard_last_admin on public.profiles;
create trigger guard_last_admin before update or delete on public.profiles
  for each row execute function public._guard_last_admin();

create or replace function public._setting_num(p_key text, p_default numeric) returns numeric
language sql stable security definer set search_path = '' as $$
  select coalesce((select case when (value #>> '{}') ~ '^[0-9]+(\.[0-9]+)?$' then (value #>> '{}')::numeric end
                   from public.site_settings where key = p_key), p_default);
$$;

-- Validates the cart JSON shape and merges duplicate variants (sum), sorted by id so
-- row locks are always taken in the same order (no deadlocks).
create or replace function public._normalize_items(p_items jsonb)
returns table (variant_id uuid, quantity int)
language plpgsql stable set search_path = '' as $$
declare it jsonb;
begin
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    raise exception 'Invalid cart' using errcode = 'P0001';
  end if;
  if jsonb_array_length(p_items) < 1 then raise exception 'Your cart is empty' using errcode = 'P0001'; end if;
  if jsonb_array_length(p_items) > 50 then raise exception 'Too many items in cart' using errcode = 'P0001'; end if;
  for it in select * from jsonb_array_elements(p_items) loop
    if not coalesce(
         jsonb_typeof(it) = 'object'
         and jsonb_typeof(it -> 'variant_id') = 'string'
         and jsonb_typeof(it -> 'quantity') = 'number'
         and (it ->> 'variant_id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
         and (it ->> 'quantity') ~ '^[0-9]{1,3}$', false) then
      raise exception 'Invalid cart item' using errcode = 'P0001';
    end if;
  end loop;
  return query
    select (e ->> 'variant_id')::uuid, sum((e ->> 'quantity')::int)::int
    from jsonb_array_elements(p_items) e group by 1 order by 1;
end $$;

-- Single source of truth for prices, stock checks, coupon and shipping. Frontend never computes money.
create or replace function public._price_cart(p_items jsonb, p_coupon text, p_lock boolean)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  r record; v record; cc record;
  lines jsonb := '[]'::jsonb; sub numeric := 0; disc numeric := 0; ship numeric := 0;
  pct int := 0; v_code text := upper(trim(coalesce(p_coupon, '')));
  fee numeric; free_over numeric;
begin
  for r in select * from public._normalize_items(p_items) loop
    if r.quantity is null or r.quantity < 1 or r.quantity > 20 then
      raise exception 'Quantity must be between 1 and 20' using errcode = 'P0001';
    end if;
    if p_lock then
      select pv.id, pv.size, pv.color, pv.stock, p.id as pid, p.name, p.price into v
      from public.product_variants pv join public.products p on p.id = pv.product_id
      where pv.id = r.variant_id and p.active for update of pv;
    else
      select pv.id, pv.size, pv.color, pv.stock, p.id as pid, p.name, p.price into v
      from public.product_variants pv join public.products p on p.id = pv.product_id
      where pv.id = r.variant_id and p.active;
    end if;
    if not found then raise exception 'An item in your cart is no longer available' using errcode = 'P0001'; end if;
    if v.stock < r.quantity then
      raise exception 'Not enough stock for % (% / %)', v.name, v.size, v.color using errcode = 'P0001';
    end if;
    sub := sub + v.price * r.quantity;
    lines := lines || jsonb_build_object('variant_id', v.id, 'product_id', v.pid, 'name', v.name,
      'size', v.size, 'color', v.color, 'price', v.price, 'quantity', r.quantity);
  end loop;

  if v_code <> '' then
    if p_lock then
      select * into cc from public.coupons where upper(coupons.code) = v_code and active
        and (expires_at is null or expires_at > now()) and (max_uses is null or used_count < max_uses) for update;
    else
      select * into cc from public.coupons where upper(coupons.code) = v_code and active
        and (expires_at is null or expires_at > now()) and (max_uses is null or used_count < max_uses);
    end if;
    if not found then raise exception 'Invalid or expired coupon' using errcode = 'P0001'; end if;
    if sub < cc.min_subtotal then raise exception 'Coupon needs a higher order total' using errcode = 'P0001'; end if;
    pct := cc.percent_off;
  end if;

  disc := round(sub * pct / 100.0, 2);
  fee := public._setting_num('shipping_fee', 0);
  free_over := public._setting_num('free_shipping_over', 0);
  ship := fee;
  if free_over > 0 and (sub - disc) >= free_over then ship := 0; end if;
  return jsonb_build_object('lines', lines, 'subtotal', sub, 'discount', disc, 'shipping', ship,
    'total', sub - disc + ship, 'coupon_code', case when pct > 0 then v_code else null end, 'percent', pct);
end $$;

------------------------------------------------------------------ public RPCs
drop function if exists public.validate_coupon(text);
drop function if exists public.place_order(text, text, text, text, text, text, text, jsonb);

-- Read-only price quote for the cart/checkout pages.
create or replace function public.quote_cart(p_items jsonb, p_coupon text default '')
returns jsonb language plpgsql security definer stable set search_path = '' as $$
begin
  return public._price_cart(p_items, p_coupon, false);
end $$;

-- Public variant availability WITHOUT exact inventory (capped at 10).
create or replace function public.get_product_variants(p_product uuid)
returns table (id uuid, size text, color text, max_qty int, status text)
language sql security definer stable set search_path = '' as $$
  select pv.id, pv.size, pv.color, least(pv.stock, 10)::int,
         case when pv.stock <= 0 then 'out' when pv.stock <= 5 then 'low' else 'in' end
  from public.product_variants pv join public.products p on p.id = pv.product_id
  where pv.product_id = p_product and p.active
  order by pv.size, pv.color;
$$;

create or replace function public.place_order(
  p_name text, p_email text, p_phone text, p_address text, p_city text, p_notes text,
  p_coupon text, p_items jsonb
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  nm text := regexp_replace(trim(coalesce(p_name, '')), '[[:cntrl:]]', '', 'g');
  em text := lower(trim(coalesce(p_email, '')));
  ph text := trim(coalesce(p_phone, ''));
  ad text := regexp_replace(trim(coalesce(p_address, '')), '[[:cntrl:]]', ' ', 'g');
  ct text := regexp_replace(trim(coalesce(p_city, '')), '[[:cntrl:]]', '', 'g');
  nt text := regexp_replace(trim(coalesce(p_notes, '')), '[[:cntrl:]]', ' ', 'g');
  priced jsonb; oid uuid; onum bigint; l jsonb; uid uuid := (select auth.uid());
begin
  if length(nm) < 2 or length(nm) > 100 then raise exception 'Please enter your full name' using errcode = 'P0001'; end if;
  if ph !~ '^\+?[0-9][0-9 ()-]{6,19}$' then raise exception 'Please enter a valid phone number' using errcode = 'P0001'; end if;
  if em <> '' and (length(em) > 254 or em !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$') then
    raise exception 'Please enter a valid email' using errcode = 'P0001'; end if;
  if length(ad) < 5 or length(ad) > 300 then raise exception 'Please enter your full address' using errcode = 'P0001'; end if;
  if length(ct) < 2 or length(ct) > 80 then raise exception 'Please enter your city' using errcode = 'P0001'; end if;
  if length(nt) > 500 then raise exception 'Notes are too long (500 characters max)' using errcode = 'P0001'; end if;

  -- basic abuse limit for anonymous spam
  if (select count(*) from public.orders o where o.created_at > now() - interval '1 hour'
        and (o.phone = ph or (uid is not null and o.user_id = uid))) >= 5 then
    raise exception 'Too many orders. Please try again later' using errcode = 'P0001';
  end if;

  priced := public._price_cart(p_items, p_coupon, true);   -- locks variants, checks stock, coupon, totals

  insert into public.orders (user_id, customer_name, email, phone, address, city, notes,
      subtotal, discount, shipping, total, coupon_code)
  values (uid, nm, nullif(em, ''), ph, ad, ct, nullif(nt, ''),
      (priced ->> 'subtotal')::numeric, (priced ->> 'discount')::numeric, (priced ->> 'shipping')::numeric,
      (priced ->> 'total')::numeric, priced ->> 'coupon_code')
  returning id, order_number into oid, onum;

  for l in select * from jsonb_array_elements(priced -> 'lines') loop
    update public.product_variants set stock = stock - (l ->> 'quantity')::int
      where id = (l ->> 'variant_id')::uuid and stock >= (l ->> 'quantity')::int;
    if not found then raise exception 'Not enough stock' using errcode = 'P0001'; end if;
    insert into public.order_items (order_id, product_id, variant_id, name, size, color, price, quantity)
    values (oid, (l ->> 'product_id')::uuid, (l ->> 'variant_id')::uuid, l ->> 'name', l ->> 'size', l ->> 'color',
            (l ->> 'price')::numeric, (l ->> 'quantity')::int);
  end loop;

  if priced ->> 'coupon_code' is not null then
    update public.coupons set used_count = used_count + 1 where upper(code) = priced ->> 'coupon_code';
  end if;
  return jsonb_build_object('order_number', onum, 'total', (priced ->> 'total')::numeric);
end $$;

-- One secure place for status changes + stock restore. p_admin=false means "customer cancelling own order".
create or replace function public._change_order_status(p_order uuid, p_status text, p_admin boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o record; ok boolean; i record; uid uuid := (select auth.uid());
begin
  if p_status not in ('pending', 'confirmed', 'shipped', 'delivered', 'cancelled') then
    raise exception 'Invalid status' using errcode = 'P0001'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found or (not p_admin and (uid is null or o.user_id is distinct from uid)) then
    raise exception 'Order not found' using errcode = 'P0001'; end if;
  if o.status = p_status then
    return jsonb_build_object('order_id', o.id, 'status', o.status, 'changed', false);
  end if;
  ok := (o.status = 'pending'   and p_status in ('confirmed', 'cancelled'))
     or (o.status = 'confirmed' and p_status in ('shipped', 'cancelled'))
     or (o.status = 'shipped'   and p_status in ('delivered', 'cancelled'));
  if not p_admin then ok := (o.status = 'pending' and p_status = 'cancelled'); end if;
  if not ok then
    raise exception 'Cannot change order from % to %', o.status, p_status using errcode = 'P0001'; end if;

  if p_status = 'cancelled' and not o.stock_restored then
    for i in select oi.variant_id, sum(oi.quantity)::int as qty from public.order_items oi
             where oi.order_id = o.id and oi.variant_id is not null group by 1 order by 1 loop
      update public.product_variants set stock = stock + i.qty where id = i.variant_id;
    end loop;
    update public.orders set stock_restored = true where id = o.id;
  end if;
  update public.orders set status = p_status,
         cancelled_at = case when p_status = 'cancelled' then now() else cancelled_at end
   where id = o.id;
  return jsonb_build_object('order_id', o.id, 'status', p_status, 'changed', true);
end $$;

create or replace function public.admin_set_order_status(p_order uuid, p_status text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Not authorized' using errcode = '42501'; end if;
  return public._change_order_status(p_order, p_status, true);
end $$;

create or replace function public.cancel_my_order(p_order uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if (select auth.uid()) is null then raise exception 'Please log in' using errcode = '42501'; end if;
  return public._change_order_status(p_order, 'cancelled', false);
end $$;

create or replace function public.admin_set_role(p_user uuid, p_role text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Not authorized' using errcode = '42501'; end if;
  if p_role not in ('customer', 'admin') then raise exception 'Invalid role' using errcode = 'P0001'; end if;
  update public.profiles set role = p_role where id = p_user;
  if not found then raise exception 'User not found' using errcode = 'P0001'; end if;
end $$;

create or replace function public.admin_dashboard_stats()
returns jsonb language plpgsql security definer stable set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Not authorized' using errcode = '42501'; end if;
  return jsonb_build_object(
    'orders', (select count(*) from public.orders),
    'revenue', (select coalesce(sum(total), 0) from public.orders where status <> 'cancelled'),
    'pending', (select count(*) from public.orders where status = 'pending'),
    'products', (select count(*) from public.products),
    'low_stock', (select count(*) from public.product_variants v join public.products p on p.id = v.product_id
                  where v.stock < 5 and p.active),
    'recent', (select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) from (
        select id, order_number, customer_name, total, status, created_at
        from public.orders order by created_at desc limit 8) x));
end $$;

------------------------------------------------------------------ RLS policies (rebuilt)
drop function if exists public.my_role() cascade;
do $$ declare pol record; begin
  -- Only this store's own tables. Policies on any other table in your project are left alone.
  for pol in select schemaname, tablename, policyname from pg_policies
             where schemaname = 'public'
               and tablename in ('profiles', 'site_settings', 'categories', 'products', 'product_variants',
                                 'coupons', 'orders', 'order_items') loop
    execute format('drop policy %I on %I.%I', pol.policyname, pol.schemaname, pol.tablename);
  end loop;
end $$;

alter table public.profiles enable row level security;
alter table public.site_settings enable row level security;
alter table public.categories enable row level security;
alter table public.products enable row level security;
alter table public.product_variants enable row level security;
alter table public.coupons enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;

create policy profiles_select on public.profiles for select to authenticated
  using (id = (select auth.uid()) or public.is_admin());
create policy profiles_update_own on public.profiles for update to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));   -- only full_name/phone are grantable below

create policy settings_read on public.site_settings for select to anon, authenticated using (true);
create policy settings_admin_ins on public.site_settings for insert to authenticated with check (public.is_admin());
create policy settings_admin_upd on public.site_settings for update to authenticated using (public.is_admin()) with check (public.is_admin());
create policy settings_admin_del on public.site_settings for delete to authenticated using (public.is_admin());

create policy categories_read on public.categories for select to anon, authenticated using (active or public.is_admin());
create policy categories_admin_ins on public.categories for insert to authenticated with check (public.is_admin());
create policy categories_admin_upd on public.categories for update to authenticated using (public.is_admin()) with check (public.is_admin());
create policy categories_admin_del on public.categories for delete to authenticated using (public.is_admin());

create policy products_read on public.products for select to anon, authenticated using (active or public.is_admin());
create policy products_admin_ins on public.products for insert to authenticated with check (public.is_admin());
create policy products_admin_upd on public.products for update to authenticated using (public.is_admin()) with check (public.is_admin());
create policy products_admin_del on public.products for delete to authenticated using (public.is_admin());

-- Variants (inventory) are admin-only. Shoppers use get_product_variants().
create policy variants_admin_sel on public.product_variants for select to authenticated using (public.is_admin());
create policy variants_admin_ins on public.product_variants for insert to authenticated with check (public.is_admin());
create policy variants_admin_upd on public.product_variants for update to authenticated using (public.is_admin()) with check (public.is_admin());
create policy variants_admin_del on public.product_variants for delete to authenticated using (public.is_admin());

create policy coupons_admin_sel on public.coupons for select to authenticated using (public.is_admin());
create policy coupons_admin_ins on public.coupons for insert to authenticated with check (public.is_admin());
create policy coupons_admin_upd on public.coupons for update to authenticated using (public.is_admin()) with check (public.is_admin());
create policy coupons_admin_del on public.coupons for delete to authenticated using (public.is_admin());

-- Orders: read-only for clients. All writes go through the RPCs above.
create policy orders_select on public.orders for select to authenticated
  using (user_id = (select auth.uid()) or public.is_admin());
create policy order_items_select on public.order_items for select to authenticated
  using (public.is_admin() or exists (select 1 from public.orders o where o.id = order_id and o.user_id = (select auth.uid())));

------------------------------------------------------------------ table privileges (least privilege)
revoke all on all tables in schema public from anon, authenticated;
grant select on public.categories, public.products, public.site_settings to anon, authenticated;
grant select on public.profiles, public.orders, public.order_items to authenticated;
grant update (full_name, phone) on public.profiles to authenticated;      -- role and email are NOT client-writable
grant select, insert, update, delete on public.categories, public.products, public.product_variants,
      public.coupons, public.site_settings to authenticated;               -- RLS restricts these writes to admins

------------------------------------------------------------------ function privileges
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.is_admin() to anon, authenticated;
grant execute on function public.quote_cart(jsonb, text) to anon, authenticated;
grant execute on function public.get_product_variants(uuid) to anon, authenticated;
grant execute on function public.place_order(text, text, text, text, text, text, text, jsonb) to anon, authenticated;
grant execute on function public.cancel_my_order(uuid) to authenticated;
grant execute on function public.admin_set_order_status(uuid, text) to authenticated;
grant execute on function public.admin_set_role(uuid, text) to authenticated;
grant execute on function public.admin_dashboard_stats() to authenticated;

------------------------------------------------------------------ storage
update storage.buckets set file_size_limit = 5242880,
  allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp', 'image/gif'] where id = 'store-images';
drop policy if exists "images public read" on storage.objects;
drop policy if exists "images admin write" on storage.objects;
drop policy if exists "images admin update" on storage.objects;
drop policy if exists "images admin delete" on storage.objects;
drop policy if exists store_images_admin_select on storage.objects;
drop policy if exists store_images_admin_insert on storage.objects;
drop policy if exists store_images_admin_update on storage.objects;
drop policy if exists store_images_admin_delete on storage.objects;
-- The bucket is public, so image URLs work without a SELECT policy; this stops anonymous listing.
create policy store_images_admin_select on storage.objects for select to authenticated
  using (bucket_id = 'store-images' and public.is_admin());
create policy store_images_admin_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'store-images' and public.is_admin());
create policy store_images_admin_update on storage.objects for update to authenticated
  using (bucket_id = 'store-images' and public.is_admin()) with check (bucket_id = 'store-images' and public.is_admin());
create policy store_images_admin_delete on storage.objects for delete to authenticated
  using (bucket_id = 'store-images' and public.is_admin());
