-- Customer-facing returns lookup/submission with private photo evidence.
alter table public.return_requests add column if not exists evidence_path text;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('return-evidence', 'return-evidence', false, 5242880, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public = false, file_size_limit = 5242880,
  allowed_mime_types = array['image/jpeg','image/png','image/webp'];

drop policy if exists return_evidence_insert_own on storage.objects;
create policy return_evidence_insert_own on storage.objects for insert to authenticated
  with check (bucket_id = 'return-evidence' and (storage.foldername(name))[1] = (select auth.uid())::text);
drop policy if exists return_evidence_read_owner_or_admin on storage.objects;
create policy return_evidence_read_owner_or_admin on storage.objects for select to authenticated
  using (bucket_id = 'return-evidence' and (public.is_admin() or (storage.foldername(name))[1] = (select auth.uid())::text));
drop policy if exists return_evidence_delete_owner_or_admin on storage.objects;
create policy return_evidence_delete_owner_or_admin on storage.objects for delete to authenticated
  using (bucket_id = 'return-evidence' and (public.is_admin() or (storage.foldername(name))[1] = (select auth.uid())::text));

create or replace function public.lookup_my_return_order(p_order_number bigint, p_phone text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.orders%rowtype; win numeric; items jsonb;
begin
  if (select auth.uid()) is null then raise exception 'Please sign in' using errcode = '42501'; end if;
  if p_order_number is null or p_order_number < 1 or length(coalesce(p_phone,'')) not between 7 and 20 then
    raise exception 'Enter your order number and phone number' using errcode = 'P0001'; end if;
  select * into o from public.orders
    where order_number = p_order_number and user_id = (select auth.uid())
      and right(regexp_replace(coalesce(phone,''), '[^0-9]', '', 'g'), 10) = right(regexp_replace(p_phone, '[^0-9]', '', 'g'), 10)
    limit 1;
  if not found or o.status <> 'delivered' then raise exception 'Order not found or not eligible' using errcode = 'P0001'; end if;
  win := public._setting_num('return_window_days', 14);
  if now() > coalesce(o.delivered_at, o.created_at) + (win || ' days')::interval then
    raise exception 'The return window for this order has closed' using errcode = 'P0001'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', oi.id, 'name', oi.name, 'size', oi.size, 'color', oi.color,
    'available', greatest(oi.quantity - oi.returned_qty - coalesce((
      select sum(ri.quantity) from public.return_items ri join public.return_requests rr on rr.id = ri.return_id
      where ri.order_item_id = oi.id and rr.status in ('requested','approved','received')
    ),0),0),
    'variants', coalesce((select jsonb_agg(jsonb_build_object('id', pv.id, 'size', pv.size, 'color', pv.color,
      'available', pv.stock > 0)) from public.product_variants pv
      where pv.product_id = oi.product_id and exists (select 1 from public.products p where p.id = pv.product_id and p.active)), '[]'::jsonb)
  ) order by oi.id), '[]'::jsonb) into items from public.order_items oi where oi.order_id = o.id;
  return jsonb_build_object('order_id', o.id, 'order_number', o.order_number, 'items', items);
end $$;

create or replace function public.submit_my_return_request(
  p_order_number bigint, p_phone text, p_kind text, p_reason text, p_items jsonb, p_evidence_path text default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare oid uuid; result jsonb; evidence text := nullif(btrim(coalesce(p_evidence_path,'')), '');
begin
  if (select auth.uid()) is null then raise exception 'Please sign in' using errcode = '42501'; end if;
  select id into oid from public.orders where order_number = p_order_number and user_id = (select auth.uid())
    and right(regexp_replace(coalesce(phone,''), '[^0-9]', '', 'g'), 10) = right(regexp_replace(coalesce(p_phone,''), '[^0-9]', '', 'g'), 10)
    and status = 'delivered' limit 1 for update;
  if oid is null then raise exception 'Order not found or not eligible' using errcode = 'P0001'; end if;
  if evidence is not null and (length(evidence) > 240 or split_part(evidence,'/',1) <> (select auth.uid())::text
      or evidence !~ '^[0-9a-fA-F-]{36}/[A-Za-z0-9-]+\.(jpg|png|webp)$'
      or not exists (select 1 from storage.objects where bucket_id = 'return-evidence' and name = evidence)) then
    raise exception 'Invalid evidence image' using errcode = 'P0001'; end if;
  result := public._create_return(oid, p_kind, p_reason, p_items, false);
  if evidence is not null then update public.return_requests set evidence_path = evidence where id = (result->>'return_id')::uuid; end if;
  return result;
end $$;
revoke all on function public.lookup_my_return_order(bigint, text) from public, anon;
revoke all on function public.submit_my_return_request(bigint, text, text, text, jsonb, text) from public, anon;
grant execute on function public.lookup_my_return_order(bigint, text) to authenticated;
grant execute on function public.submit_my_return_request(bigint, text, text, text, jsonb, text) to authenticated;
