-- 004: second audit fixes + returns/exchanges.
-- Run AFTER 001, 002, 003. Safe to re-run. Never edits 001/002 and never deletes store data.
-- If you ever re-run 003, run this file again afterwards (003 resets privileges and some functions).
--
-- Contents
--   1. duplicate-variant pre-check + unique index
--   2. new columns / constraints
--   3. last-admin guard with advisory lock
--   4. settings validation
--   5. abuse tables, client IP helper
--   6. pricing (coupon guessing protection), quote_cart, place_order (atomic rate limits)
--   7. order status rules (no cancel after shipment), undelivered-parcel return
--   8. returns / exchanges
--   9. atomic product save / delete
--  10. dashboard metrics
--  11. RLS, privileges

------------------------------------------------------------------ 1. duplicate variants
do $$
declare n int;
begin
  select count(*) into n from (
    select 1 from public.product_variants
    group by product_id, lower(btrim(size)), lower(btrim(color)) having count(*) > 1) d;
  if n > 0 then
    raise exception 'Found % group(s) of duplicate size/color variants. Nothing was changed. Find them with: select product_id, lower(btrim(size)) s, lower(btrim(color)) c, count(*), array_agg(id) from public.product_variants group by 1,2,3 having count(*) > 1;  Merge or delete the extra rows (check order history first), then run this file again.', n;
  end if;
end $$;
create unique index if not exists product_variants_unique_idx
  on public.product_variants (product_id, lower(btrim(size)), lower(btrim(color)));

------------------------------------------------------------------ 2. columns and constraints
alter table public.orders add column if not exists delivered_at timestamptz;
alter table public.orders add column if not exists cancel_reason text;
alter table public.orders add column if not exists client_ip text;
alter table public.orders add column if not exists phone_norm text;
update public.orders set phone_norm = right(regexp_replace(phone, '[^0-9]', '', 'g'), 10) where phone_norm is null;
create index if not exists orders_created_idx on public.orders (created_at);
create index if not exists orders_phone_norm_idx on public.orders (phone_norm, created_at);
create index if not exists orders_ip_idx on public.orders (client_ip, created_at);
create index if not exists orders_user_idx on public.orders (user_id, created_at);

alter table public.order_items add column if not exists returned_qty int not null default 0;
alter table public.order_items add column if not exists refunded_amount numeric(10,2) not null default 0;
do $$ begin
  alter table public.order_items add constraint order_items_returned_ok
    check (returned_qty between 0 and quantity and refunded_amount >= 0);
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.orders add constraint orders_total_matches
    check (total = subtotal - discount + shipping and subtotal >= 0 and discount >= 0 and shipping >= 0 and discount <= subtotal) not valid;
exception when duplicate_object then null; end $$;

do $$ begin
  alter table public.profiles add constraint profiles_sane
    check (length(coalesce(full_name, '')) <= 100 and length(coalesce(phone, '')) <= 30) not valid;
exception when duplicate_object then null; end $$;

------------------------------------------------------------------ 3. last admin (advisory lock)
-- Two admins demoting each other at the same moment used to be able to both pass the EXISTS check.
-- The lock (same key as sign-up) makes the check-and-change one-at-a-time.
create or replace function public._guard_last_admin() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (tg_op = 'DELETE' and old.role = 'admin') or (tg_op = 'UPDATE' and old.role = 'admin' and new.role <> 'admin') then
    perform pg_advisory_xact_lock(727001);
    if not exists (select 1 from public.profiles where role = 'admin' and id <> old.id) then
      raise exception 'Cannot remove the last admin' using errcode = 'P0001';
    end if;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $$;

------------------------------------------------------------------ 4. settings validation
create or replace function public._validate_setting() returns trigger
language plpgsql set search_path = '' as $$
declare t text := jsonb_typeof(new.value); s text := new.value #>> '{}'; n numeric;
begin
  if new.key !~ '^[a-z0-9_]{1,60}$' then raise exception 'Invalid setting name' using errcode = 'P0001'; end if;
  if t not in ('string', 'number') then raise exception 'Setting % must be text or a number', new.key using errcode = 'P0001'; end if;
  if new.key in ('shipping_fee', 'free_shipping_over', 'return_window_days') then
    if s !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' then raise exception '% must be a number, 0 or more (max 2 decimals)', new.key using errcode = 'P0001'; end if;
    n := s::numeric;
    if new.key = 'shipping_fee' and n > 100000 then raise exception 'Shipping fee is too high' using errcode = 'P0001'; end if;
    if new.key = 'free_shipping_over' and n > 10000000 then raise exception 'Free shipping threshold is too high' using errcode = 'P0001'; end if;
    if new.key = 'return_window_days' and (n > 365 or n <> trunc(n)) then raise exception 'Return window must be a whole number of days, 0 to 365' using errcode = 'P0001'; end if;
  elsif new.key like '%\_color' then
    if s !~ '^#[0-9a-fA-F]{6}$' then raise exception '% must look like #112233', new.key using errcode = 'P0001'; end if;
  elsif new.key in ('hero_image', 'instagram', 'facebook') then
    if s <> '' and (s !~ '^https://[^[:space:]]+$' or length(s) > 1000) then raise exception '% must be an https link', new.key using errcode = 'P0001'; end if;
  else
    if length(s) > 3000 then raise exception '% is too long', new.key using errcode = 'P0001'; end if;
  end if;
  return new;
end $$;
drop trigger if exists validate_setting on public.site_settings;
create trigger validate_setting before insert or update on public.site_settings
  for each row execute function public._validate_setting();
insert into public.site_settings (key, value) values ('return_window_days', '14') on conflict (key) do nothing;

------------------------------------------------------------------ 5. abuse tables
create table if not exists public.coupon_attempts (
  id bigint generated always as identity primary key,
  actor text not null,
  created_at timestamptz not null default now()
);
create index if not exists coupon_attempts_idx on public.coupon_attempts (actor, created_at);
alter table public.coupon_attempts enable row level security;   -- no policies and no grants: functions only

-- Best-effort client IP. Behind Supabase's gateway, cf-connecting-ip is set by Cloudflare and cannot be forged by the browser.
-- With no header (direct DB connection) it is NULL and IP limits are simply skipped.
create or replace function public._client_ip() returns text
language plpgsql stable set search_path = '' as $$
declare h jsonb; ip text;
begin
  begin h := nullif(current_setting('request.headers', true), '')::jsonb; exception when others then h := null; end;
  if h is null then return null; end if;
  ip := coalesce(nullif(btrim(h ->> 'cf-connecting-ip'), ''),
                 nullif(btrim(split_part(coalesce(h ->> 'x-forwarded-for', ''), ',', 1)), ''),
                 nullif(btrim(h ->> 'x-real-ip'), ''));
  return left(ip, 64);
