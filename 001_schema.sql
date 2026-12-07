-- "Website" clothing store: full schema, RLS, storage, RPCs. Run in Supabase SQL editor (or supabase db push).

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text, full_name text, phone text,
  role text not null default 'customer' check (role in ('customer','admin')),
  created_at timestamptz default now()
);

create or replace function public.is_admin() returns boolean
language sql security definer stable set search_path = public as $$
  select exists (select 1 from public.profiles where id = auth.uid() and role = 'admin');
$$;

-- The FIRST account that signs up becomes the admin. Everyone after is a customer.
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, email, full_name, role)
  values (new.id, new.email, coalesce(new.raw_user_meta_data->>'full_name',''),
    case when exists (select 1 from public.profiles where role='admin') then 'customer' else 'admin' end);
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

create or replace function public.my_role() returns text
language sql security definer stable set search_path = public as $$
  select role from public.profiles where id = auth.uid();
$$;

create table public.site_settings (key text primary key, value jsonb not null, updated_at timestamptz default now());

create table public.categories (
  id uuid primary key default gen_random_uuid(),
  name text not null, slug text unique not null, image_url text,
  sort_order int default 0, active boolean default true
);

create table public.products (
  id uuid primary key default gen_random_uuid(),
  name text not null, slug text unique not null, description text default '',
  price numeric(10,2) not null check (price >= 0),
  compare_at_price numeric(10,2),
  category_id uuid references public.categories(id) on delete set null,
  images text[] default '{}',
  featured boolean default false, active boolean default true,
  created_at timestamptz default now()
);

create table public.product_variants (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  size text not null default 'One size', color text not null default '',
  stock int not null default 0 check (stock >= 0)
);

create table public.coupons (
  code text primary key, percent_off int not null check (percent_off between 1 and 100),
  active boolean default true
);

create table public.orders (
  id uuid primary key default gen_random_uuid(),
  order_number bigint generated always as identity,
  user_id uuid references auth.users(id) on delete set null,
  customer_name text not null, email text, phone text not null,
  address text not null, city text not null, notes text,
  subtotal numeric(10,2) not null, discount numeric(10,2) not null default 0,
  shipping numeric(10,2) not null default 0, total numeric(10,2) not null,
  coupon_code text, payment_method text not null default 'cod',
  status text not null default 'pending'
    check (status in ('pending','confirmed','shipped','delivered','cancelled')),
  created_at timestamptz default now()
);

create table public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  variant_id uuid references public.product_variants(id) on delete set null,
  name text not null, size text, color text,
  price numeric(10,2) not null, quantity int not null check (quantity > 0)
);

-- RLS
alter table public.profiles enable row level security;
alter table public.site_settings enable row level security;
alter table public.categories enable row level security;
alter table public.products enable row level security;
alter table public.product_variants enable row level security;
alter table public.coupons enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;

create policy "own profile read" on public.profiles for select using (id = auth.uid() or public.is_admin());
create policy "own profile update" on public.profiles for update using (id = auth.uid())
  with check (id = auth.uid() and role = public.my_role());
create policy "admin manage profiles" on public.profiles for all using (public.is_admin()) with check (public.is_admin());

create policy "settings public read" on public.site_settings for select using (true);
create policy "settings admin write" on public.site_settings for all using (public.is_admin()) with check (public.is_admin());

create policy "categories read" on public.categories for select using (active or public.is_admin());
create policy "categories admin" on public.categories for all using (public.is_admin()) with check (public.is_admin());

create policy "products read" on public.products for select using (active or public.is_admin());
create policy "products admin" on public.products for all using (public.is_admin()) with check (public.is_admin());

create policy "variants read" on public.product_variants for select using (true);
create policy "variants admin" on public.product_variants for all using (public.is_admin()) with check (public.is_admin());

create policy "coupons admin" on public.coupons for all using (public.is_admin()) with check (public.is_admin());

create policy "orders own read" on public.orders for select using (user_id = auth.uid() or public.is_admin());
create policy "orders admin update" on public.orders for update using (public.is_admin()) with check (public.is_admin());
create policy "orders admin delete" on public.orders for delete using (public.is_admin());
create policy "items own read" on public.order_items for select using (
  public.is_admin() or exists (select 1 from public.orders o where o.id = order_id and o.user_id = auth.uid()));

-- Orders are created ONLY through this function: prices and stock are checked on the server.
create or replace function public.validate_coupon(p_code text) returns int
language sql security definer stable set search_path = public as $$
  select coalesce((select percent_off from coupons where upper(code) = upper(p_code) and active), 0);
$$;

create or replace function public.place_order(
  p_name text, p_email text, p_phone text, p_address text, p_city text, p_notes text,
  p_coupon text, p_items jsonb
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  it jsonb; v record; sub numeric := 0; pct int := 0; disc numeric := 0; ship numeric := 0;
  free_over numeric; ship_fee numeric; oid uuid; onum bigint; tot numeric;
begin
  if p_name is null or p_phone is null or p_address is null or p_city is null
     or length(trim(p_name))=0 or length(trim(p_phone))=0 then
    raise exception 'Missing customer details';
  end if;
  if jsonb_array_length(p_items) = 0 then raise exception 'Cart is empty'; end if;
  pct := public.validate_coupon(coalesce(p_coupon,''));
  insert into orders (user_id, customer_name, email, phone, address, city, notes, subtotal, total, coupon_code)
    values (auth.uid(), p_name, p_email, p_phone, p_address, p_city, p_notes, 0, 0, nullif(p_coupon,''))
    returning id, order_number into oid, onum;
  for it in select * from jsonb_array_elements(p_items) loop
    select pv.id, pv.stock, pv.size, pv.color, p.id as pid, p.name, p.price
      into v from product_variants pv join products p on p.id = pv.product_id
      where pv.id = (it->>'variant_id')::uuid and p.active for update of pv;
    if not found then raise exception 'Item no longer available'; end if;
    if v.stock < (it->>'quantity')::int then raise exception 'Not enough stock for %', v.name; end if;
    update product_variants set stock = stock - (it->>'quantity')::int where id = v.id;
    insert into order_items (order_id, product_id, variant_id, name, size, color, price, quantity)
      values (oid, v.pid, v.id, v.name, v.size, v.color, v.price, (it->>'quantity')::int);
    sub := sub + v.price * (it->>'quantity')::int;
  end loop;
  disc := round(sub * pct / 100.0, 2);
  select coalesce((value #>> '{}')::numeric, 0) into ship_fee from site_settings where key = 'shipping_fee';
  select coalesce((value #>> '{}')::numeric, 0) into free_over from site_settings where key = 'free_shipping_over';
  ship := coalesce(ship_fee, 0);
  if coalesce(free_over,0) > 0 and (sub - disc) >= free_over then ship := 0; end if;
  tot := sub - disc + ship;
  update orders set subtotal = sub, discount = disc, shipping = ship, total = tot where id = oid;
  return jsonb_build_object('order_number', onum, 'total', tot);
end $$;
grant execute on function public.place_order to anon, authenticated;
grant execute on function public.validate_coupon to anon, authenticated;

-- Storage for product / hero images
insert into storage.buckets (id, name, public) values ('store-images', 'store-images', true) on conflict do nothing;
create policy "images public read" on storage.objects for select using (bucket_id = 'store-images');
create policy "images admin write" on storage.objects for insert with check (bucket_id = 'store-images' and public.is_admin());
create policy "images admin update" on storage.objects for update using (bucket_id = 'store-images' and public.is_admin());
create policy "images admin delete" on storage.objects for delete using (bucket_id = 'store-images' and public.is_admin());
