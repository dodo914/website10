-- Preserve the full scalar validation from 004 and additionally validate social_links JSON.
create or replace function public._validate_setting() returns trigger
language plpgsql set search_path = '' as $$
declare t text := jsonb_typeof(new.value); s text := new.value #>> '{}'; n numeric; item jsonb; platform text; url text;
begin
  if new.key !~ '^[a-z0-9_]{1,60}$' then raise exception 'Invalid setting name' using errcode = 'P0001'; end if;
  if new.key = 'social_links' then
    if t <> 'array' or jsonb_array_length(new.value) > 12 then raise exception 'Social links must be an array of at most 12 links' using errcode = 'P0001'; end if;
    for item in select value from jsonb_array_elements(new.value) loop
      platform := item->>'platform'; url := item->>'url';
      if jsonb_typeof(item) <> 'object' or platform is null or platform not in ('instagram','facebook','tiktok','youtube','x','whatsapp','snapchat','telegram')
        or url is null or length(url) > 500 or url !~* '^https://[^[:space:]]+$' then
        raise exception 'Invalid social link entry' using errcode = 'P0001';
      end if;
    end loop;
    return new;
  end if;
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