end $$;

-- Identities a request is counted against, sorted so advisory locks are always taken in the same order.
create or replace function public._abuse_actors() returns text[]
language sql stable set search_path = '' as $$
  select array_agg(a order by a) from (
    select 'all' as a
    union all select 'ip:' || public._client_ip() where public._client_ip() is not null
    union all select 'uid:' || (select auth.uid())::text where (select auth.uid()) is not null) x;
$$;

------------------------------------------------------------------ 6. pricing / coupons / orders
drop function if exists public.quote_cart(jsonb, text);

-- Never raises for a coupon problem (a raise would roll back the failed-attempt log).
-- Every coupon failure returns the same generic text, so the response does not say whether a code exists.
create or replace function public._price_cart(p_items jsonb, p_coupon text, p_lock boolean)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  r record; v record; cc record;
  lines jsonb := '[]'::jsonb; sub numeric := 0; disc numeric := 0; ship numeric := 0;
  pct int := 0; v_code text := upper(btrim(coalesce(p_coupon, '')));
  fee numeric; free_over numeric;
  c_valid boolean := null; c_err text := null; actors text[]; a text; blocked boolean := false; found_cc boolean := false;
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
    actors := public._abuse_actors();
    foreach a in array actors loop perform pg_advisory_xact_lock(hashtextextended('coupon:' || a, 0)); end loop;
    -- limits: 8 failed codes per IP / per signed-in user per 15 min, 300 failed codes for the whole shop per hour
    select exists (select 1 from unnest(actors) x where x <> 'all'
                   and (select count(*) from public.coupon_attempts ca where ca.actor = x and ca.created_at > now() - interval '15 minutes') >= 8)
        or (select count(*) from public.coupon_attempts ca where ca.actor = 'all' and ca.created_at > now() - interval '1 hour') >= 300
      into blocked;
    if blocked then
      c_valid := false; c_err := 'Too many coupon attempts. Please try again later.';
    else
      if length(v_code) <= 40 then
        if p_lock then
          select * into cc from public.coupons where upper(coupons.code) = v_code and active
            and (expires_at is null or expires_at > now()) and (max_uses is null or used_count < max_uses) for update;
        else
          select * into cc from public.coupons where upper(coupons.code) = v_code and active
            and (expires_at is null or expires_at > now()) and (max_uses is null or used_count < max_uses);
        end if;
        found_cc := found and sub >= cc.min_subtotal;
      end if;
      if found_cc then
        c_valid := true; pct := cc.percent_off;
      else
        c_valid := false; c_err := 'This coupon can''t be applied to this order.';
        insert into public.coupon_attempts (actor) select unnest(actors);
        delete from public.coupon_attempts where created_at < now() - interval '2 days';
      end if;
    end if;
  end if;

  disc := round(sub * pct / 100.0, 2);
  fee := public._setting_num('shipping_fee', 0);
  free_over := public._setting_num('free_shipping_over', 0);
  ship := fee;
  if free_over > 0 and (sub - disc) >= free_over then ship := 0; end if;
  return jsonb_build_object('lines', lines, 'subtotal', sub, 'discount', disc, 'shipping', ship,
    'total', sub - disc + ship, 'coupon_code', case when pct > 0 then v_code else null end, 'percent', pct,
    'coupon_valid', c_valid, 'coupon_error', c_err);
end $$;

create or replace function public.quote_cart(p_items jsonb, p_coupon text default '')
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  return public._price_cart(p_items, p_coupon, false);
end $$;

