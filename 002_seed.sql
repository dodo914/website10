-- Default settings + sample data (all editable from /admin).
insert into public.site_settings (key, value) values
 ('store_name','"Website"'), ('tagline','"Everyday clothing, made simple"'),
 ('hero_title','"New season. New wardrobe."'), ('hero_subtitle','"Fresh arrivals for men and women."'),
 ('hero_image','"https://images.unsplash.com/photo-1441986300917-64674bd600d8?w=1600"'),
 ('hero_button','"Shop now"'), ('announcement','"Free shipping on orders over 1500 EGP"'),
 ('currency','"EGP"'), ('shipping_fee','60'), ('free_shipping_over','1500'),
 ('primary_color','"#111111"'), ('accent_color','"#c8553d"'), ('background_color','"#ffffff"'),
 ('footer_text','"© Website. All rights reserved."'),
 ('contact_phone','""'), ('contact_email','""'), ('instagram','""'), ('facebook','""'),
 ('about_text','"We make clothes you will want to wear every day."')
on conflict (key) do nothing;

insert into public.categories (name, slug, sort_order) values
 ('T-Shirts','t-shirts',1), ('Hoodies','hoodies',2), ('Pants','pants',3), ('Jackets','jackets',4)
on conflict do nothing;

with c as (select id, slug from public.categories)
insert into public.products (name, slug, description, price, compare_at_price, category_id, images, featured)
select * from (values
 ('Classic Cotton Tee','classic-cotton-tee','Soft 100% cotton t-shirt with a relaxed fit.',350,450,(select id from c where slug='t-shirts'),array['https://images.unsplash.com/photo-1521572163474-6864f9cf17ab?w=800'],true),
 ('Oversized Hoodie','oversized-hoodie','Heavy fleece hoodie, oversized cut.',900,null,(select id from c where slug='hoodies'),array['https://images.unsplash.com/photo-1556821840-3a63f95609a7?w=800'],true),
 ('Slim Chino Pants','slim-chino-pants','Stretch chinos for every day.',700,850,(select id from c where slug='pants'),array['https://images.unsplash.com/photo-1473966968600-fa801b869a1a?w=800'],true),
 ('Denim Jacket','denim-jacket','Washed denim jacket.',1400,null,(select id from c where slug='jackets'),array['https://images.unsplash.com/photo-1551028719-00167b16eac5?w=800'],false)
) as t(name,slug,description,price,compare_at_price,category_id,images,featured)
on conflict (slug) do nothing;

insert into public.product_variants (product_id, size, color, stock)
select p.id, s, col, 20 from public.products p, unnest(array['S','M','L','XL']) s, unnest(array['Black','White']) col
where not exists (select 1 from public.product_variants v where v.product_id = p.id);

insert into public.coupons (code, percent_off) values ('WELCOME10', 10) on conflict do nothing;