drop function if exists public.place_order(text, text, text, text, text, text, text, jsonb);
create or replace function public.place_order(
  p_name text, p_email text, p_phone text, p_address text, p_city text, p_notes text,
  p_coupon text, p_items jsonb
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  nm text := regexp_replace(btrim(coalesce(p_name, '')), '[[:cntrl:]]', '', 'g');
  em text := lower(btrim(coalesce(p_email, '')));
  ph text := btrim(coalesce(p_phone, ''));
  ad text := regexp_replace(btrim(coalesce(p_address, '')), '[[:cntrl:]]', ' ', 'g');
  ct text := regexp_replace(btrim(coalesce(p_city, '')), '[[:cntrl:]]', '', 'g');
  nt text := regexp_replace(btrim(coalesce(p_notes, '')), '[[:cntrl:]]', ' ', 'g');
  digits text; pn text; ip text := public._client_ip();
  keys text[]; k text;
  priced jsonb; oid uuid; onum bigint; l jsonb; uid uuid := (select auth.uid());
begin
  if length(nm) < 2 or length(nm) > 100 then raise exception 'Please enter your full name' using errcode = 'P0001'; end if;
  digits := regexp_replace(ph, '[^0-9]', '', 'g');
  if ph !~ '^\+?[0-9][0-9 ()-]{6,19}$' or length(digits) < 7 or length(digits) > 15 then
    raise exception 'Please enter a valid phone number' using errcode = 'P0001'; end if;
  if em <> '' and (length(em) > 254 or em !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$') then
    raise exception 'Please enter a valid email' using errcode = 'P0001'; end if;
  if length(ad) < 5 or length(ad) > 300 then raise exception 'Please enter your full address' using errcode = 'P0001'; end if;
  if length(ct) < 2 or length(ct) > 80 then raise exception 'Please enter your city' using errcode = 'P0001'; end if;
  if length(nt) > 500 then raise exception 'Notes are too long (500 characters max)' using errcode = 'P0001'; end if;
  pn := right(digits, 10);   -- "+20 101 234 5678", "0101-234-5678" and "1012345678" are the same phone

  -- Order rate limits. The advisory locks make "count, then insert" one-at-a-time per key, so parallel
  -- requests cannot slip past the count. Keys are locked in sorted order (no deadlocks).
  select array_agg(x order by x) into keys from (
    select 'phone:' || pn as x
    union all select 'ip:' || ip where ip is not null
    union all select 'uid:' || uid::text where uid is not null
    union all select 'guest' where uid is null) s;
  foreach k in array keys loop perform pg_advisory_xact_lock(hashtextextended('order:' || k, 0)); end loop;
  if (select count(*) from public.orders o where o.created_at > now() - interval '1 hour' and o.phone_norm = pn) >= 5
     or (ip is not null and (select count(*) from public.orders o where o.created_at > now() - interval '1 hour' and o.client_ip = ip) >= 20)
     or (uid is not null and (select count(*) from public.orders o where o.created_at > now() - interval '1 hour' and o.user_id = uid) >= 10)
     or (uid is null and (select count(*) from public.orders o where o.created_at > now() - interval '1 hour' and o.user_id is null) >= 100)
  then raise exception 'Too many orders. Please try again later' using errcode = 'P0001'; end if;

  priced := public._price_cart(p_items, p_coupon, true);
  if btrim(coalesce(p_coupon, '')) <> '' and not coalesce((priced ->> 'coupon_valid')::boolean, false) then
    -- no raise: the failed-attempt log written by _price_cart must be kept
    return jsonb_build_object('ok', false, 'coupon_error', priced ->> 'coupon_error');
  end if;

  insert into public.orders (user_id, customer_name, email, phone, phone_norm, client_ip, address, city, notes,
      subtotal, discount, shipping, total, coupon_code)
  values (uid, nm, nullif(em, ''), ph, pn, ip, ad, ct, nullif(nt, ''),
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
  return jsonb_build_object('ok', true, 'order_number', onum, 'total', (priced ->> 'total')::numeric);
end $$;

------------------------------------------------------------------ 7. order status rules
-- pending -> confirmed | cancelled ; confirmed -> shipped | cancelled ; shipped -> delivered ; nothing else.
-- A shipped parcel is NOT in the warehouse, so cancelling it must never add stock. If it comes back,
-- use admin_receive_undelivered(). Customers may cancel only while the order is pending.
drop function if exists public._change_order_status(uuid, text, boolean);
drop function if exists public.admin_set_order_status(uuid, text);

create or replace function public._change_order_status(p_order uuid, p_status text, p_admin boolean, p_reason text default null)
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
  if p_status = 'cancelled' and o.status = 'shipped' then
    raise exception 'A shipped order cannot be cancelled. If the parcel comes back, record it as an undelivered return.' using errcode = 'P0001';
  end if;
  if p_status = 'cancelled' and o.status = 'delivered' then
    raise exception 'A delivered order cannot be cancelled. Use a return instead.' using errcode = 'P0001';
  end if;
  if p_admin then
    ok := (o.status = 'pending'   and p_status in ('confirmed', 'cancelled'))
       or (o.status = 'confirmed' and p_status in ('shipped', 'cancelled'))
       or (o.status = 'shipped'   and p_status = 'delivered');
  else
    ok := (o.status = 'pending' and p_status = 'cancelled');
  end if;
  if not ok then
    raise exception 'Cannot change order from % to %', o.status, p_status using errcode = 'P0001'; end if;

  if p_status = 'cancelled' then
    if not o.stock_restored then
      for i in select oi.variant_id, sum(oi.quantity)::int as qty from public.order_items oi
               where oi.order_id = o.id and oi.variant_id is not null group by 1 order by 1 loop
        update public.product_variants set stock = stock + i.qty where id = i.variant_id;
      end loop;
    end if;
    if o.coupon_code is not null then   -- the coupon use is given back once (cancelled is a final state)
      update public.coupons set used_count = greatest(used_count - 1, 0) where upper(code) = upper(o.coupon_code);
    end if;
    update public.orders set stock_restored = true, status = 'cancelled', cancelled_at = now(),
           cancel_reason = left(nullif(btrim(coalesce(p_reason, '')), ''), 300)
     where id = o.id;
  else
    update public.orders set status = p_status,
           delivered_at = case when p_status = 'delivered' then now() else delivered_at end
     where id = o.id;
  end if;
  return jsonb_build_object('order_id', o.id, 'status', p_status, 'changed', true);
end $$;

create or replace function public.admin_set_order_status(p_order uuid, p_status text, p_reason text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Not authorized' using errcode = '42501'; end if;
  return public._change_order_status(p_order, p_status, true, p_reason);
end $$;

create or replace function public.cancel_my_order(p_order uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if (select auth.uid()) is null then raise exception 'Please log in' using errcode = '42501'; end if;
  return public._change_order_status(p_order, 'cancelled', false, 'cancelled by customer');
end $$;

-- A shipped parcel that physically came back (customer refused / courier returned it).
-- p_restock=true puts the items back on the shelf; false writes them off (damaged). Idempotent:
-- a second call does nothing, and stock is added at most once per order (stock_restored flag).
create or replace function public.admin_receive_undelivered(p_order uuid, p_restock boolean default true)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o record; i record; restocked boolean := false;
begin
  if not public.is_admin() then raise exception 'Not authorized' using errcode = '42501'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found' using errcode = 'P0001'; end if;
  if o.status = 'cancelled' and o.cancel_reason = 'undelivered return' then
    if p_restock and not o.stock_restored then
      for i in select oi.variant_id, sum(oi.quantity)::int as qty from public.order_items oi
               where oi.order_id = o.id and oi.variant_id is not null group by 1 order by 1 loop
        update public.product_variants set stock = stock + i.qty where id = i.variant_id;
      end loop;
      update public.orders set stock_restored = true where id = o.id;
      return jsonb_build_object('order_id', o.id, 'status', 'cancelled', 'changed', true, 'restocked', true);
    end if;
    return jsonb_build_object('order_id', o.id, 'status', 'cancelled', 'changed', false, 'restocked', o.stock_restored);
  end if;
  if o.status <> 'shipped' then
    raise exception 'Only a shipped order can be marked as returned undelivered' using errcode = 'P0001'; end if;
  if p_restock then
    for i in select oi.variant_id, sum(oi.quantity)::int as qty from public.order_items oi
             where oi.order_id = o.id and oi.variant_id is not null group by 1 order by 1 loop
      update public.product_variants set stock = stock + i.qty where id = i.variant_id;
    end loop;
    restocked := true;
  end if;
  if o.coupon_code is not null then
    update public.coupons set used_count = greatest(used_count - 1, 0) where upper(code) = upper(o.coupon_code);
  end if;
  update public.orders set status = 'cancelled', cancelled_at = now(), cancel_reason = 'undelivered return',
         stock_restored = restocked where id = o.id;
  return jsonb_build_object('order_id', o.id, 'status', 'cancelled', 'changed', true, 'restocked', restocked);
end $$;

------------------------------------------------------------------ 8. returns and exchanges
create table if not exists public.return_requests (
  id uuid primary key default gen_random_uuid(),
  return_number bigint generated always as identity,
  order_id uuid not null references public.orders(id) on delete cascade,
  user_id uuid references auth.users(id) on delete set null,
  kind text not null check (kind in ('return', 'exchange')),
  status text not null default 'requested'
    check (status in ('requested', 'approved', 'received', 'completed', 'rejected', 'cancelled')),
  reason text not null check (length(reason) between 3 and 500),
  admin_note text check (admin_note is null or length(admin_note) <= 500),
  refund_amount numeric(10,2) not null default 0 check (refund_amount >= 0),
  created_by_admin boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  approved_at timestamptz, received_at timestamptz, completed_at timestamptz
);
create index if not exists return_requests_order_idx on public.return_requests (order_id);
create index if not exists return_requests_user_idx on public.return_requests (user_id);
create index if not exists return_requests_status_idx on public.return_requests (status);

create table if not exists public.return_items (
  id uuid primary key default gen_random_uuid(),
  return_id uuid not null references public.return_requests(id) on delete cascade,
  order_item_id uuid not null references public.order_items(id) on delete cascade,
  quantity int not null check (quantity > 0),
  exchange_variant_id uuid references public.product_variants(id) on delete set null,
  exchange_label text,
  reserved_qty int not null default 0 check (reserved_qty >= 0),
  received_qty int not null default 0 check (received_qty >= 0 and received_qty <= quantity),
  restocked_qty int not null default 0 check (restocked_qty >= 0 and restocked_qty <= received_qty),
  refund_amount numeric(10,2) not null default 0 check (refund_amount >= 0),
  unique (return_id, order_item_id)
);
create index if not exists return_items_item_idx on public.return_items (order_item_id);
alter table public.return_requests enable row level security;
alter table public.return_items enable row level security;

-- Net paid for one order line = line total minus its share of the order discount.
-- Shares are rounded per line; the LAST line takes the remainder, so shares add up to the discount exactly.
create or replace function public._line_net(p_item uuid) returns numeric
language plpgsql stable security definer set search_path = '' as $$
declare oid uuid; o record; l record; n int; k int := 0; share numeric; acc numeric := 0;
begin
  select order_id into oid from public.order_items where id = p_item;
  if oid is null then raise exception 'Item not found' using errcode = 'P0001'; end if;
  select subtotal, discount into o from public.orders where id = oid;
  select count(*) into n from public.order_items where order_id = oid;
  for l in select id, price * quantity as lt from public.order_items where order_id = oid order by id loop
    k := k + 1;
    if k = n then share := o.discount - acc;
    else share := case when o.subtotal = 0 then 0 else round(o.discount * l.lt / o.subtotal, 2) end; end if;
    acc := acc + share;
    if l.id = p_item then return l.lt - share; end if;
  end loop;
  raise exception 'Item not found' using errcode = 'P0001';
end $$;

create or replace function public._release_return_stock(p_return uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare i record;
begin
  for i in select id, exchange_variant_id, reserved_qty from public.return_items
           where return_id = p_return and reserved_qty > 0 order by exchange_variant_id loop
    if i.exchange_variant_id is not null then
      update public.product_variants set stock = stock + i.reserved_qty where id = i.exchange_variant_id;
    end if;
    update public.return_items set reserved_qty = 0 where id = i.id;
  end loop;
end $$;

create or replace function public._create_return(p_order uuid, p_kind text, p_reason text, p_items jsonb, p_admin boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := (select auth.uid()); o record; oi record; it jsonb; rid uuid; rnum bigint; avail int; q int;
  reason text := regexp_replace(btrim(coalesce(p_reason, '')), '[[:cntrl:]]', ' ', 'g');
  window_days numeric; seen uuid[] := '{}'; evid uuid; lbl text; pv record; item_id uuid;
begin
  select * into o from public.orders where id = p_order for update;
  if not found or (not p_admin and (uid is null or o.user_id is distinct from uid)) then
    raise exception 'Order not found' using errcode = 'P0001'; end if;
  if o.status <> 'delivered' then
    raise exception 'Only delivered orders can be returned or exchanged' using errcode = 'P0001'; end if;
  window_days := public._setting_num('return_window_days', 14);
  if not p_admin and now() > coalesce(o.delivered_at, o.created_at) + (window_days || ' days')::interval then
    raise exception 'The return window for this order has closed' using errcode = 'P0001'; end if;
  if p_kind not in ('return', 'exchange') then raise exception 'Choose return or exchange' using errcode = 'P0001'; end if;
  if length(reason) < 3 or length(reason) > 500 then
    raise exception 'Please tell us the reason (3 to 500 characters)' using errcode = 'P0001'; end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) < 1 or jsonb_array_length(p_items) > 50 then
    raise exception 'Choose at least one item' using errcode = 'P0001'; end if;

  -- validate everything first
  for it in select * from jsonb_array_elements(p_items) loop
    if not coalesce(jsonb_typeof(it) = 'object' and jsonb_typeof(it -> 'order_item_id') = 'string'
        and jsonb_typeof(it -> 'quantity') = 'number' and (it ->> 'quantity') ~ '^[0-9]{1,3}$'
        and (it ->> 'order_item_id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', false) then
      raise exception 'Invalid item' using errcode = 'P0001'; end if;
    item_id := (it ->> 'order_item_id')::uuid; q := (it ->> 'quantity')::int;
    if item_id = any(seen) then raise exception 'The same item is listed twice' using errcode = 'P0001'; end if;
    seen := seen || item_id;
    select * into oi from public.order_items where id = item_id and order_id = o.id for update;
    if not found then raise exception 'Item does not belong to this order' using errcode = 'P0001'; end if;
    avail := oi.quantity - oi.returned_qty - coalesce((select sum(ri.quantity) from public.return_items ri
        join public.return_requests rr on rr.id = ri.return_id
        where ri.order_item_id = oi.id and rr.status in ('requested', 'approved', 'received')), 0);
    if q < 1 or q > avail then
      raise exception 'You can return at most % of "%"', greatest(avail, 0), oi.name using errcode = 'P0001'; end if;
    if p_kind = 'exchange' then
      if jsonb_typeof(it -> 'exchange_variant_id') is distinct from 'string'
         or (it ->> 'exchange_variant_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        raise exception 'Choose the size/color you want instead' using errcode = 'P0001'; end if;
      evid := null;
      select pv2.id into evid from public.product_variants pv2 join public.products p on p.id = pv2.product_id
        where pv2.id = (it ->> 'exchange_variant_id')::uuid and pv2.product_id = oi.product_id and p.active;
      if evid is null then
        raise exception 'An exchange must be another size or color of the same product' using errcode = 'P0001'; end if;
    elsif jsonb_typeof(it -> 'exchange_variant_id') not in ('null') and it ? 'exchange_variant_id' then
      raise exception 'A return cannot include a replacement item' using errcode = 'P0001';
    end if;
  end loop;

  insert into public.return_requests (order_id, user_id, kind, reason, created_by_admin)
  values (o.id, o.user_id, p_kind, reason, p_admin) returning id, return_number into rid, rnum;
  for it in select * from jsonb_array_elements(p_items) loop
    evid := null; lbl := null;
    if p_kind = 'exchange' then
      select x.id, x.size || ' / ' || x.color as label into pv from public.product_variants x
        where x.id = (it ->> 'exchange_variant_id')::uuid;
      evid := pv.id; lbl := pv.label;
    end if;
    insert into public.return_items (return_id, order_item_id, quantity, exchange_variant_id, exchange_label)
    values (rid, (it ->> 'order_item_id')::uuid, (it ->> 'quantity')::int, evid, lbl);
  end loop;
  return jsonb_build_object('return_id', rid, 'return_number', rnum, 'status', 'requested');
end $$;

create or replace function public.request_return(p_order uuid, p_kind text, p_reason text, p_items jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if (select auth.uid()) is null then raise exception 'Please log in' using errcode = '42501'; end if;
  return public._create_return(p_order, p_kind, p_reason, p_items, false);
end $$;

-- For guest orders and phone requests: the admin records the return on the customer's behalf (ignores the time window).
create or replace function public.admin_create_return(p_order uuid, p_kind text, p_reason text, p_items jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Not authorized' using errcode = '42501'; end if;
  return public._create_return(p_order, p_kind, p_reason, p_items, true);
end $$;

create or replace function public.cancel_my_return(p_return uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r record; uid uuid := (select auth.uid());
begin
  if uid is null then raise exception 'Please log in' using errcode = '42501'; end if;
  select * into r from public.return_requests where id = p_return for update;
  if not found or r.user_id is distinct from uid then raise exception 'Return not found' using errcode = 'P0001'; end if;
  if r.status = 'cancelled' then return jsonb_build_object('return_id', r.id, 'status', r.status, 'changed', false); end if;
  if r.status <> 'requested' then
    raise exception 'This request is already being processed. Please contact the store to cancel it.' using errcode = 'P0001'; end if;
  update public.return_requests set status = 'cancelled', updated_at = now() where id = r.id;
  return jsonb_build_object('return_id', r.id, 'status', 'cancelled', 'changed', true);
end $$;

-- Approve (reserves replacement stock for exchanges) or reject a request.
create or replace function public.admin_review_return(p_return uuid, p_approve boolean, p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r record; i record; want text := case when p_approve then 'approved' else 'rejected' end;
begin
  if not public.is_admin() then raise exception 'Not authorized' using errcode = '42501'; end if;
  select * into r from public.return_requests where id = p_return for update;
  if not found then raise exception 'Return not found' using errcode = 'P0001'; end if;
  if r.status = want then return jsonb_build_object('return_id', r.id, 'status', r.status, 'changed', false); end if;
  if r.status <> 'requested' then raise exception 'Only a new request can be approved or rejected' using errcode = 'P0001'; end if;
  if p_approve and r.kind = 'exchange' then
    for i in select id, exchange_variant_id, quantity from public.return_items where return_id = r.id order by exchange_variant_id loop
      if i.exchange_variant_id is null then
        raise exception 'The replacement item no longer exists' using errcode = 'P0001'; end if;
      update public.product_variants set stock = stock - i.quantity where id = i.exchange_variant_id and stock >= i.quantity;
      if not found then raise exception 'Not enough stock for the replacement item' using errcode = 'P0001'; end if;
      update public.return_items set reserved_qty = i.quantity where id = i.id;
    end loop;
  end if;
  update public.return_requests set status = want, updated_at = now(),
         approved_at = case when p_approve then now() else approved_at end,
         admin_note = coalesce(left(nullif(btrim(coalesce(p_note, '')), ''), 500), admin_note) where id = r.id;
  return jsonb_build_object('return_id', r.id, 'status', want, 'changed', true);
end $$;

-- Cancel a request that has not been received yet (releases any reserved replacement stock).
create or replace function public.admin_cancel_return(p_return uuid, p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r record;
begin
  if not public.is_admin() then raise exception 'Not authorized' using errcode = '42501'; end if;
  select * into r from public.return_requests where id = p_return for update;
  if not found then raise exception 'Return not found' using errcode = 'P0001'; end if;
  if r.status = 'cancelled' then return jsonb_build_object('return_id', r.id, 'status', r.status, 'changed', false); end if;
  if r.status not in ('requested', 'approved') then
    raise exception 'A return that was already received cannot be cancelled' using errcode = 'P0001'; end if;
  perform public._release_return_stock(r.id);
  update public.return_requests set status = 'cancelled', updated_at = now(),
         admin_note = coalesce(left(nullif(btrim(coalesce(p_note, '')), ''), 500), admin_note) where id = r.id;
  return jsonb_build_object('return_id', r.id, 'status', 'cancelled', 'changed', true);
end $$;

-- Items physically arrived. p_items: [{"return_item_id": uuid, "received_qty": n, "restock": true|false}].
-- Items not listed count as 0 received. Restock only adds stock for what was actually received and marked restock.
-- Runs once: a second call changes nothing (status is no longer 'approved').
create or replace function public.admin_mark_return_received(p_return uuid, p_items jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r record; it jsonb; ri record; q int; rs boolean; total int := 0; seen uuid[] := '{}'; vid uuid;
begin
  if not public.is_admin() then raise exception 'Not authorized' using errcode = '42501'; end if;
  select * into r from public.return_requests where id = p_return for update;
  if not found then raise exception 'Return not found' using errcode = 'P0001'; end if;
  if r.status = 'received' then return jsonb_build_object('return_id', r.id, 'status', r.status, 'changed', false); end if;
  if r.status <> 'approved' then raise exception 'Only an approved return can be marked as received' using errcode = 'P0001'; end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) > 50 then
    raise exception 'Invalid items' using errcode = 'P0001'; end if;
  for it in select * from jsonb_array_elements(p_items) loop
    if not coalesce(jsonb_typeof(it) = 'object' and jsonb_typeof(it -> 'return_item_id') = 'string'
        and jsonb_typeof(it -> 'received_qty') = 'number' and (it ->> 'received_qty') ~ '^[0-9]{1,3}$'
        and (it ->> 'return_item_id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        and (not (it ? 'restock') or jsonb_typeof(it -> 'restock') = 'boolean'), false) then
      raise exception 'Invalid item' using errcode = 'P0001'; end if;
    select * into ri from public.return_items where id = (it ->> 'return_item_id')::uuid and return_id = r.id for update;
    if not found then raise exception 'Item does not belong to this return' using errcode = 'P0001'; end if;
    if ri.id = any(seen) then raise exception 'The same item is listed twice' using errcode = 'P0001'; end if;
    seen := seen || ri.id;
    q := (it ->> 'received_qty')::int; rs := coalesce((it ->> 'restock')::boolean, true);
    if q > ri.quantity then raise exception 'Received quantity is more than requested' using errcode = 'P0001'; end if;
    total := total + q;
    if q > 0 and rs then
      select oi.variant_id into vid from public.order_items oi where oi.id = ri.order_item_id;
      if vid is not null then
        update public.product_variants set stock = stock + q where id = vid;
        update public.return_items set received_qty = q, restocked_qty = q where id = ri.id;
      else
        update public.return_items set received_qty = q, restocked_qty = 0 where id = ri.id;
      end if;
    else
      update public.return_items set received_qty = q, restocked_qty = 0 where id = ri.id;
    end if;
  end loop;
  if total = 0 then raise exception 'Nothing was received. Cancel the return instead.' using errcode = 'P0001'; end if;
  update public.return_requests set status = 'received', received_at = now(), updated_at = now() where id = r.id;
  return jsonb_build_object('return_id', r.id, 'status', 'received', 'changed', true);
end $$;

-- Finish: refund is recorded for returns (COD: you hand the money back yourself; nothing is paid automatically),
-- the replacement is considered sent for exchanges and unreceived reserved stock is released.
-- Refund per line = net line price x received qty / line qty, computed cumulatively so the total never exceeds what was paid.
-- Shipping is never refunded.
create or replace function public.admin_complete_return(p_return uuid, p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r record; ri record; oi record; net numeric; after_qty int; line_refund numeric; total numeric := 0;
begin
  if not public.is_admin() then raise exception 'Not authorized' using errcode = '42501'; end if;
  select * into r from public.return_requests where id = p_return for update;
  if not found then raise exception 'Return not found' using errcode = 'P0001'; end if;
  if r.status = 'completed' then
    return jsonb_build_object('return_id', r.id, 'status', r.status, 'changed', false, 'refund_amount', r.refund_amount); end if;
  if r.status <> 'received' then raise exception 'Mark the items as received first' using errcode = 'P0001'; end if;
  for ri in select * from public.return_items where return_id = r.id order by order_item_id loop
    select * into oi from public.order_items where id = ri.order_item_id for update;
    line_refund := 0;
    if ri.received_qty > 0 then
      after_qty := oi.returned_qty + ri.received_qty;
      if after_qty > oi.quantity then raise exception 'Returned quantity is more than was bought' using errcode = 'P0001'; end if;
      if r.kind = 'return' then
        net := public._line_net(oi.id);
        line_refund := case when after_qty = oi.quantity then net - oi.refunded_amount
                            else round(net * after_qty / oi.quantity, 2) - oi.refunded_amount end;
        if line_refund < 0 then line_refund := 0; end if;
      end if;
      update public.order_items set returned_qty = after_qty, refunded_amount = refunded_amount + line_refund where id = oi.id;
    end if;
    update public.return_items set refund_amount = line_refund where id = ri.id;
    total := total + line_refund;
  end loop;
  -- exchange: replacement stock was reserved at approval; give back what is not being sent
  for ri in select id, exchange_variant_id, reserved_qty, received_qty from public.return_items
            where return_id = r.id and reserved_qty > 0 order by exchange_variant_id loop
    if ri.reserved_qty > ri.received_qty and ri.exchange_variant_id is not null then
      update public.product_variants set stock = stock + (ri.reserved_qty - ri.received_qty) where id = ri.exchange_variant_id;
    end if;
    update public.return_items set reserved_qty = 0 where id = ri.id;
  end loop;
  update public.return_requests set status = 'completed', completed_at = now(), updated_at = now(), refund_amount = total,
         admin_note = coalesce(left(nullif(btrim(coalesce(p_note, '')), ''), 500), admin_note) where id = r.id;
  return jsonb_build_object('return_id', r.id, 'status', 'completed', 'changed', true, 'refund_amount', total);
end $$;

------------------------------------------------------------------ 9. atomic product save / delete
create or replace function public._uuid_ok(p text) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce(p ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', false);
$$;

create or replace function public.admin_save_product(p_product jsonb, p_variants jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  pid uuid; nm text; descr text; pr numeric; cmp numeric; cat uuid; imgs text[] := '{}'; feat boolean := false; act boolean := true;
  slg text; base text; n int := 1; v jsonb; img jsonb; seen text[] := '{}'; k text; vid uuid; sz text; col text; stk numeric;
  keep uuid[] := '{}'; ex record; cur record; updated jsonb := '[]'::jsonb;
begin
  if not public.is_admin() then raise exception 'Not authorized' using errcode = '42501'; end if;
  if p_product is null or jsonb_typeof(p_product) <> 'object' then raise exception 'Invalid product' using errcode = 'P0001'; end if;
  if p_variants is null or jsonb_typeof(p_variants) <> 'array' then raise exception 'Invalid variants' using errcode = 'P0001'; end if;

  if jsonb_typeof(p_product -> 'id') = 'string' then
    if not public._uuid_ok(p_product ->> 'id') then raise exception 'Invalid product id' using errcode = 'P0001'; end if;
    pid := (p_product ->> 'id')::uuid;
    perform 1 from public.products where id = pid for update;
    if not found then raise exception 'Product not found' using errcode = 'P0001'; end if;
  end if;

  if jsonb_typeof(p_product -> 'name') is distinct from 'string' then raise exception 'Name is required' using errcode = 'P0001'; end if;
  nm := btrim(regexp_replace(p_product ->> 'name', '[[:cntrl:]]', ' ', 'g'));
  if length(nm) < 1 or length(nm) > 200 then raise exception 'Name is required (200 characters max)' using errcode = 'P0001'; end if;
  descr := coalesce(case when jsonb_typeof(p_product -> 'description') = 'string' then p_product ->> 'description' end, '');
  if jsonb_typeof(p_product -> 'description') not in ('string', 'null') and p_product ? 'description' then
    raise exception 'Invalid description' using errcode = 'P0001'; end if;
  if length(descr) > 5000 then raise exception 'Description is too long (5000 characters max)' using errcode = 'P0001'; end if;

  if jsonb_typeof(p_product -> 'price') is distinct from 'number' then raise exception 'Enter a valid price' using errcode = 'P0001'; end if;
  pr := (p_product ->> 'price')::numeric;
  if pr < 0 or pr > 10000000 or pr <> round(pr, 2) then raise exception 'Price must be between 0 and 10,000,000 with at most 2 decimals' using errcode = 'P0001'; end if;
  if jsonb_typeof(p_product -> 'compare_at_price') = 'number' then
    cmp := (p_product ->> 'compare_at_price')::numeric;
    if cmp < 0 or cmp > 10000000 or cmp <> round(cmp, 2) then raise exception 'Compare-at price is not valid' using errcode = 'P0001'; end if;
    if cmp < pr then raise exception 'Compare-at price must not be lower than the price' using errcode = 'P0001'; end if;
  elsif p_product ? 'compare_at_price' and jsonb_typeof(p_product -> 'compare_at_price') <> 'null' then
    raise exception 'Compare-at price is not valid' using errcode = 'P0001';
  end if;
  if jsonb_typeof(p_product -> 'category_id') = 'string' then
    if not public._uuid_ok(p_product ->> 'category_id') then raise exception 'Invalid category' using errcode = 'P0001'; end if;
    cat := (p_product ->> 'category_id')::uuid;
    perform 1 from public.categories where id = cat;
    if not found then raise exception 'Category not found' using errcode = 'P0001'; end if;
  elsif p_product ? 'category_id' and jsonb_typeof(p_product -> 'category_id') <> 'null' then
    raise exception 'Invalid category' using errcode = 'P0001';
  end if;
  if jsonb_typeof(p_product -> 'images') = 'array' then
    if jsonb_array_length(p_product -> 'images') > 20 then raise exception 'At most 20 images' using errcode = 'P0001'; end if;
    for img in select * from jsonb_array_elements(p_product -> 'images') loop
      if jsonb_typeof(img) <> 'string' or (img #>> '{}') !~ '^https://[^[:space:]]+$' or length(img #>> '{}') > 1000 then
        raise exception 'Every image must be an https link' using errcode = 'P0001'; end if;
      imgs := imgs || (img #>> '{}');
    end loop;
  elsif p_product ? 'images' and jsonb_typeof(p_product -> 'images') <> 'null' then
    raise exception 'Invalid images' using errcode = 'P0001';
  end if;
  if p_product ? 'featured' then
    if jsonb_typeof(p_product -> 'featured') <> 'boolean' then raise exception 'Invalid featured flag' using errcode = 'P0001'; end if;
    feat := (p_product ->> 'featured')::boolean; end if;
  if p_product ? 'active' then
    if jsonb_typeof(p_product -> 'active') <> 'boolean' then raise exception 'Invalid visibility flag' using errcode = 'P0001'; end if;
    act := (p_product ->> 'active')::boolean; end if;

  -- variants
  if jsonb_array_length(p_variants) > 100 then raise exception 'At most 100 variants' using errcode = 'P0001'; end if;
  if act and jsonb_array_length(p_variants) < 1 then raise exception 'A visible product needs at least one variant' using errcode = 'P0001'; end if;
  for v in select * from jsonb_array_elements(p_variants) loop
    if jsonb_typeof(v) <> 'object' or jsonb_typeof(v -> 'size') is distinct from 'string' then
      raise exception 'Every variant needs a size' using errcode = 'P0001'; end if;
    sz := btrim(regexp_replace(v ->> 'size', '[[:cntrl:]]', ' ', 'g'));
    col := btrim(regexp_replace(coalesce(case when jsonb_typeof(v -> 'color') = 'string' then v ->> 'color' end, ''), '[[:cntrl:]]', ' ', 'g'));
    if v ? 'color' and jsonb_typeof(v -> 'color') not in ('string', 'null') then raise exception 'Invalid color' using errcode = 'P0001'; end if;
    if length(sz) < 1 or length(sz) > 40 or length(col) > 40 then raise exception 'Size and color: 1 to 40 characters' using errcode = 'P0001'; end if;
    if jsonb_typeof(v -> 'stock') is distinct from 'number' then raise exception 'Stock must be a whole number' using errcode = 'P0001'; end if;
    stk := (v ->> 'stock')::numeric;
    if stk <> trunc(stk) or stk < 0 or stk > 1000000 then raise exception 'Stock must be a whole number from 0 to 1,000,000' using errcode = 'P0001'; end if;
    k := lower(sz) || '|' || lower(col);
    if k = any(seen) then raise exception 'Duplicate variant: % / %', sz, col using errcode = 'P0001'; end if;
    seen := seen || k;
    if jsonb_typeof(v -> 'id') = 'string' then
      if pid is null or not public._uuid_ok(v ->> 'id') then raise exception 'Invalid variant id' using errcode = 'P0001'; end if;
      vid := (v ->> 'id')::uuid;
      perform 1 from public.product_variants where id = vid and product_id = pid for update;
      if not found then raise exception 'A variant does not belong to this product' using errcode = 'P0001'; end if;
      if vid = any(keep) then raise exception 'The same variant is listed twice' using errcode = 'P0001'; end if;
      keep := keep || vid;
    end if;
  end loop;

  -- slug
  if jsonb_typeof(p_product -> 'slug') = 'string' and btrim(p_product ->> 'slug') <> '' then
    slg := lower(btrim(p_product ->> 'slug'));
    if slg !~ '^[a-z0-9]+(-[a-z0-9]+)*$' or length(slg) > 100 then
      raise exception 'Slug may only use lowercase letters, numbers and dashes' using errcode = 'P0001'; end if;
    if exists (select 1 from public.products where slug = slg and id is distinct from pid) then
      raise exception 'That slug is already used by another product' using errcode = 'P0001'; end if;
  elsif pid is not null then
    select slug into slg from public.products where id = pid;
  else
    base := btrim(regexp_replace(lower(nm), '[^a-z0-9]+', '-', 'g'), '-');
    if base = '' then base := 'product'; end if;
    base := left(base, 80); slg := base;
    while exists (select 1 from public.products where slug = slg) loop n := n + 1; slg := base || '-' || n; end loop;
  end if;

  -- write (one transaction: any error above or below leaves nothing changed)
  if pid is null then
    insert into public.products (name, slug, description, price, compare_at_price, category_id, images, featured, active)
    values (nm, slg, descr, pr, cmp, cat, imgs, feat, act) returning id into pid;
  else
    update public.products set name = nm, slug = slg, description = descr, price = pr, compare_at_price = cmp,
           category_id = cat, images = imgs, featured = feat, active = act where id = pid;
  end if;

  -- removed variants: refuse if an open order or open return still needs them (order history rows keep name/size/color either way)
  for ex in select id, size, color from public.product_variants where product_id = pid and id <> all(keep) loop
    if exists (select 1 from public.order_items oi join public.orders o on o.id = oi.order_id
               where oi.variant_id = ex.id and o.status in ('pending', 'confirmed', 'shipped'))
       or exists (select 1 from public.return_items ri join public.return_requests rr on rr.id = ri.return_id
                  where rr.status in ('requested', 'approved', 'received')
                    and (ri.exchange_variant_id = ex.id or ri.order_item_id in (select id from public.order_items where variant_id = ex.id))) then
      raise exception 'Variant % / % is used by an open order or return. Set its stock to 0 instead of removing it.', ex.size, ex.color using errcode = 'P0001';
    end if;
    delete from public.product_variants where id = ex.id;
  end loop;

  -- step 1: park existing variants whose size/color changes under a temporary name (lets two variants swap names safely)
  for v in select * from jsonb_array_elements(p_variants) loop
    if jsonb_typeof(v -> 'id') = 'string' then
      select size, color into cur from public.product_variants where id = (v ->> 'id')::uuid;
      if lower(btrim(cur.size)) || '|' || lower(btrim(cur.color)) is distinct from
         lower(btrim(regexp_replace(v ->> 'size', '[[:cntrl:]]', ' ', 'g'))) || '|' ||
         lower(btrim(regexp_replace(coalesce(case when jsonb_typeof(v -> 'color') = 'string' then v ->> 'color' end, ''), '[[:cntrl:]]', ' ', 'g'))) then
        update public.product_variants set size = '~' || id::text where id = (v ->> 'id')::uuid;
      end if;
    end if;
  end loop;
  -- step 2: final values
  for v in select * from jsonb_array_elements(p_variants) loop
    sz := btrim(regexp_replace(v ->> 'size', '[[:cntrl:]]', ' ', 'g'));
    col := btrim(regexp_replace(coalesce(case when jsonb_typeof(v -> 'color') = 'string' then v ->> 'color' end, ''), '[[:cntrl:]]', ' ', 'g'));
    stk := (v ->> 'stock')::numeric;
    if jsonb_typeof(v -> 'id') = 'string' then
      update public.product_variants set size = sz, color = col, stock = stk::int where id = (v ->> 'id')::uuid;
    else
      insert into public.product_variants (product_id, size, color, stock) values (pid, sz, col, stk::int);
    end if;
  end loop;
  return jsonb_build_object('id', pid, 'slug', slg);
end $$;

create or replace function public.admin_delete_product(p_product uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Not authorized' using errcode = '42501'; end if;
  perform 1 from public.products where id = p_product for update;
  if not found then raise exception 'Product not found' using errcode = 'P0001'; end if;
  if exists (select 1 from public.order_items oi join public.orders o on o.id = oi.order_id
             where oi.product_id = p_product and o.status in ('pending', 'confirmed', 'shipped'))
     or exists (select 1 from public.return_items ri join public.return_requests rr on rr.id = ri.return_id
                where rr.status in ('requested', 'approved', 'received')
                  and (ri.order_item_id in (select id from public.order_items where product_id = p_product)
                       or ri.exchange_variant_id in (select id from public.product_variants where product_id = p_product))) then
    raise exception 'This product is in an open order or return. Hide it instead, or finish those first.' using errcode = 'P0001';
  end if;
  delete from public.products where id = p_product;
  return jsonb_build_object('id', p_product, 'deleted', true);
end $$;

------------------------------------------------------------------ 10. dashboard
-- Definitions (all in the store currency, shipping included because it is part of the order total):
--   non_cancelled_order_value : sum of totals of orders that are not cancelled (open + delivered)
--   open_order_value          : pending + confirmed + shipped (not yet delivered, not yet collected)
--   delivered_order_value     : delivered orders. COD cash is collected at delivery, so this is "collected" by assumption.
--   refunds_total             : refunds recorded on completed returns
--   net_collected             : delivered_order_value - refunds_total
create or replace function public.admin_dashboard_stats()
returns jsonb language plpgsql security definer stable set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Not authorized' using errcode = '42501'; end if;
  return jsonb_build_object(
    'orders', (select count(*) from public.orders),
    'non_cancelled_order_value', (select coalesce(sum(total), 0) from public.orders where status <> 'cancelled'),
    'open_order_value', (select coalesce(sum(total), 0) from public.orders where status in ('pending', 'confirmed', 'shipped')),
    'delivered_order_value', (select coalesce(sum(total), 0) from public.orders where status = 'delivered'),
    'refunds_total', (select coalesce(sum(refund_amount), 0) from public.return_requests where status = 'completed'),
    'net_collected', (select coalesce(sum(total), 0) from public.orders where status = 'delivered')
                     - (select coalesce(sum(refund_amount), 0) from public.return_requests where status = 'completed'),
    'pending', (select count(*) from public.orders where status = 'pending'),
    'open_returns', (select count(*) from public.return_requests where status in ('requested', 'approved', 'received')),
    'products', (select count(*) from public.products),
    'low_stock', (select count(*) from public.product_variants v join public.products p on p.id = v.product_id
                  where v.stock < 5 and p.active),
    'recent', (select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) from (
        select id, order_number, customer_name, total, status, created_at
        from public.orders order by created_at desc limit 8) x));
end $$;

------------------------------------------------------------------ 11. RLS and privileges
drop policy if exists returns_select on public.return_requests;
create policy returns_select on public.return_requests for select to authenticated
  using (user_id = (select auth.uid()) or public.is_admin());
drop policy if exists return_items_select on public.return_items;
create policy return_items_select on public.return_items for select to authenticated
  using (public.is_admin() or exists (select 1 from public.return_requests r where r.id = return_id and r.user_id = (select auth.uid())));

revoke all on public.coupon_attempts, public.return_requests, public.return_items from anon, authenticated;
grant select on public.return_requests, public.return_items to authenticated;
-- Products and variants are now written only through admin_save_product / admin_delete_product.
revoke insert, update, delete on public.products from authenticated;
revoke insert, update, delete on public.product_variants from authenticated;

revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.is_admin() to anon, authenticated;
grant execute on function public.quote_cart(jsonb, text) to anon, authenticated;
grant execute on function public.get_product_variants(uuid) to anon, authenticated;
grant execute on function public.place_order(text, text, text, text, text, text, text, jsonb) to anon, authenticated;
grant execute on function public.cancel_my_order(uuid) to authenticated;
grant execute on function public.request_return(uuid, text, text, jsonb) to authenticated;
grant execute on function public.cancel_my_return(uuid) to authenticated;
grant execute on function public.admin_set_order_status(uuid, text, text) to authenticated;
grant execute on function public.admin_receive_undelivered(uuid, boolean) to authenticated;
grant execute on function public.admin_create_return(uuid, text, text, jsonb) to authenticated;
grant execute on function public.admin_review_return(uuid, boolean, text) to authenticated;
grant execute on function public.admin_cancel_return(uuid, text) to authenticated;
grant execute on function public.admin_mark_return_received(uuid, jsonb) to authenticated;
grant execute on function public.admin_complete_return(uuid, text) to authenticated;
grant execute on function public.admin_save_product(jsonb, jsonb) to authenticated;
grant execute on function public.admin_delete_product(uuid) to authenticated;
grant execute on function public.admin_set_role(uuid, text) to authenticated;
grant execute on function public.admin_dashboard_stats() to authenticated;
