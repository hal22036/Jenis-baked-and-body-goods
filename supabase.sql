-- Run this entire file in the Supabase SQL Editor.

create extension if not exists pgcrypto;

create sequence if not exists public.order_code_seq
start with 1001
increment by 1;

create or replace function public.generate_order_code()
returns text
language sql
security definer
set search_path = public
as $$
  select 'JBG-' || nextval('public.order_code_seq')::text;
$$;

create table if not exists public.products (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  description text,
  price_cents integer not null check (price_cents >= 0),
  capacity_units integer not null default 1 check (capacity_units >= 0),
  category text not null default 'Everyday',
  display_group text,
  option_label text,
  image_url text,
  label_ingredients text,
  label_net_weight text,
  label_mini_net_weight text,
  shippable boolean not null default false,
  tax_category text not null default 'home_bakery' check (tax_category in ('home_bakery','general_product')),
  track_inventory boolean not null default false,
  inventory_quantity integer not null default 0 check (inventory_quantity >= 0),
  inventory_group text,
  product_type text not null default 'standard' check (product_type in ('standard','flight_box')),
  flight_eligible boolean not null default false,
  mini_price_cents integer check (mini_price_cents is null or mini_price_cents >= 0),
  active boolean not null default true,
  archived boolean not null default false,
  sort_order integer not null default 0,
  constraint products_flight_price_check check (
    not flight_eligible or coalesce(mini_price_cents, 0) > 0
  )
);

create table if not exists public.pickup_dates (
  id uuid primary key default gen_random_uuid(),
  pickup_date date not null constraint pickup_dates_pickup_date_key unique,
  capacity integer not null default 14 check (capacity > 0),
  is_open boolean not null default true
);

create table if not exists public.coupons (
  code text primary key,
  description text,
  applies_to text not null default 'items' check (applies_to in ('items','shipping','order')),
  discount_type text not null check (discount_type in ('percent','amount')),
  percent_off integer check (percent_off between 1 and 100),
  amount_off_cents integer check (amount_off_cents > 0),
  minimum_subtotal_cents integer not null default 0 check (minimum_subtotal_cents >= 0),
  starts_on date,
  ends_on date,
  max_uses integer check (max_uses > 0),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  constraint coupons_discount_value_check check (
    (discount_type = 'percent' and percent_off is not null and amount_off_cents is null)
    or
    (discount_type = 'amount' and amount_off_cents is not null and percent_off is null)
  )
);

create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  order_code text not null unique default public.generate_order_code(),
  pickup_date_id uuid not null references public.pickup_dates(id),
  customer_name text not null,
  customer_email text,
  customer_phone text not null,
  notes text,
  payment_method text not null check (payment_method in ('Venmo','Zelle','PayPal','CashApp','CashAtPickup')),
  subtotal_cents integer not null default 0,
  discount_cents integer not null default 0 check (discount_cents >= 0),
  tip_cents integer not null default 0 check (tip_cents >= 0),
  tax_cents integer not null default 0 check (tax_cents >= 0),
  shipping_cents integer not null default 0 check (shipping_cents >= 0),
  coupon_code text references public.coupons(code),
  coupon_applies_to text,
  reward_type text,
  reward_discount_cents integer not null default 0,
  total_cents integer not null default 0,
  total_loaves integer not null check (total_loaves >= 0),
  fulfillment_method text not null default 'pickup' check (fulfillment_method in ('pickup','shipping')),
  shipping_address text,
  invoice_requested boolean not null default false,
  invoice_sent boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  product_id uuid references public.products(id),
  custom_name text,
  custom_tax_category text not null default 'home_bakery' check (custom_tax_category in ('home_bakery','general_product')),
  custom_capacity_units integer not null default 0 check (custom_capacity_units >= 0),
  item_note text,
  quantity integer not null check (quantity > 0),
  unit_price_cents integer not null check (unit_price_cents >= 0)
);

create table if not exists public.admin_users (
  email text primary key,
  created_at timestamptz not null default now()
);

create table if not exists public.app_settings (
  key text primary key,
  value text not null
);

create table if not exists public.reward_adjustments (
  id uuid primary key default gen_random_uuid(),
  phone_key text not null,
  customer_name text,
  bread_delta integer not null default 0,
  granola_delta integer not null default 0,
  note text,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  constraint reward_adjustments_has_change check (bread_delta <> 0 or granola_delta <> 0)
);

create table if not exists public.sales_tax_rates (
  state_code text primary key,
  state_name text not null,
  home_bakery_basis_points integer not null default 0 check (home_bakery_basis_points >= 0),
  general_product_basis_points integer not null default 0 check (general_product_basis_points >= 0),
  home_bakery_note text,
  general_product_note text
);

insert into public.app_settings (key, value)
values
  ('google_sheet_sync_token', 'REPLACE_WITH_YOUR_GOOGLE_SHEET_SYNC_TOKEN'),
  ('tax_enabled', 'false'),
  ('business_state', 'NV')
on conflict (key) do nothing;

insert into public.sales_tax_rates (
  state_code,
  state_name,
  home_bakery_basis_points,
  general_product_basis_points,
  home_bakery_note,
  general_product_note
) values
  ('AL','Alabama',200,946,'Local taxes generally apply','Average product total'),
  ('AK','Alaska',0,182,'Varies; local tax may apply','Average product total'),
  ('AZ','Arizona',0,854,'Varies by locality','Average product total'),
  ('AR','Arkansas',0,948,'Local taxes generally apply','Average product total'),
  ('CA','California',0,903,'Generally exempt','Average product total'),
  ('CO','Colorado',0,789,'Varies by home-rule locality','Average product total'),
  ('CT','Connecticut',0,635,'No general local tax','Average product total'),
  ('DE','Delaware',0,0,'No sales tax','No sales tax'),
  ('FL','Florida',0,698,'Generally exempt','Average product total'),
  ('GA','Georgia',0,756,'Local taxes generally apply','Average product total'),
  ('HI','Hawaii',400,450,'GET; county surcharge may apply','Average product total'),
  ('ID','Idaho',600,603,'Generally applies','Average product total'),
  ('IL','Illinois',0,898,'Some localities charge 1%','Average product total'),
  ('IN','Indiana',0,700,'No general local tax','Average product total'),
  ('IA','Iowa',0,694,'Generally exempt','Average product total'),
  ('KS','Kansas',0,871,'Local taxes generally apply','Average product total'),
  ('KY','Kentucky',0,600,'No general local tax','Average product total'),
  ('LA','Louisiana',0,1013,'Varies; local tax may apply','Average product total'),
  ('ME','Maine',0,550,'No general local tax','Average product total'),
  ('MD','Maryland',0,600,'No general local tax','Average product total'),
  ('MA','Massachusetts',0,625,'No general local tax','Average product total'),
  ('MI','Michigan',0,600,'No general local tax','Average product total'),
  ('MN','Minnesota',0,814,'Generally exempt','Average product total'),
  ('MS','Mississippi',500,706,'Some local tax may apply','Average product total'),
  ('MO','Missouri',123,844,'Local taxes generally apply','Average product total'),
  ('MT','Montana',0,0,'No general sales tax','No general sales tax'),
  ('NE','Nebraska',0,698,'Generally exempt','Average product total'),
  ('NV','Nevada',0,824,'Generally exempt','Average product total'),
  ('NH','New Hampshire',0,0,'No general sales tax','No general sales tax'),
  ('NJ','New Jersey',0,660,'Generally exempt','Average product total'),
  ('NM','New Mexico',0,768,'Generally deductible/exempt','Average product total'),
  ('NY','New York',0,854,'Generally exempt','Average product total'),
  ('NC','North Carolina',200,710,'Generally 2.00% local','Average product total'),
  ('ND','North Dakota',0,709,'Generally exempt','Average product total'),
  ('OH','Ohio',0,729,'Generally exempt','Average product total'),
  ('OK','Oklahoma',0,906,'Local taxes may apply','Average product total'),
  ('OR','Oregon',0,0,'No general sales tax','No general sales tax'),
  ('PA','Pennsylvania',0,634,'Generally exempt','Average product total'),
  ('RI','Rhode Island',0,700,'No general local tax','Average product total'),
  ('SC','South Carolina',0,749,'Local taxes may apply','Average product total'),
  ('SD','South Dakota',420,611,'Local taxes generally apply','Average product total'),
  ('TN','Tennessee',400,961,'Local taxes generally apply','Average product total'),
  ('TX','Texas',0,820,'Generally exempt','Average product total'),
  ('UT','Utah',300,742,'Statewide food rate','Average product total'),
  ('VT','Vermont',0,643,'Generally exempt','Average product total'),
  ('VA','Virginia',100,577,'Statewide food rate','Average product total'),
  ('WA','Washington',0,957,'Generally exempt','Average product total'),
  ('WV','West Virginia',0,660,'Generally exempt','Average product total'),
  ('WI','Wisconsin',0,572,'Generally exempt','Average product total'),
  ('WY','Wyoming',0,539,'Generally exempt','Average product total')
on conflict (state_code) do update
set
  state_name = excluded.state_name,
  home_bakery_basis_points = excluded.home_bakery_basis_points,
  general_product_basis_points = excluded.general_product_basis_points,
  home_bakery_note = excluded.home_bakery_note,
  general_product_note = excluded.general_product_note;

insert into public.app_settings (key, value)
values
  ('tax_rate_basis_points', '0'),
  ('shipping_flat_cents', '0')
on conflict (key) do nothing;

create index if not exists idx_pickup_dates_open_future
on public.pickup_dates (pickup_date)
where is_open = true;

create index if not exists idx_orders_pickup_date_id
on public.orders (pickup_date_id);

create index if not exists idx_order_items_order_id
on public.order_items (order_id);

alter table public.order_items
alter column product_id drop not null;

alter table public.order_items
add column if not exists custom_name text;

alter table public.order_items
add column if not exists custom_tax_category text not null default 'home_bakery';

alter table public.order_items
add column if not exists custom_capacity_units integer not null default 0;

alter table public.order_items
add column if not exists item_note text;

alter table public.order_items
drop constraint if exists order_items_custom_tax_category_check;

alter table public.order_items
add constraint order_items_custom_tax_category_check
check (custom_tax_category in ('home_bakery','general_product'));

alter table public.order_items
drop constraint if exists order_items_custom_capacity_units_check;

alter table public.order_items
add constraint order_items_custom_capacity_units_check
check (custom_capacity_units >= 0);

alter table public.order_items
drop constraint if exists order_items_product_or_custom_check;

alter table public.order_items
add constraint order_items_product_or_custom_check
check (product_id is not null or nullif(trim(coalesce(custom_name, '')), '') is not null);

alter table public.orders
add column if not exists payment_status text not null default 'pending';

alter table public.orders
add column if not exists fulfillment_status text not null default 'new';

alter table public.orders
add column if not exists archived boolean not null default false;

alter table public.orders
add column if not exists invoice_requested boolean not null default false;

alter table public.orders
add column if not exists invoice_sent boolean not null default false;

alter table public.orders
add column if not exists subtotal_cents integer not null default 0;

alter table public.orders
add column if not exists discount_cents integer not null default 0;

alter table public.orders
add column if not exists tip_cents integer not null default 0;

alter table public.orders
add column if not exists tax_cents integer not null default 0;

alter table public.orders
add column if not exists shipping_cents integer not null default 0;

alter table public.orders
add column if not exists coupon_code text;

alter table public.orders
add column if not exists coupon_applies_to text;

alter table public.orders
add column if not exists fulfillment_method text not null default 'pickup';

alter table public.orders
add column if not exists shipping_address text;

alter table public.orders
add column if not exists reward_type text;

alter table public.orders
add column if not exists reward_discount_cents integer not null default 0;

alter table public.orders
drop constraint if exists orders_coupon_code_fkey;

alter table public.orders
add constraint orders_coupon_code_fkey
foreign key (coupon_code) references public.coupons(code);

update public.orders
set subtotal_cents = total_cents
where subtotal_cents = 0 and total_cents > 0;

alter table public.orders
alter column customer_email drop not null;

alter table public.orders
drop constraint if exists orders_payment_status_check;

alter table public.orders
add constraint orders_payment_status_check
check (payment_status in ('pending','paid','refunded','canceled'));

alter table public.orders
drop constraint if exists orders_fulfillment_status_check;

alter table public.orders
add constraint orders_fulfillment_status_check
check (fulfillment_status in ('new','prepping','ready','fulfilled','canceled'));

alter table public.products
add column if not exists capacity_units integer not null default 1;

alter table public.products
add column if not exists category text not null default 'Everyday';

alter table public.products
add column if not exists display_group text;

alter table public.products
add column if not exists option_label text;

alter table public.products
add column if not exists image_url text;

alter table public.products
add column if not exists label_ingredients text;

alter table public.products
add column if not exists label_net_weight text;

alter table public.products
add column if not exists label_mini_net_weight text;

-- Product descriptions already contain the reviewed ingredient and allergen
-- statements. Copy them once so label wording can be edited independently.
update public.products
set label_ingredients = description
where label_ingredients is null
  and description ilike '%ingredients:%';

-- Net weights migrated from the existing 2 1/8 x 1 inch DYMO label files.
with label_weights(product_id, net_weight) as (
  values
    ('01fab002-d921-4c71-9e44-e55ee43dd828'::uuid, '1145 g'),
    ('3318bb3c-c605-499b-9e13-d27bd4ff9ad9'::uuid, '910 g'),
    ('263b6244-0eb3-4dc7-ba1c-1e1aed04d96b'::uuid, '1050 g'),
    ('fc14e979-e10f-4bc4-ba3b-f005a9d21236'::uuid, '1140 g'),
    ('2ebc6580-1177-4b8b-93cb-e189a491bd57'::uuid, '1130 g'),
    ('e1481315-234b-4849-8641-49ba603ccfbf'::uuid, '480 g'),
    ('2e201826-4b19-4e34-8376-b95c427022c3'::uuid, '910 g'),
    ('a7462cc2-6320-4c61-b9ac-053368cb418b'::uuid, '910 g'),
    ('135cf8c8-efd8-46f4-9859-1e26f8357e5a'::uuid, '1060 g'),
    ('6d500e45-b379-47fa-9e49-c9e7ff053db7'::uuid, '910 g'),
    ('c84068ab-3b17-4586-b9e4-1a3e00a55956'::uuid, '1130 g'),
    ('38abab70-82d0-4186-8390-12f266804858'::uuid, '1130 g'),
    ('0692d261-5fce-4e46-8448-005b18e5123f'::uuid, '1125 g')
)
update public.products as p
set label_net_weight = w.net_weight
from label_weights as w
where p.id = w.product_id
  and p.label_net_weight is null;

update public.products
set label_net_weight = '1180 g'
where lower(trim(name)) = 'pepperoni pizza'
  and label_net_weight is null;

alter table public.products
add column if not exists shippable boolean not null default false;

alter table public.products
add column if not exists archived boolean not null default false;

alter table public.products
add column if not exists tax_category text not null default 'home_bakery';

alter table public.products
add column if not exists track_inventory boolean not null default false;

alter table public.products
add column if not exists inventory_quantity integer not null default 0;

alter table public.products
add column if not exists inventory_group text;

alter table public.products
add column if not exists product_type text not null default 'standard';

alter table public.products
add column if not exists flight_eligible boolean not null default false;

alter table public.products
add column if not exists mini_price_cents integer;

alter table public.products
drop constraint if exists products_product_type_check;

alter table public.products
add constraint products_product_type_check
check (product_type in ('standard','flight_box'));

alter table public.products
drop constraint if exists products_mini_price_cents_check;

alter table public.products
add constraint products_mini_price_cents_check
check (mini_price_cents is null or mini_price_cents >= 0);

alter table public.products
drop constraint if exists products_flight_price_check;

alter table public.products
add constraint products_flight_price_check
check (not flight_eligible or coalesce(mini_price_cents, 0) > 0);

alter table public.products
drop constraint if exists products_tax_category_check;

alter table public.products
add constraint products_tax_category_check
check (tax_category in ('home_bakery','general_product'));

alter table public.products
drop constraint if exists products_inventory_quantity_check;

alter table public.products
add constraint products_inventory_quantity_check
check (inventory_quantity >= 0);

create index if not exists products_inventory_group_idx
on public.products (inventory_group)
where inventory_group is not null;

-- Foaming Hand Soap scents share one stock pool. Each option mirrors the same
-- remaining quantity so the storefront can enforce the 23-soap total.
do $$
declare
  v_scent record;
  v_product_details text := 'Ingredients: Water, Sodium Cocoyl Glycinate, Cocamidopropyl Hydroxysultaine, Caprylyl/Capryl Glucoside, Polysorbate 20, Glycerin, Sodium Benzoate, Sorbitol, Carboxymethylcellulose Sodium, Potassium Sorbate, IFRA-compliant Fragrance Oil. Caution: For external use only. Not for consumption. Avoid contact with eyes. Discontinue use if irritation occurs.';
begin
  for v_scent in
    select *
    from (values
      ('Almond & Vanilla', 1, E'Top: Citrus, Almond\nHeart: Orchid, Cashmere\nBase: Musk, Wood, Vanilla'),
      ('Be Joyful', 2, E'Top: Clementine, Mango, Melon\nHeart: Honeysuckle, Jasmine\nBase: Dulce de Leche, Amber, Sugar Cane\nEssential Oil: Lemon Oil'),
      ('Bright Citrus & Sunflower', 3, E'Top: Mandarin Orange\nHeart: Sunflower\nBase: Suede\nEssential Oil: Lemon Oil'),
      ('Citrus By Dae', 4, E'Top: Sicilian Orange, Lush Kiwi, Peach Nectar\nHeart: Orange Flower, Blush Rose, Lily of the Valley, Heliotrope, Night Blooming Jasmine\nBase: Sandalwood, Sultry Musk\nEssential Oils: Orange Essence Oil'),
      ('Coconut Lavender', 5, E'Top Notes: Bergamot, Citrus\nMiddle Notes: Heliotrope, Jasmine, Floral, Muguet\nBase Notes: Vanilla, Cedarwood, Tonka, Musk'),
      ('Frosted Snowberry', 6, E'Top: Mint, Citrus\nHeart: Snowberry, Cranberry\nBase: Pine, Musk\nEssential Oil: Lemon Oil, Nutmeg Oil, Orange Essence Oil'),
      ('Hawaiian Sunrise', 7, E'Top: Citrus, Green Leaves\nHeart: Peach, Jasmine, Rose\nBase: Spice\nTop: Coconut\nHeart: Sugar\nBase: Tonka, Vanilla, Musk\nEssential Oil: Patchouli Oil'),
      ('Milk Violet', 8, E'Top: Coconut, Fig Milk, Almond Blossom\nHeart: Vanilla Orchid, Magnolia, Cotton\nBase: Macadamia Milk, Sandalwood'),
      ('Pink Raspberry Prosecco', 9, E'Top: Raspberry, Apple, Champagne\nMiddle: Pink Lily, Jasmine, Peach Blossom\nBottom: Coconut, Sugar\nEssential Oils: Orange Essence Oil'),
      ('Spiced Pumpkin & Apple Harvest', 10, E'Top: Apple, Orange, Buttery Notes\nHeart: Pumpkin, Ginger, Cinnamon, Clove, Nutmeg\nBase: Vanilla, Caramel, Sugar, Cream, Musk'),
      ('Watermelon Tide', 11, E'Top: Juicy Watermelon, Pineapple, Citrus\nHeart: Pink Sea Salt, Berry\nBase: Ocean Air, Cotton Candy, Musk')
    ) as scents(name, sort_order, scent_notes)
  loop
    update public.products as p
    set
      price_cents = 1000,
      capacity_units = 0,
      category = 'Bath & Body',
      display_group = 'Foaming Hand Soap',
      option_label = v_scent.name,
      image_url = 'assets/foaming_soap.png',
      description = v_scent.scent_notes,
      label_ingredients = v_product_details,
      label_net_weight = coalesce(nullif(trim(p.label_net_weight), ''), '8 oz (226 g)'),
      tax_category = 'general_product',
      track_inventory = true,
      inventory_group = 'foaming-hand-soap',
      sort_order = v_scent.sort_order
    where lower(trim(p.name)) = lower('Foaming Hand Soap - ' || v_scent.name);

    if not found then
      insert into public.products (
        name,
        description,
        price_cents,
        capacity_units,
        category,
        display_group,
        option_label,
        image_url,
        label_ingredients,
        label_net_weight,
        shippable,
        tax_category,
        track_inventory,
        inventory_quantity,
        inventory_group,
        active,
        archived,
        sort_order
      )
      values (
        'Foaming Hand Soap - ' || v_scent.name,
        v_scent.scent_notes,
        1000,
        0,
        'Bath & Body',
        'Foaming Hand Soap',
        v_scent.name,
        'assets/foaming_soap.png',
        v_product_details,
        '8 oz (226 g)',
        false,
        'general_product',
        true,
        23,
        'foaming-hand-soap',
        true,
        false,
        v_scent.sort_order
      );
    end if;
  end loop;
end;
$$;

update public.products as p
set label_ingredients = 'Ingredients: Glycerin, Water, Sodium Cocoyl Isethionate, Sorbitol, Propylene Glycol, Disodium Lauryl Sulfosuccinate, Stearic Acid, Sodium Chloride, Diazolidinyl Urea (and) Iodopropynyl Butylcarbamate, Regular Granulated Sugar, Sunflower Oil, IFRA-compliant Fragrance Oil, Vitamin E Oil, Mica Powder. Caution: For external use only. Not for consumption. Avoid contact with eyes. Discontinue use if irritation occurs.'
where lower(trim(coalesce(p.display_group, ''))) = 'whipped sugar scrub'
   or lower(trim(p.name)) like 'whipped sugar scrub%';

update public.products as p
set label_ingredients = 'Ingredients: Baking Soda, Citric Acid, Cornstarch, Epsom Salt, Kaolin Clay, Sunflower Oil, Polysorbate 80, Witch Hazel, IFRA-compliant Fragrance Oil, Mica Colorant, Isopropyl Alcohol. Caution: For external use only. Not for consumption. Avoid contact with eyes. Discontinue use if irritation occurs.'
where lower(trim(coalesce(p.display_group, ''))) in ('bath bombs', 'bath bomb')
   or lower(trim(p.name)) like 'bath bomb%';

alter table public.coupons
add column if not exists applies_to text not null default 'items';

alter table public.coupons
drop constraint if exists coupons_applies_to_check;

alter table public.coupons
add constraint coupons_applies_to_check
check (applies_to in ('items','shipping','order'));

alter table public.products
drop constraint if exists products_capacity_units_check;

alter table public.products
add constraint products_capacity_units_check
check (capacity_units >= 0);

alter table public.orders
drop constraint if exists orders_total_loaves_check;

alter table public.orders
add constraint orders_total_loaves_check
check (total_loaves >= 0);

alter table public.orders
drop constraint if exists orders_discount_cents_check;

alter table public.orders
add constraint orders_discount_cents_check
check (
  discount_cents >= 0
  and tip_cents >= 0
  and tax_cents >= 0
  and shipping_cents >= 0
  and discount_cents <= subtotal_cents + shipping_cents + tip_cents
  and total_cents = subtotal_cents + tax_cents + shipping_cents + tip_cents - discount_cents
);

alter table public.orders
drop constraint if exists orders_coupon_applies_to_check;

alter table public.orders
add constraint orders_coupon_applies_to_check
check (coupon_applies_to is null or coupon_applies_to in ('items','shipping','order'));

alter table public.orders
drop constraint if exists orders_reward_type_check;

alter table public.orders
add constraint orders_reward_type_check
check (reward_type is null or reward_type in ('bread','granola'));

alter table public.orders
drop constraint if exists orders_reward_discount_cents_check;

alter table public.orders
add constraint orders_reward_discount_cents_check
check (
  reward_discount_cents >= 0
  and reward_discount_cents <= discount_cents
);

alter table public.orders
drop constraint if exists orders_fulfillment_method_check;

alter table public.orders
add constraint orders_fulfillment_method_check
check (fulfillment_method in ('pickup','shipping'));

alter table public.orders
drop constraint if exists orders_payment_method_check;

alter table public.orders
add constraint orders_payment_method_check
check (payment_method in ('Venmo','Zelle','PayPal','CashApp','CashAtPickup'));

alter table public.orders
add column if not exists order_code text;

update public.orders
set order_code = public.generate_order_code()
where order_code is null;

alter table public.orders
alter column order_code set not null;

alter table public.orders
alter column order_code set default public.generate_order_code();

create unique index if not exists idx_orders_order_code
on public.orders (order_code);

select setval(
  'public.order_code_seq',
  greatest(
    1000,
    coalesce((
      select max(substring(order_code from '^JBG-([0-9]+)$')::integer)
      from public.orders
      where order_code ~ '^JBG-[0-9]+$'
    ), 1000)
  ),
  true
);

-- Public read-only view showing availability without exposing customer data.
create or replace view public.pickup_date_status as
select
  d.id,
  d.pickup_date,
  d.capacity,
  d.is_open,
  coalesce(sum(o.total_loaves), 0)::integer as ordered_count
from public.pickup_dates d
left join public.orders o on o.pickup_date_id = d.id
  and o.fulfillment_status <> 'canceled'
group by d.id, d.pickup_date, d.capacity, d.is_open;

-- Products are intentionally not seeded automatically.
-- Add only your real menu items in Table Editor -> products.
-- Example:
-- insert into public.products (
--   name,
--   description,
--   price_cents,
--   capacity_units,
--   category,
--   display_group,
--   option_label,
--   sort_order
-- )
-- values (
--   'White Bread',
--   'Classic soft loaf.',
--   1000,
--   1,
--   'Everyday',
--   null,
--   null,
--   1
-- )
-- on conflict do nothing;

insert into public.products (
  name,
  description,
  price_cents,
  capacity_units,
  category,
  shippable,
  tax_category,
  product_type,
  flight_eligible,
  active,
  archived,
  sort_order
)
select
  'Mini Loaf Flight Box',
  'Choose four mini sourdough loaves. The box price updates with your flavor selections.',
  0,
  1,
  'Specials',
  false,
  'home_bakery',
  'flight_box',
  false,
  true,
  false,
  1
where not exists (
  select 1 from public.products where product_type = 'flight_box'
);

update public.products
set
  name = 'Mini Loaf Flight Box',
  description = 'Choose four mini sourdough loaves. The box price updates with your flavor selections.',
  price_cents = 0,
  capacity_units = 1,
  category = 'Specials',
  shippable = false,
  tax_category = 'home_bakery',
  flight_eligible = false,
  mini_price_cents = null,
  archived = false
where product_type = 'flight_box';

-- Give existing loaf products an editable starting mini price. These defaults
-- are only applied once; later admin price changes are preserved on reruns.
update public.products
set
  flight_eligible = true,
  mini_price_cents = case
    when price_cents <= 1200 then 700
    when price_cents <= 1500 then 800
    when price_cents <= 1700 then 900
    when price_cents <= 1800 then 1000
    else 1100
  end
where product_type = 'standard'
  and capacity_units > 0
  and tax_category = 'home_bakery'
  and category in ('Everyday','Sweet','Savory','Turn Up the Heat')
  and lower(name) not like '%focaccia%'
  and mini_price_cents is null;

-- Focaccia is sold in pans and is not available as a mini-loaf flight choice.
update public.products
set
  flight_eligible = false,
  mini_price_cents = null
where lower(name) like '%focaccia%';

-- Pickup dates are intentionally not seeded automatically.
-- Add only the Fridays you want to offer in Table Editor -> pickup_dates.
-- Example:
-- insert into public.pickup_dates (pickup_date, capacity, is_open)
-- values ('2026-08-14', 14, true)
-- on conflict (pickup_date) do nothing;

-- RLS
alter table public.products enable row level security;
alter table public.pickup_dates enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;
alter table public.admin_users enable row level security;
alter table public.app_settings enable row level security;
alter table public.coupons enable row level security;
alter table public.reward_adjustments enable row level security;

drop policy if exists "Anyone can read active products" on public.products;
create policy "Anyone can read active products"
on public.products for select
using (active = true and archived = false);

drop policy if exists "Anyone can read pickup dates" on public.pickup_dates;
create policy "Anyone can read pickup dates"
on public.pickup_dates for select
using (true);

drop policy if exists "Admins can read admin users" on public.admin_users;

drop function if exists public.is_admin();

create or replace function public.is_admin()
returns boolean
language sql
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.admin_users
    where lower(email) = lower(coalesce(auth.jwt() ->> 'email', ''))
  );
$$;

create policy "Admins can read admin users"
on public.admin_users for select
using (public.is_admin());

create or replace function public.adjust_product_inventory(
  p_product_id uuid,
  p_quantity_delta integer
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_track_inventory boolean;
  v_inventory_quantity integer;
  v_inventory_group text;
begin
  if p_product_id is null or coalesce(p_quantity_delta, 0) = 0 then
    return;
  end if;

  select p.track_inventory, p.inventory_quantity, nullif(trim(p.inventory_group), '')
  into v_track_inventory, v_inventory_quantity, v_inventory_group
  from public.products p
  where p.id = p_product_id;

  if not found then
    raise exception 'Product not found';
  end if;

  if not coalesce(v_track_inventory, false) then
    return;
  end if;

  if v_inventory_group is not null then
    perform 1
    from public.products p
    where p.inventory_group = v_inventory_group
    order by p.id
    for update;

    select min(p.inventory_quantity)
    into v_inventory_quantity
    from public.products p
    where p.inventory_group = v_inventory_group
      and p.track_inventory = true;
  else
    select p.inventory_quantity
    into v_inventory_quantity
    from public.products p
    where p.id = p_product_id
    for update;
  end if;

  if p_quantity_delta > 0 and v_inventory_quantity < p_quantity_delta then
    raise exception 'Not enough inventory available';
  end if;

  if v_inventory_group is not null then
    update public.products as p
    set inventory_quantity = greatest(v_inventory_quantity - p_quantity_delta, 0)
    where p.inventory_group = v_inventory_group
      and p.track_inventory = true;
  else
    update public.products as p
    set inventory_quantity = greatest(p.inventory_quantity - p_quantity_delta, 0)
    where p.id = p_product_id;
  end if;
end;
$$;

-- The browser is NOT allowed to insert orders directly.
-- Orders are created only through the function below.

drop function if exists public.place_order(uuid,text,text,text,text,text,jsonb);
drop function if exists public.place_order(uuid,text,text,text,text,text,boolean,jsonb);
drop function if exists public.place_order(uuid,text,text,text,text,text,boolean,text,jsonb);
drop function if exists public.place_order(uuid,text,text,text,text,text,boolean,text,text,text,jsonb);
drop function if exists public.place_order(uuid,text,text,text,text,text,boolean,text,text,text,integer,jsonb);
drop function if exists public.place_order(uuid,text,text,text,text,text,boolean,text,text,text,integer,text,jsonb);
drop function if exists public.validate_coupon_code(text,integer);
drop function if exists public.validate_coupon_code(text,integer,text);
drop function if exists public.calculate_order_totals(integer,integer,text);
drop function if exists public.calculate_order_totals(integer,text);
drop function if exists public.calculate_order_totals(integer,integer,text);
drop function if exists public.calculate_order_totals(integer,integer,integer,integer,text,text,text);
drop function if exists public.get_order_invoice(text);
drop function if exists public.get_sheet_sync_orders(text);
drop function if exists public.mark_sheet_invoice_sent(text,text);
drop function if exists public.update_order_payment_method(uuid,text,text);
drop function if exists public.update_order_payment_method(text,text);
drop function if exists public.admin_list_orders(boolean);
drop function if exists public.admin_update_order_status(uuid,text,text,boolean);
drop function if exists public.admin_update_order_status(uuid,text,text,boolean,boolean);
drop function if exists public.admin_update_order_status(uuid,text,text,boolean,boolean,boolean,text);
drop function if exists public.admin_update_order_status(uuid,text,text,text,boolean,boolean,boolean,text);
drop function if exists public.admin_update_order_status(uuid,uuid,text,text,text,boolean,boolean,boolean,text);
drop function if exists public.admin_update_order_status(uuid,uuid,text,text,text,boolean,boolean,boolean,text,text);
drop function if exists public.admin_update_order_items(uuid,jsonb);
drop function if exists public.admin_update_order_items(uuid,integer,integer,jsonb);
drop function if exists public.admin_archive_orders_for_pickup_date(date);
drop function if exists public.admin_create_manual_order(uuid,text,text,text,text,text,text,text,integer,jsonb);
drop function if exists public.admin_create_manual_order(uuid,text,text,text,text,text,text,text,integer,integer,jsonb);
drop function if exists public.admin_create_manual_order(uuid,date,text,text,text,text,text,text,text,integer,integer,jsonb);
drop function if exists public.admin_list_pickup_dates();
drop function if exists public.admin_save_pickup_date(uuid,date,integer,boolean);
drop function if exists public.admin_list_products();
drop function if exists public.admin_update_product_active(uuid,boolean);
drop function if exists public.admin_update_product_flags(uuid,boolean,boolean);
drop function if exists public.admin_update_product_flags(uuid,boolean,boolean,text);
drop function if exists public.admin_update_product_flags(uuid,boolean,boolean,text,boolean,integer);
drop function if exists public.admin_update_product_flags(uuid,boolean,boolean,text,boolean,integer,boolean,integer);
drop function if exists public.admin_save_product_label(uuid,text,text);
drop function if exists public.admin_save_product_label(uuid,text,text,text);
drop function if exists public.admin_set_product_archived(uuid,boolean);
drop function if exists public.admin_get_tax_settings();
drop function if exists public.admin_save_tax_settings(boolean,text);
drop function if exists public.admin_list_coupons();
drop function if exists public.admin_save_coupon(text,text,text,text,integer,integer,integer,date,date,integer,boolean);
drop function if exists public.admin_save_coupon(text,text,text,text,text,integer,integer,integer,date,date,integer,boolean);
drop function if exists public.admin_remove_coupon(text);
drop function if exists public.admin_adjust_rewards(text,text,integer,integer,text);
drop function if exists public.admin_update_reward_phone(text,text);
drop function if exists public.admin_list_rewards();
drop function if exists public.get_customer_rewards(text);
drop function if exists public.normalize_customer_phone(text);

alter table public.coupons
add column if not exists required_product_id uuid references public.products(id);

create or replace function public.validate_coupon_code(
  p_coupon_code text,
  p_subtotal_cents integer,
  p_fulfillment_method text,
  p_items jsonb
)
returns table(
  code text,
  description text,
  applies_to text,
  discount_cents integer,
  final_total_cents integer
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_coupon public.coupons%rowtype;
  v_code text;
  v_subtotal integer;
  v_shipping_cents integer;
  v_discount_base integer;
  v_used_count integer;
  v_discount integer;
  v_gift_price integer;
  v_gift_name text;
  v_fulfillment_method text;
begin
  v_code := upper(trim(coalesce(p_coupon_code, '')));
  v_subtotal := greatest(coalesce(p_subtotal_cents, 0), 0);
  v_fulfillment_method := lower(trim(coalesce(p_fulfillment_method, 'pickup')));

  if v_code = '' then
    raise exception 'Enter a coupon code';
  end if;

  select *
  into v_coupon
  from public.coupons c
  where c.code = v_code
    and c.active = true
    and (c.starts_on is null or c.starts_on <= (now() at time zone 'America/Los_Angeles')::date)
    and (c.ends_on is null or c.ends_on >= (now() at time zone 'America/Los_Angeles')::date)
  for update;

  if not found then
    raise exception 'Coupon code is not valid';
  end if;

  if v_subtotal < v_coupon.minimum_subtotal_cents then
    raise exception 'Order subtotal does not meet the coupon minimum';
  end if;

  select coalesce(nullif(value, '')::integer, 0)
  into v_shipping_cents
  from public.app_settings
  where key = 'shipping_flat_cents';

  v_shipping_cents := greatest(coalesce(v_shipping_cents, 0), 0);

  if v_fulfillment_method <> 'shipping' then
    v_shipping_cents := 0;
  end if;

  if v_coupon.applies_to = 'shipping' and v_shipping_cents <= 0 then
    raise exception 'Coupon only applies to shipping orders';
  end if;

  v_discount_base := case v_coupon.applies_to
    when 'shipping' then v_shipping_cents
    when 'order' then v_subtotal + v_shipping_cents
    else v_subtotal
  end;

  if v_discount_base <= 0 then
    raise exception 'Coupon cannot be applied to this order';
  end if;

  if v_coupon.max_uses is not null then
    select count(*)::integer
    into v_used_count
    from public.orders o
    where o.coupon_code = v_coupon.code
      and o.fulfillment_status <> 'canceled';

    if v_used_count >= v_coupon.max_uses then
      raise exception 'Coupon code has already been used';
    end if;
  end if;

  if v_coupon.required_product_id is not null then
    select p.price_cents, p.name into v_gift_price, v_gift_name
    from public.products p
    where p.id = v_coupon.required_product_id and p.active and not p.archived;

    if not found then raise exception 'The gift certificate item is not currently available'; end if;
    if jsonb_typeof(p_items) is distinct from 'array' then
      raise exception 'Add the gift certificate item to your cart and apply the code again';
    end if;
    if not exists (
      select 1 from jsonb_array_elements(p_items) item
      where item->>'product_id' = v_coupon.required_product_id::text
        and coalesce(item->>'quantity', '') ~ '^[1-9][0-9]*$'
    ) then
      raise exception 'Add % to your cart to use this gift certificate', v_gift_name;
    end if;
    if v_coupon.applies_to <> 'items' then
      raise exception 'Free-item certificates must apply to items';
    end if;
    v_discount := v_gift_price;
  elsif v_coupon.discount_type = 'percent' then
    v_discount := floor(v_discount_base * v_coupon.percent_off / 100.0)::integer;
  else
    v_discount := v_coupon.amount_off_cents;
  end if;

  v_discount := least(v_discount, v_discount_base);

  return query
  select
    v_coupon.code,
    coalesce(v_coupon.description, ''),
    v_coupon.applies_to,
    v_discount,
    greatest(v_subtotal + v_shipping_cents - v_discount, 0);
end;
$$;

create or replace function public.validate_coupon_code(
  p_coupon_code text,
  p_subtotal_cents integer,
  p_fulfillment_method text default 'pickup'
)
returns table(code text, description text, applies_to text,
  discount_cents integer, final_total_cents integer)
language sql security definer set search_path = public
as $$
  select * from public.validate_coupon_code(
    p_coupon_code, p_subtotal_cents, p_fulfillment_method, null::jsonb
  );
$$;

revoke all on function public.validate_coupon_code(text,integer,text,jsonb) from public;
grant execute on function public.validate_coupon_code(text,integer,text,jsonb) to anon, authenticated;

create or replace function public.calculate_order_totals(
  p_subtotal_cents integer,
  p_home_bakery_subtotal_cents integer,
  p_general_product_subtotal_cents integer,
  p_discount_cents integer,
  p_coupon_applies_to text,
  p_shipping_method text,
  p_tax_state text
)
returns table(
  tax_cents integer,
  shipping_cents integer,
  final_total_cents integer
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_subtotal integer;
  v_home_bakery_subtotal integer;
  v_general_product_subtotal integer;
  v_discount integer;
  v_coupon_applies_to text;
  v_taxable_home_bakery integer;
  v_taxable_general_product integer;
  v_home_bakery_basis_points integer := 0;
  v_general_product_basis_points integer := 0;
  v_shipping_cents integer;
  v_method text;
  v_tax_enabled boolean := false;
  v_state text;
begin
  v_subtotal := greatest(coalesce(p_subtotal_cents, 0), 0);
  v_home_bakery_subtotal := greatest(coalesce(p_home_bakery_subtotal_cents, 0), 0);
  v_general_product_subtotal := greatest(coalesce(p_general_product_subtotal_cents, 0), 0);
  v_discount := greatest(coalesce(p_discount_cents, 0), 0);
  v_coupon_applies_to := lower(trim(coalesce(p_coupon_applies_to, 'items')));
  v_method := lower(trim(coalesce(p_shipping_method, 'pickup')));

  if v_method not in ('pickup', 'shipping') then
    raise exception 'Invalid fulfillment method';
  end if;

  if v_home_bakery_subtotal + v_general_product_subtotal = 0 and v_subtotal > 0 then
    v_home_bakery_subtotal := v_subtotal;
  end if;

  if v_home_bakery_subtotal + v_general_product_subtotal <> v_subtotal then
    v_subtotal := v_home_bakery_subtotal + v_general_product_subtotal;
  end if;

  select lower(coalesce(nullif(value, ''), 'false')) in ('true','1','yes','on')
  into v_tax_enabled
  from public.app_settings
  where key = 'tax_enabled';

  v_tax_enabled := coalesce(v_tax_enabled, false);

  v_state := upper(nullif(trim(coalesce(p_tax_state, '')), ''));

  if v_state is null then
    select upper(nullif(trim(value), ''))
    into v_state
    from public.app_settings
    where key = 'business_state';
  end if;

  v_state := coalesce(v_state, 'NV');

  select coalesce(nullif(value, '')::integer, 0)
  into v_shipping_cents
  from public.app_settings
  where key = 'shipping_flat_cents';

  if v_method <> 'shipping' then
    v_shipping_cents := 0;
  end if;

  v_shipping_cents := greatest(coalesce(v_shipping_cents, 0), 0);
  v_discount := least(v_discount, v_subtotal + v_shipping_cents);

  if v_tax_enabled then
    select
      coalesce(home_bakery_basis_points, 0),
      coalesce(general_product_basis_points, 0)
    into v_home_bakery_basis_points, v_general_product_basis_points
    from public.sales_tax_rates
    where state_code = v_state;
  end if;

  if v_coupon_applies_to in ('items', 'order') and v_subtotal > 0 then
    v_taxable_home_bakery := greatest(
      v_home_bakery_subtotal - round(least(v_discount, v_subtotal) * v_home_bakery_subtotal / v_subtotal::numeric)::integer,
      0
    );
    v_taxable_general_product := greatest(
      v_general_product_subtotal - round(least(v_discount, v_subtotal) * v_general_product_subtotal / v_subtotal::numeric)::integer,
      0
    );
  else
    v_taxable_home_bakery := v_home_bakery_subtotal;
    v_taxable_general_product := v_general_product_subtotal;
  end if;

  return query
  select
    round(v_taxable_home_bakery * coalesce(v_home_bakery_basis_points, 0) / 10000.0)::integer
      + round(v_taxable_general_product * coalesce(v_general_product_basis_points, 0) / 10000.0)::integer,
    v_shipping_cents,
    v_subtotal
      + round(v_taxable_home_bakery * coalesce(v_home_bakery_basis_points, 0) / 10000.0)::integer
      + round(v_taxable_general_product * coalesce(v_general_product_basis_points, 0) / 10000.0)::integer
      + v_shipping_cents
      - v_discount;
end;
$$;

create or replace function public.calculate_order_totals(
  p_subtotal_cents integer,
  p_discount_cents integer,
  p_coupon_applies_to text,
  p_shipping_method text
)
returns table(
  tax_cents integer,
  shipping_cents integer,
  final_total_cents integer
)
language sql
security definer
set search_path = public
as $$
  select *
  from public.calculate_order_totals(
    p_subtotal_cents,
    p_subtotal_cents,
    0,
    p_discount_cents,
    p_coupon_applies_to,
    p_shipping_method,
    null
  );
$$;

create or replace function public.bath_bomb_bundle_discount(
  p_items jsonb
)
returns integer
language sql
security definer
set search_path = public
as $$
  with bath_bomb_items as (
    select coalesce((item->>'quantity')::integer, 0) as quantity
    from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) item
    join public.products p
      on p.id = (item->>'product_id')::uuid
    where lower(trim(coalesce(p.display_group, ''))) = 'bath bombs'
      and coalesce((item->>'quantity'), '') ~ '^[0-9]+$'
  )
  select (coalesce(sum(quantity), 0)::integer / 4) * 200
  from bath_bomb_items;
$$;

create or replace function public.foaming_hand_soap_bundle_discount(
  p_items jsonb
)
returns integer
language sql
security definer
set search_path = public
as $$
  with soap_items as (
    select coalesce((item->>'quantity')::integer, 0) as quantity
    from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) item
    join public.products p
      on p.id = (item->>'product_id')::uuid
    where lower(trim(coalesce(p.display_group, ''))) = 'foaming hand soap'
      and coalesce((item->>'quantity'), '') ~ '^[0-9]+$'
  )
  select (coalesce(sum(quantity), 0)::integer / 2) * 200
  from soap_items;
$$;

create or replace function public.product_bundle_discount(
  p_items jsonb
)
returns integer
language sql
security definer
set search_path = public
as $$
  select public.bath_bomb_bundle_discount(p_items)
    + public.foaming_hand_soap_bundle_discount(p_items);
$$;

create or replace function public.flight_box_price(
  p_choices jsonb
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_choice text;
  v_price integer;
  v_total integer := 0;
begin
  if jsonb_typeof(p_choices) is distinct from 'array'
    or jsonb_array_length(p_choices) <> 4 then
    raise exception 'Each flight box must include exactly four mini loaves';
  end if;

  for v_choice in select value from jsonb_array_elements_text(p_choices)
  loop
    select p.mini_price_cents
    into v_price
    from public.products p
    where p.id = v_choice::uuid
      and p.active = true
      and p.archived = false
      and p.flight_eligible = true
      and p.product_type = 'standard'
      and p.mini_price_cents is not null;

    if not found then
      raise exception 'One of the selected mini loaves is not currently available';
    end if;

    v_total := v_total + v_price;
  end loop;

  return v_total;
end;
$$;

create or replace function public.flight_box_description(
  p_choices jsonb
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_description text;
begin
  perform public.flight_box_price(p_choices);

  select string_agg(
    'Loaf ' || choice.ordinality || ': ' || p.name ||
      ' [$' || to_char(p.mini_price_cents::numeric / 100, 'FM9999990.00') || ']',
    E'\n' order by choice.ordinality
  )
  into v_description
  from jsonb_array_elements_text(p_choices) with ordinality as choice(product_id, ordinality)
  join public.products p on p.id = choice.product_id::uuid;

  return v_description;
end;
$$;

create or replace function public.place_order(
  p_pickup_date_id uuid,
  p_customer_name text,
  p_customer_email text,
  p_customer_phone text,
  p_notes text,
  p_payment_method text,
  p_invoice_requested boolean,
  p_coupon_code text,
  p_fulfillment_method text,
  p_shipping_address text,
  p_tip_cents integer,
  p_reward_type text,
  p_items jsonb
)
returns table(order_id uuid, order_code text, total_cents integer)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_capacity integer;
  v_current integer;
  v_requested integer;
  v_total integer;
  v_home_bakery_total integer;
  v_general_product_total integer;
  v_item_count integer;
  v_order_id uuid;
  v_order_code text;
  v_item jsonb;
  v_quantity integer;
  v_price integer;
  v_capacity_units integer;
  v_shippable boolean;
  v_tax_category text;
  v_track_inventory boolean;
  v_inventory_quantity integer;
  v_coupon record;
  v_coupon_code text;
  v_coupon_applies_to text;
  v_discount integer;
  v_bundle_discount integer;
  v_totals record;
  v_fulfillment_method text;
  v_shipping_address text;
  v_tip integer;
  v_phone text;
  v_reward_type text;
  v_reward_discount integer := 0;
  v_reward_status record;
  v_product_type text;
  v_item_note text;
begin
  if p_payment_method not in ('Venmo', 'Zelle', 'PayPal', 'CashApp', 'CashAtPickup') then
    raise exception 'Invalid payment method';
  end if;

  if nullif(trim(p_customer_name), '') is null
    or nullif(trim(p_customer_phone), '') is null then
    raise exception 'Customer name and phone are required';
  end if;

  if length(regexp_replace(p_customer_phone, '\D', '', 'g')) <> 10 then
    raise exception 'A 10-digit phone number is required';
  end if;

  v_phone := regexp_replace(p_customer_phone, '\D', '', 'g');
  v_reward_type := lower(nullif(trim(coalesce(p_reward_type, '')), ''));

  if v_reward_type is not null and v_reward_type not in ('bread', 'granola') then
    raise exception 'Invalid reward selection';
  end if;

  if coalesce(p_invoice_requested, false)
    and nullif(trim(coalesce(p_customer_email, '')), '') is null then
    raise exception 'Email is required when an invoice is requested';
  end if;

  if jsonb_typeof(p_items) is distinct from 'array' then
    raise exception 'Order items must be an array';
  end if;

  v_fulfillment_method := lower(trim(coalesce(p_fulfillment_method, 'pickup')));
  v_shipping_address := nullif(trim(coalesce(p_shipping_address, '')), '');
  v_tip := greatest(coalesce(p_tip_cents, 0), 0);

  if v_fulfillment_method not in ('pickup', 'shipping') then
    raise exception 'Invalid fulfillment method';
  end if;

  if v_fulfillment_method = 'shipping' and v_shipping_address is null then
    raise exception 'Shipping address is required';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(p_items) item
    where (item->>'product_id') is null
      or (item->>'quantity') is null
      or (item->>'quantity') !~ '^[0-9]+$'
      or (item->>'quantity')::integer <= 0
  ) then
    raise exception 'Every order item must include a product and positive quantity';
  end if;

  -- Lock the pickup-date row so two customers cannot claim the same final spots.
  select capacity
  into v_capacity
  from pickup_dates
  where id = p_pickup_date_id
    and is_open = true
    and (now() at time zone 'America/Los_Angeles') < (
      pickup_date
      - (((extract(dow from pickup_date)::integer - 3 + 7) % 7) * interval '1 day')
      + time '17:00'
    )
  for update;

  if not found then
    raise exception 'Pickup date is closed, past, or past the Wednesday 5 PM ordering cutoff';
  end if;

  select coalesce(sum(o.total_loaves), 0)::integer
  into v_current
  from public.orders o
  where o.pickup_date_id = p_pickup_date_id
    and o.fulfillment_status <> 'canceled';

  v_total := 0;
  v_home_bakery_total := 0;
  v_general_product_total := 0;
  v_item_count := 0;
  v_requested := 0;

  for v_item in
    select * from jsonb_array_elements(p_items)
  loop
    v_quantity := (v_item->>'quantity')::integer;

    select price_cents, capacity_units, shippable, tax_category, track_inventory, inventory_quantity, product_type
    into v_price, v_capacity_units, v_shippable, v_tax_category, v_track_inventory, v_inventory_quantity, v_product_type
    from products
    where id = (v_item->>'product_id')::uuid
      and active = true
    for update;

    if v_price is null then
      raise exception 'Invalid product';
    end if;

    if v_product_type = 'flight_box' then
      if v_quantity <> 1 then
        raise exception 'Each configured flight box must be submitted separately';
      end if;
      v_price := public.flight_box_price(v_item->'flight_choices');
    end if;

    if coalesce(v_track_inventory, false) and v_inventory_quantity < v_quantity then
      raise exception 'Not enough inventory available';
    end if;

    v_total := v_total + v_price * v_quantity;
    if v_tax_category = 'general_product' then
      v_general_product_total := v_general_product_total + v_price * v_quantity;
    else
      v_home_bakery_total := v_home_bakery_total + v_price * v_quantity;
    end if;
    v_item_count := v_item_count + v_quantity;
    v_requested := v_requested + v_capacity_units * v_quantity;
  end loop;

  if v_item_count <= 0 then
    raise exception 'Order must contain at least one item';
  end if;

  if v_current + v_requested > v_capacity then
    raise exception 'Not enough capacity';
  end if;

  v_coupon_code := upper(trim(coalesce(p_coupon_code, '')));
  v_coupon_applies_to := null;
  v_bundle_discount := public.product_bundle_discount(p_items);
  v_discount := v_bundle_discount;

  if v_reward_type is not null and v_coupon_code <> '' then
    raise exception 'Rewards cannot be combined with a coupon code';
  end if;

  if v_reward_type is not null then
    perform pg_advisory_xact_lock(hashtext('customer-reward:' || v_phone));

    select *
    into v_reward_status
    from public.get_customer_rewards(v_phone);

    if v_reward_type = 'bread' then
      if coalesce(v_reward_status.bread_rewards_available, 0) < 1 then
        raise exception 'A bread reward is no longer available for this phone number';
      end if;

      select max(p.price_cents)
      into v_reward_discount
      from jsonb_array_elements(p_items) item
      join public.products p on p.id = (item->>'product_id')::uuid
      where lower(trim(p.name)) = 'classic white'
        and (item->>'quantity')::integer > 0;

      if coalesce(v_reward_discount, 0) <= 0 then
        raise exception 'Add a Classic White loaf to use a bread reward';
      end if;
    else
      select least(
        1200,
        coalesce(sum(p.price_cents * (item->>'quantity')::integer), 0)::integer
      )
      into v_reward_discount
      from jsonb_array_elements(p_items) item
      join public.products p on p.id = (item->>'product_id')::uuid
      where (
        lower(trim(coalesce(p.display_group, ''))) = 'homemade granola'
        or lower(trim(p.name)) like '%granola%'
        or lower(trim(p.name)) like 'toasted coconut almond%'
      )
        and (item->>'quantity')::integer > 0;

      if coalesce(v_reward_discount, 0) <= 0 then
        raise exception 'Add a granola bag to use a granola reward';
      end if;
    end if;

    v_discount := v_discount + v_reward_discount;
  end if;

  if v_coupon_code <> '' then
    select *
    into v_coupon
    from public.validate_coupon_code(
      v_coupon_code,
      greatest(v_total - v_bundle_discount, 0),
      v_fulfillment_method,
      p_items
    );

    v_coupon_code := v_coupon.code;
    v_coupon_applies_to := v_coupon.applies_to;
    v_discount := v_bundle_discount + v_coupon.discount_cents;
  else
    v_coupon_code := null;
  end if;

  if v_bundle_discount > 0 or v_reward_discount > 0 then
    v_coupon_applies_to := 'items';
  end if;

  select *
  into v_totals
  from public.calculate_order_totals(
    v_total,
    v_home_bakery_total,
    v_general_product_total,
    v_discount,
    v_coupon_applies_to,
    v_fulfillment_method,
    case
      when v_fulfillment_method = 'shipping' then regexp_replace(v_shipping_address, '^.*, ([A-Za-z]{2}) [0-9-]+$', '\1')
      else null
    end
  );

  insert into orders (
    pickup_date_id,
    customer_name,
    customer_email,
    customer_phone,
    notes,
    payment_method,
    invoice_requested,
    coupon_code,
    coupon_applies_to,
    reward_type,
    reward_discount_cents,
    subtotal_cents,
    discount_cents,
    tip_cents,
    tax_cents,
    shipping_cents,
    total_cents,
    total_loaves,
    fulfillment_method,
    shipping_address
  )
  values (
    p_pickup_date_id,
    trim(p_customer_name),
    nullif(trim(coalesce(p_customer_email, '')), ''),
    trim(p_customer_phone),
    nullif(p_notes, ''),
    p_payment_method,
    coalesce(p_invoice_requested, false),
    v_coupon_code,
    v_coupon_applies_to,
    v_reward_type,
    v_reward_discount,
    v_total,
    v_discount,
    v_tip,
    v_totals.tax_cents,
    v_totals.shipping_cents,
    v_totals.final_total_cents + v_tip,
    v_requested,
    v_fulfillment_method,
    case when v_fulfillment_method = 'shipping' then v_shipping_address else null end
  )
  returning id into v_order_id;

  select orders.order_code
  into v_order_code
  from orders
  where id = v_order_id;

  for v_item in
    select * from jsonb_array_elements(p_items)
  loop
    perform public.adjust_product_inventory(
      (v_item->>'product_id')::uuid,
      (v_item->>'quantity')::integer
    );

    select price_cents, product_type
    into v_price, v_product_type
    from products
    where id = (v_item->>'product_id')::uuid;

    v_item_note := nullif(trim(coalesce(v_item->>'item_note', '')), '');

    if v_product_type = 'flight_box' then
      v_price := public.flight_box_price(v_item->'flight_choices');
      v_item_note := concat_ws(E'\n', public.flight_box_description(v_item->'flight_choices'), v_item_note);
    end if;

    insert into order_items (
      order_id,
      product_id,
      item_note,
      quantity,
      unit_price_cents
    )
    values (
      v_order_id,
      (v_item->>'product_id')::uuid,
      v_item_note,
      (v_item->>'quantity')::integer,
      v_price
    );
  end loop;

  return query select v_order_id, v_order_code, v_totals.final_total_cents + v_tip;
end;
$$;

create or replace function public.update_order_payment_method(
  p_order_code text,
  p_payment_method text
)
returns table(order_id uuid, order_code text, payment_method text)
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_payment_method not in ('Venmo', 'Zelle', 'PayPal', 'CashApp', 'CashAtPickup') then
    raise exception 'Invalid payment method';
  end if;

  update orders
  set payment_method = p_payment_method
  where orders.order_code = upper(trim(p_order_code));

  if not found then
    raise exception 'Order not found';
  end if;

  return query
  select orders.id, orders.order_code, orders.payment_method
  from orders
  where orders.order_code = upper(trim(p_order_code));
end;
$$;

create or replace function public.get_order_invoice(
  p_order_code text
)
returns table(
  order_code text,
  pickup_date date,
  customer_name text,
  customer_email text,
  customer_phone text,
  notes text,
  payment_method text,
  invoice_requested boolean,
  coupon_code text,
  coupon_applies_to text,
  reward_type text,
  reward_discount_cents integer,
  subtotal_cents integer,
  discount_cents integer,
  tip_cents integer,
  tax_cents integer,
  shipping_cents integer,
  total_cents integer,
  total_loaves integer,
  fulfillment_method text,
  shipping_address text,
  created_at timestamptz,
  items jsonb
)
language plpgsql
security definer
set search_path = public
as $$
begin
  return query
  select
    o.order_code,
    d.pickup_date,
    o.customer_name,
    o.customer_email,
    o.customer_phone,
    o.notes,
    o.payment_method,
    o.invoice_requested,
    o.coupon_code,
    o.coupon_applies_to,
    o.reward_type,
    o.reward_discount_cents,
    o.subtotal_cents,
    o.discount_cents,
    o.tip_cents,
    o.tax_cents,
    o.shipping_cents,
    o.total_cents,
    o.total_loaves,
    o.fulfillment_method,
    o.shipping_address,
    o.created_at,
    coalesce(
      jsonb_agg(
        jsonb_build_object(
          'name', coalesce(oi.custom_name, p.name),
          'quantity', oi.quantity,
          'item_note', oi.item_note,
          'label_ingredients', coalesce(
            p.label_ingredients,
            case when p.description ilike '%ingredients:%' then p.description else null end
          ),
          'label_net_weight', p.label_net_weight,
          'label_mini_net_weight', p.label_mini_net_weight,
          'unit_price_cents', oi.unit_price_cents,
          'display_group', p.display_group,
          'option_label', p.option_label,
          'image_url', p.image_url,
          'shippable', p.shippable
        )
        order by coalesce(p.display_group, oi.custom_name, p.name), p.sort_order, coalesce(p.option_label, oi.custom_name, p.name), p.name
      ) filter (where oi.id is not null),
      '[]'::jsonb
    ) as items
  from public.orders o
  join public.pickup_dates d on d.id = o.pickup_date_id
  left join public.order_items oi on oi.order_id = o.id
  left join public.products p on p.id = oi.product_id
  where o.order_code = upper(trim(p_order_code))
  group by o.id, d.pickup_date;
end;
$$;

create or replace function public.get_sheet_sync_orders(
  p_sync_token text
)
returns table(
  order_code text,
  pickup_date date,
  created_at timestamptz,
  customer_name text,
  customer_email text,
  customer_phone text,
  payment_method text,
  payment_status text,
  fulfillment_status text,
  archived boolean,
  invoice_requested boolean,
  invoice_sent boolean,
  coupon_code text,
  coupon_applies_to text,
  reward_type text,
  reward_discount_cents integer,
  subtotal_cents integer,
  discount_cents integer,
  tip_cents integer,
  tax_cents integer,
  shipping_cents integer,
  total_cents integer,
  total_loaves integer,
  fulfillment_method text,
  shipping_address text,
  notes text,
  items jsonb
)
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (
    select 1
    from public.app_settings
    where key = 'google_sheet_sync_token'
      and value = p_sync_token
  ) then
    raise exception 'Invalid sync token';
  end if;

  return query
  select
    o.order_code,
    d.pickup_date,
    o.created_at,
    o.customer_name,
    o.customer_email,
    o.customer_phone,
    o.payment_method,
    o.payment_status,
    o.fulfillment_status,
    o.archived,
    o.invoice_requested,
    o.invoice_sent,
    o.coupon_code,
    o.coupon_applies_to,
    o.reward_type,
    o.reward_discount_cents,
    o.subtotal_cents,
    o.discount_cents,
    o.tip_cents,
    o.tax_cents,
    o.shipping_cents,
    o.total_cents,
    o.total_loaves,
    o.fulfillment_method,
    o.shipping_address,
    o.notes,
    coalesce(
      jsonb_agg(
        jsonb_build_object(
          'product_name',
            case
              when oi.custom_name is not null
                then oi.custom_name
              when p.display_group is not null and p.option_label is not null
                then p.display_group || ' - ' || p.option_label
              else p.name
            end,
          'quantity', oi.quantity,
          'item_note', oi.item_note,
          'unit_price_cents', oi.unit_price_cents
        )
        order by coalesce(p.display_group, oi.custom_name, p.name), coalesce(p.option_label, oi.custom_name, p.name), p.name
      ) filter (where oi.id is not null),
      '[]'::jsonb
    ) as items
  from public.orders o
  join public.pickup_dates d on d.id = o.pickup_date_id
  left join public.order_items oi on oi.order_id = o.id
  left join public.products p on p.id = oi.product_id
  group by o.id, d.pickup_date
  order by d.pickup_date asc, o.created_at asc;
end;
$$;

create or replace function public.mark_sheet_invoice_sent(
  p_sync_token text,
  p_order_code text
)
returns table(order_code text, invoice_requested boolean, invoice_sent boolean)
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (
    select 1
    from public.app_settings
    where key = 'google_sheet_sync_token'
      and value = p_sync_token
  ) then
    raise exception 'Invalid sync token';
  end if;

  update public.orders
  set
    invoice_requested = true,
    invoice_sent = true
  where orders.order_code = upper(trim(p_order_code));

  if not found then
    raise exception 'Order not found';
  end if;

  return query
  select o.order_code, o.invoice_requested, o.invoice_sent
  from public.orders o
  where o.order_code = upper(trim(p_order_code));
end;
$$;

create or replace function public.admin_list_orders(
  p_include_archived boolean default false
)
returns table(
  order_id uuid,
  order_code text,
  pickup_date_id uuid,
  pickup_date date,
  customer_name text,
  customer_email text,
  customer_phone text,
  notes text,
  payment_method text,
  payment_status text,
  fulfillment_status text,
  archived boolean,
  invoice_requested boolean,
  invoice_sent boolean,
  coupon_code text,
  coupon_applies_to text,
  reward_type text,
  reward_discount_cents integer,
  subtotal_cents integer,
  discount_cents integer,
  tip_cents integer,
  tax_cents integer,
  shipping_cents integer,
  total_cents integer,
  total_loaves integer,
  fulfillment_method text,
  shipping_address text,
  created_at timestamptz,
  items jsonb
)
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;

  return query
  select
    o.id,
    o.order_code,
    o.pickup_date_id,
    d.pickup_date,
    o.customer_name,
    o.customer_email,
    o.customer_phone,
    o.notes,
    o.payment_method,
    o.payment_status,
    o.fulfillment_status,
    o.archived,
    o.invoice_requested,
    o.invoice_sent,
    o.coupon_code,
    o.coupon_applies_to,
    o.reward_type,
    o.reward_discount_cents,
    o.subtotal_cents,
    o.discount_cents,
    o.tip_cents,
    o.tax_cents,
    o.shipping_cents,
    o.total_cents,
    o.total_loaves,
    o.fulfillment_method,
    o.shipping_address,
    o.created_at,
    coalesce(
      jsonb_agg(
        jsonb_build_object(
          'id', oi.id,
          'product_id', oi.product_id,
          'name', coalesce(oi.custom_name, p.name),
          'quantity', oi.quantity,
          'item_note', oi.item_note,
          'label_ingredients', coalesce(
            p.label_ingredients,
            case when p.description ilike '%ingredients:%' then p.description else null end
          ),
          'label_net_weight', p.label_net_weight,
          'label_mini_net_weight', p.label_mini_net_weight,
          'unit_price_cents', oi.unit_price_cents,
          'tax_category', coalesce(p.tax_category, oi.custom_tax_category, 'home_bakery'),
          'capacity_units', coalesce(p.capacity_units, oi.custom_capacity_units, 0),
          'category', p.category,
          'product_type', p.product_type,
          'display_group', p.display_group,
          'option_label', p.option_label,
          'shippable', p.shippable
        )
        order by coalesce(p.display_group, oi.custom_name, p.name), coalesce(p.option_label, oi.custom_name, p.name), p.name
      ) filter (where oi.id is not null),
      '[]'::jsonb
    ) as items
  from orders o
  join pickup_dates d on d.id = o.pickup_date_id
  left join order_items oi on oi.order_id = o.id
  left join products p on p.id = oi.product_id
  where p_include_archived or not o.archived
  group by o.id, d.pickup_date
  order by d.pickup_date asc, o.created_at asc;
end;
$$;

create or replace function public.admin_update_order_status(
  p_order_id uuid,
  p_pickup_date_id uuid,
  p_payment_method text,
  p_payment_status text,
  p_fulfillment_status text,
  p_archived boolean,
  p_invoice_requested boolean,
  p_invoice_sent boolean,
  p_customer_email text,
  p_customer_phone text
)
returns table(
  order_id uuid,
  payment_status text,
  fulfillment_status text,
  archived boolean,
  invoice_requested boolean,
  invoice_sent boolean,
  customer_email text,
  customer_phone text
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order record;
  v_capacity integer;
  v_existing_loaves integer;
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;

  select o.id, o.pickup_date_id, o.total_loaves, o.fulfillment_status
  into v_order
  from public.orders o
  where o.id = p_order_id
  for update;

  if v_order.id is null then
    raise exception 'Order not found';
  end if;

  select capacity
  into v_capacity
  from public.pickup_dates
  where id = p_pickup_date_id
  for update;

  if v_capacity is null then
    raise exception 'Pickup date not found';
  end if;

  if p_payment_method not in ('Venmo','Zelle','PayPal','CashApp','CashAtPickup') then
    raise exception 'Invalid payment method';
  end if;

  if p_payment_status not in ('pending','paid','refunded','canceled') then
    raise exception 'Invalid payment status';
  end if;

  if p_fulfillment_status not in ('new','prepping','ready','fulfilled','canceled') then
    raise exception 'Invalid fulfillment status';
  end if;

  if p_fulfillment_status <> 'canceled' then
    select coalesce(sum(o.total_loaves), 0)
    into v_existing_loaves
    from public.orders o
    where o.pickup_date_id = p_pickup_date_id
      and o.id <> p_order_id
      and o.fulfillment_status <> 'canceled';

    if v_existing_loaves + coalesce(v_order.total_loaves, 0) > v_capacity then
      raise exception 'This pickup date only has % loaf spots left', greatest(v_capacity - v_existing_loaves, 0);
    end if;
  end if;

  if (coalesce(p_invoice_requested, false) or coalesce(p_invoice_sent, false))
    and nullif(trim(coalesce(p_customer_email, '')), '') is null then
    raise exception 'Receipt email is required when a receipt is requested';
  end if;

  if v_order.fulfillment_status <> 'canceled' and p_fulfillment_status = 'canceled' then
    perform public.adjust_product_inventory(oi.product_id, -oi.quantity)
    from public.order_items oi
    where oi.order_id = p_order_id
      and oi.product_id is not null;
  elsif v_order.fulfillment_status = 'canceled' and p_fulfillment_status <> 'canceled' then
    perform public.adjust_product_inventory(oi.product_id, oi.quantity)
    from public.order_items oi
    where oi.order_id = p_order_id
      and oi.product_id is not null;
  end if;

  update public.orders as o
  set
    pickup_date_id = p_pickup_date_id,
    payment_method = p_payment_method,
    payment_status = p_payment_status,
    fulfillment_status = p_fulfillment_status,
    archived = p_archived,
    invoice_requested = coalesce(p_invoice_requested, false) or coalesce(p_invoice_sent, false),
    invoice_sent = coalesce(p_invoice_sent, false),
    customer_email = nullif(trim(coalesce(p_customer_email, '')), ''),
    customer_phone = trim(coalesce(p_customer_phone, ''))
  where o.id = p_order_id;

  if not found then
    raise exception 'Order not found';
  end if;

  return query
  select
    o.id,
    o.payment_status,
    o.fulfillment_status,
    o.archived,
    o.invoice_requested,
    o.invoice_sent,
    o.customer_email,
    o.customer_phone
  from public.orders o
  where o.id = p_order_id;
end;
$$;

create or replace function public.admin_update_order_items(
  p_order_id uuid,
  p_discount_cents integer,
  p_tip_cents integer,
  p_items jsonb
)
returns table(order_id uuid, subtotal_cents integer, discount_cents integer, tip_cents integer, tax_cents integer, shipping_cents integer, total_cents integer, total_loaves integer)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order record;
  v_capacity integer;
  v_existing_loaves integer;
  v_subtotal integer := 0;
  v_home_bakery_subtotal integer := 0;
  v_general_product_subtotal integer := 0;
  v_total_loaves integer := 0;
  v_discount integer := greatest(coalesce(p_discount_cents, 0), 0);
  v_bundle_discount integer := 0;
  v_tip integer := greatest(coalesce(p_tip_cents, 0), 0);
  v_totals record;
  v_item jsonb;
  v_product_id uuid;
  v_custom_name text;
  v_tax_category text;
  v_quantity integer;
  v_unit_price_cents integer;
  v_loaf_spots integer;
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;

  if coalesce(jsonb_typeof(p_items), '') <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Add at least one order item';
  end if;

  select
    o.id,
    o.pickup_date_id,
    o.coupon_applies_to,
    o.reward_discount_cents,
    o.fulfillment_method,
    o.fulfillment_status
  into v_order
  from public.orders o
  where o.id = p_order_id
  for update;

  if v_order.id is null then
    raise exception 'Order not found';
  end if;

  select capacity
  into v_capacity
  from public.pickup_dates
  where id = v_order.pickup_date_id
  for update;

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_product_id := null;
    v_custom_name := nullif(trim(coalesce(v_item->>'name', '')), '');
    v_quantity := coalesce((v_item->>'quantity')::integer, 0);
    v_unit_price_cents := coalesce((v_item->>'unit_price_cents')::integer, 0);
    v_loaf_spots := greatest(coalesce((v_item->>'loaf_spots')::integer, 0), 0);
    v_tax_category := lower(trim(coalesce(v_item->>'tax_category', 'home_bakery')));

    if nullif(trim(coalesce(v_item->>'product_id', '')), '') is not null then
      v_product_id := (v_item->>'product_id')::uuid;

      select
        coalesce(p.tax_category, 'home_bakery'),
        greatest(coalesce(p.capacity_units, 0), 0) * greatest(v_quantity, 0)
      into v_tax_category, v_loaf_spots
      from public.products p
      where p.id = v_product_id;

      if v_tax_category is null then
        raise exception 'Product not found';
      end if;
    elsif v_custom_name is null then
      raise exception 'Each custom item needs a name';
    end if;

    if v_quantity <= 0 then
      raise exception 'Each item quantity must be at least 1';
    end if;

    if v_unit_price_cents < 0 then
      raise exception 'Item prices cannot be negative';
    end if;

    if v_tax_category not in ('home_bakery','general_product') then
      raise exception 'Invalid item tax type';
    end if;

    v_subtotal := v_subtotal + (v_quantity * v_unit_price_cents);
    v_total_loaves := v_total_loaves + v_loaf_spots;

    if v_tax_category = 'general_product' then
      v_general_product_subtotal := v_general_product_subtotal + (v_quantity * v_unit_price_cents);
    else
      v_home_bakery_subtotal := v_home_bakery_subtotal + (v_quantity * v_unit_price_cents);
    end if;
  end loop;

  if v_order.fulfillment_status <> 'canceled' then
    select coalesce(sum(o.total_loaves), 0)
    into v_existing_loaves
    from public.orders o
    where o.pickup_date_id = v_order.pickup_date_id
      and o.id <> p_order_id
      and o.fulfillment_status <> 'canceled';

    if v_existing_loaves + v_total_loaves > v_capacity then
      raise exception 'This pickup date only has % loaf spots left', greatest(v_capacity - v_existing_loaves, 0);
    end if;
  end if;

  v_bundle_discount := public.product_bundle_discount(p_items);
  v_discount := v_discount + v_bundle_discount + coalesce(v_order.reward_discount_cents, 0);

  if v_discount > v_subtotal then
    raise exception 'Discount cannot be more than the item subtotal';
  end if;

  if v_order.fulfillment_status <> 'canceled' then
    perform public.adjust_product_inventory(oi.product_id, -oi.quantity)
    from public.order_items oi
    where oi.order_id = p_order_id
      and oi.product_id is not null;

    for v_item in select * from jsonb_array_elements(p_items)
    loop
      if nullif(trim(coalesce(v_item->>'product_id', '')), '') is not null then
        perform public.adjust_product_inventory(
          (v_item->>'product_id')::uuid,
          (v_item->>'quantity')::integer
        );
      end if;
    end loop;
  end if;

  select *
  into v_totals
  from public.calculate_order_totals(
    v_subtotal,
    v_home_bakery_subtotal,
    v_general_product_subtotal,
    v_discount,
    coalesce(v_order.coupon_applies_to, 'items'),
    v_order.fulfillment_method,
    null
  );

  delete from public.order_items
  where order_items.order_id = p_order_id;

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_product_id := null;
    v_custom_name := nullif(trim(coalesce(v_item->>'name', '')), '');

    if nullif(trim(coalesce(v_item->>'product_id', '')), '') is not null then
      v_product_id := (v_item->>'product_id')::uuid;
      v_custom_name := null;
    end if;

    insert into public.order_items (
      order_id,
      product_id,
      custom_name,
      custom_tax_category,
      custom_capacity_units,
      item_note,
      quantity,
      unit_price_cents
    )
    values (
      p_order_id,
      v_product_id,
      v_custom_name,
      lower(trim(coalesce(v_item->>'tax_category', 'home_bakery'))),
      case
        when v_product_id is null
          then (greatest(coalesce((v_item->>'loaf_spots')::integer, 0), 0) / greatest((v_item->>'quantity')::integer, 1))::integer
        else 0
      end,
      nullif(trim(coalesce(v_item->>'item_note', '')), ''),
      (v_item->>'quantity')::integer,
      (v_item->>'unit_price_cents')::integer
    );
  end loop;

  update public.orders as o
  set
    subtotal_cents = v_subtotal,
    discount_cents = v_discount,
    tip_cents = v_tip,
    tax_cents = v_totals.tax_cents,
    shipping_cents = v_totals.shipping_cents,
    total_cents = v_totals.final_total_cents + v_tip,
    total_loaves = v_total_loaves,
    invoice_sent = false
  where o.id = p_order_id;

  return query
  select
    o.id,
    o.subtotal_cents,
    o.discount_cents,
    o.tip_cents,
    o.tax_cents,
    o.shipping_cents,
    o.total_cents,
    o.total_loaves
  from public.orders o
  where o.id = p_order_id;
end;
$$;
create or replace function public.admin_archive_orders_for_pickup_date(
  p_pickup_date date
)
returns table(pickup_date date, archived_count integer)
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;

  if p_pickup_date is null then
    raise exception 'Pickup date is required';
  end if;

  update public.orders as o
  set archived = true
  from public.pickup_dates as d
  where d.id = o.pickup_date_id
    and d.pickup_date = p_pickup_date
    and o.archived = false;

  get diagnostics archived_count = row_count;
  pickup_date := p_pickup_date;

  return next;
end;
$$;

create or replace function public.admin_create_manual_order(
  p_pickup_date_id uuid,
  p_special_pickup_date date,
  p_customer_name text,
  p_customer_email text,
  p_customer_phone text,
  p_notes text,
  p_payment_method text,
  p_payment_status text,
  p_fulfillment_status text,
  p_total_loaves integer,
  p_discount_cents integer,
  p_items jsonb
)
returns table(order_id uuid, order_code text, total_cents integer)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order_id uuid;
  v_order_code text;
  v_pickup_date_id uuid;
  v_capacity integer;
  v_existing_loaves integer;
  v_total_loaves integer := greatest(coalesce(p_total_loaves, 0), 0);
  v_calculated_loaves integer := 0;
  v_subtotal integer := 0;
  v_home_bakery_subtotal integer := 0;
  v_general_product_subtotal integer := 0;
  v_discount integer := greatest(coalesce(p_discount_cents, 0), 0);
  v_bundle_discount integer := 0;
  v_totals record;
  v_item jsonb;
  v_product_id uuid;
  v_item_name text;
  v_tax_category text;
  v_quantity integer;
  v_unit_price_cents integer;
  v_item_loaf_spots integer;
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;

  if nullif(trim(coalesce(p_customer_name, '')), '') is null then
    raise exception 'Customer name is required';
  end if;

  if p_payment_method not in ('Venmo','Zelle','PayPal','CashApp','CashAtPickup') then
    raise exception 'Invalid payment method';
  end if;

  if p_payment_status not in ('pending','paid','refunded','canceled') then
    raise exception 'Invalid payment status';
  end if;

  if p_fulfillment_status not in ('new','prepping','ready','fulfilled','canceled') then
    raise exception 'Invalid fulfillment status';
  end if;

  if coalesce(jsonb_typeof(p_items), '') <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Add at least one order item';
  end if;

  if p_pickup_date_id is null and p_special_pickup_date is null then
    raise exception 'Order date is required';
  end if;

  if p_pickup_date_id is not null and p_special_pickup_date is not null then
    raise exception 'Choose an existing order date or a special date, not both';
  end if;

  if p_special_pickup_date is not null then
    insert into public.pickup_dates (pickup_date, capacity, is_open)
    values (p_special_pickup_date, greatest(14, v_total_loaves), false)
    on conflict on constraint pickup_dates_pickup_date_key
    do update set
      capacity = greatest(public.pickup_dates.capacity, excluded.capacity)
    returning id into v_pickup_date_id;
  else
    v_pickup_date_id := p_pickup_date_id;
  end if;

  select capacity
  into v_capacity
  from public.pickup_dates
  where id = v_pickup_date_id
  for update;

  if v_capacity is null then
    raise exception 'Pickup date not found';
  end if;

  select coalesce(sum(o.total_loaves), 0)
  into v_existing_loaves
  from public.orders o
  where o.pickup_date_id = v_pickup_date_id
    and o.fulfillment_status <> 'canceled';

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_product_id := null;
    v_item_name := nullif(trim(coalesce(v_item->>'name', '')), '');
    v_tax_category := lower(trim(coalesce(v_item->>'tax_category', 'home_bakery')));
    v_quantity := coalesce((v_item->>'quantity')::integer, 0);
    v_unit_price_cents := coalesce((v_item->>'unit_price_cents')::integer, 0);
    v_item_loaf_spots := greatest(coalesce((v_item->>'loaf_spots')::integer, 0), 0);

    if nullif(trim(coalesce(v_item->>'product_id', '')), '') is not null then
      v_product_id := (v_item->>'product_id')::uuid;
    end if;

    if v_item_name is null then
      raise exception 'Each item needs a name';
    end if;

    if v_quantity <= 0 then
      raise exception 'Each item quantity must be at least 1';
    end if;

    if v_unit_price_cents < 0 then
      raise exception 'Item prices cannot be negative';
    end if;

    if v_tax_category not in ('home_bakery','general_product') then
      raise exception 'Invalid item tax type';
    end if;

    v_subtotal := v_subtotal + (v_quantity * v_unit_price_cents);
    v_calculated_loaves := v_calculated_loaves + v_item_loaf_spots;
    if v_tax_category = 'general_product' then
      v_general_product_subtotal := v_general_product_subtotal + (v_quantity * v_unit_price_cents);
    else
      v_home_bakery_subtotal := v_home_bakery_subtotal + (v_quantity * v_unit_price_cents);
    end if;
  end loop;

  if v_calculated_loaves > 0 then
    v_total_loaves := v_calculated_loaves;
  end if;

  if p_fulfillment_status <> 'canceled'
    and v_existing_loaves + v_total_loaves > v_capacity then
    raise exception 'This pickup date only has % loaf spots left', greatest(v_capacity - v_existing_loaves, 0);
  end if;

  v_bundle_discount := public.product_bundle_discount(p_items);
  v_discount := v_discount + v_bundle_discount;

  if v_discount > v_subtotal then
    raise exception 'Discount cannot be more than the subtotal';
  end if;

  select *
  into v_totals
  from public.calculate_order_totals(v_subtotal, v_home_bakery_subtotal, v_general_product_subtotal, v_discount, 'items', 'pickup', null);

  insert into public.orders (
    pickup_date_id,
    customer_name,
    customer_email,
    customer_phone,
    notes,
    payment_method,
    payment_status,
    fulfillment_status,
    subtotal_cents,
    discount_cents,
    tax_cents,
    shipping_cents,
    total_cents,
    total_loaves,
    fulfillment_method,
    invoice_requested,
    invoice_sent
  )
  values (
    v_pickup_date_id,
    trim(p_customer_name),
    nullif(trim(coalesce(p_customer_email, '')), ''),
    trim(coalesce(p_customer_phone, '')),
    nullif(trim(coalesce(p_notes, '')), ''),
    p_payment_method,
    p_payment_status,
    p_fulfillment_status,
    v_subtotal,
    v_discount,
    v_totals.tax_cents,
    0,
    v_totals.final_total_cents,
    v_total_loaves,
    'pickup',
    false,
    false
  )
  returning orders.id, orders.order_code
  into v_order_id, v_order_code;

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_product_id := null;

    if nullif(trim(coalesce(v_item->>'product_id', '')), '') is not null then
      v_product_id := (v_item->>'product_id')::uuid;
    end if;

    if p_fulfillment_status <> 'canceled' and v_product_id is not null then
      perform public.adjust_product_inventory(v_product_id, (v_item->>'quantity')::integer);
    end if;

    insert into public.order_items (
      order_id,
      product_id,
      custom_name,
      custom_tax_category,
      custom_capacity_units,
      item_note,
      quantity,
      unit_price_cents
    )
    values (
      v_order_id,
      v_product_id,
      case when v_product_id is null then trim(v_item->>'name') else null end,
      lower(trim(coalesce(v_item->>'tax_category', 'home_bakery'))),
      case
        when v_product_id is null
          then (greatest(coalesce((v_item->>'loaf_spots')::integer, 0), 0) / greatest((v_item->>'quantity')::integer, 1))::integer
        else 0
      end,
      nullif(trim(coalesce(v_item->>'item_note', '')), ''),
      (v_item->>'quantity')::integer,
      (v_item->>'unit_price_cents')::integer
    );
  end loop;

  return query select v_order_id, v_order_code, v_totals.final_total_cents;
end;
$$;

create or replace function public.admin_list_pickup_dates()
returns table(
  id uuid,
  pickup_date date,
  capacity integer,
  is_open boolean,
  ordered_count integer
)
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;

  return query
  select
    s.id,
    s.pickup_date,
    s.capacity,
    s.is_open,
    s.ordered_count
  from pickup_date_status s
  order by s.pickup_date asc;
end;
$$;

create or replace function public.admin_save_pickup_date(
  p_id uuid,
  p_pickup_date date,
  p_capacity integer,
  p_is_open boolean
)
returns table(saved_id uuid, saved_pickup_date date, saved_capacity integer, saved_is_open boolean)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;

  if p_capacity <= 0 then
    raise exception 'Capacity must be greater than zero';
  end if;

  if extract(dow from p_pickup_date)::integer <> 5 then
    raise exception 'Pickup date must be a Friday';
  end if;

  if p_id is null then
    insert into public.pickup_dates (pickup_date, capacity, is_open)
    values (p_pickup_date, p_capacity, p_is_open)
    on conflict on constraint pickup_dates_pickup_date_key
    do update set
      capacity = excluded.capacity,
      is_open = excluded.is_open
    returning id into v_id;
  else
    update public.pickup_dates as d
    set
      pickup_date = p_pickup_date,
      capacity = p_capacity,
      is_open = p_is_open
    where d.id = p_id
    returning d.id into v_id;
  end if;

  if v_id is null then
    raise exception 'Pickup date not found';
  end if;

  return query
  select d.id, d.pickup_date, d.capacity, d.is_open
  from public.pickup_dates d
  where d.id = v_id;
end;
$$;

create or replace function public.admin_list_products()
returns table(
  id uuid,
  name text,
  description text,
  price_cents integer,
  capacity_units integer,
  category text,
  display_group text,
  option_label text,
  image_url text,
  label_ingredients text,
  label_net_weight text,
  label_mini_net_weight text,
  shippable boolean,
  tax_category text,
  track_inventory boolean,
  inventory_quantity integer,
  inventory_group text,
  product_type text,
  flight_eligible boolean,
  mini_price_cents integer,
  active boolean,
  archived boolean,
  sort_order integer
)
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;

  return query
  select
    p.id,
    p.name,
    p.description,
    p.price_cents,
    p.capacity_units,
    p.category,
    p.display_group,
    p.option_label,
    p.image_url,
    coalesce(
      p.label_ingredients,
      case when p.description ilike '%ingredients:%' then p.description else null end
    ),
    p.label_net_weight,
    p.label_mini_net_weight,
    p.shippable,
    p.tax_category,
    p.track_inventory,
    p.inventory_quantity,
    p.inventory_group,
    p.product_type,
    p.flight_eligible,
    p.mini_price_cents,
    p.active,
    p.archived,
    p.sort_order
  from public.products p
  order by p.category asc, coalesce(p.display_group, p.name) asc, p.sort_order asc, coalesce(p.option_label, p.name) asc;
end;
$$;

create or replace function public.admin_save_product_label(
  p_product_id uuid,
  p_label_ingredients text,
  p_label_net_weight text,
  p_label_mini_net_weight text
)
returns table(
  saved_id uuid,
  saved_label_ingredients text,
  saved_label_net_weight text,
  saved_label_mini_net_weight text
)
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;

  update public.products as p
  set
    label_ingredients = nullif(trim(coalesce(p_label_ingredients, '')), ''),
    label_net_weight = nullif(trim(coalesce(p_label_net_weight, '')), ''),
    label_mini_net_weight = nullif(trim(coalesce(p_label_mini_net_weight, '')), '')
  where p.id = p_product_id
  returning p.id, p.label_ingredients, p.label_net_weight, p.label_mini_net_weight
  into saved_id, saved_label_ingredients, saved_label_net_weight, saved_label_mini_net_weight;

  if saved_id is null then
    raise exception 'Product not found';
  end if;

  return next;
end;
$$;

create or replace function public.admin_set_product_archived(
  p_product_id uuid,
  p_archived boolean
)
returns table(saved_id uuid, saved_archived boolean, saved_active boolean)
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;

  update public.products as p
  set
    archived = coalesce(p_archived, false),
    active = case when coalesce(p_archived, false) then false else p.active end
  where p.id = p_product_id
  returning p.id, p.archived, p.active
  into saved_id, saved_archived, saved_active;

  if saved_id is null then
    raise exception 'Product not found';
  end if;

  return next;
end;
$$;

create or replace function public.normalize_customer_phone(p_phone text)
returns text
language sql
immutable
set search_path = public
as $$
  with cleaned as (
    select regexp_replace(coalesce(p_phone, ''), '\D', '', 'g') as digits
  )
  select case
    when length(digits) = 11 and left(digits, 1) = '1' then right(digits, 10)
    else digits
  end
  from cleaned;
$$;

create or replace function public.get_customer_rewards(p_customer_phone text)
returns table(
  bread_total bigint,
  granola_total bigint,
  bread_rewards_available bigint,
  granola_rewards_available bigint,
  bread_progress integer,
  granola_progress integer
)
language sql
stable
security definer
set search_path = public
as $$
  with customer_phone as (
    select public.normalize_customer_phone(p_customer_phone) as phone_key
  ),
  eligible_orders as (
    select o.id
    from public.orders o
    cross join customer_phone cp
    where o.payment_status = 'paid'
      and o.fulfillment_status <> 'canceled'
      and public.normalize_customer_phone(o.customer_phone) = cp.phone_key
      and cp.phone_key ~ '^[0-9]{10}$'
  ),
  purchases as (
    select
      coalesce(sum(
        case
          when coalesce(p.capacity_units, oi.custom_capacity_units, 0) > 0
            then oi.quantity * coalesce(p.capacity_units, oi.custom_capacity_units, 0)
          else 0
        end
      ), 0)::bigint as bread_purchases,
      coalesce(sum(
        case
          when lower(trim(coalesce(p.display_group, ''))) = 'homemade granola'
            or lower(trim(coalesce(p.name, oi.custom_name, ''))) like '%granola%'
            or lower(trim(coalesce(p.name, oi.custom_name, ''))) like 'toasted coconut almond%'
            then oi.quantity
          else 0
        end
      ), 0)::bigint as granola_purchases
    from eligible_orders eo
    join public.order_items oi on oi.order_id = eo.id
    left join public.products p on p.id = oi.product_id
  ),
  adjustments as (
    select
      coalesce(sum(ra.bread_delta), 0)::bigint as bread_adjustments,
      coalesce(sum(ra.granola_delta), 0)::bigint as granola_adjustments
    from public.reward_adjustments ra
    cross join customer_phone cp
    where ra.phone_key = cp.phone_key
  ),
  redemptions as (
    select
      count(*) filter (where o.reward_type = 'bread')::bigint * 10 as bread_redeemed,
      count(*) filter (where o.reward_type = 'granola')::bigint * 10 as granola_redeemed
    from public.orders o
    cross join customer_phone cp
    where o.fulfillment_status <> 'canceled'
      and public.normalize_customer_phone(o.customer_phone) = cp.phone_key
  ),
  totals as (
    select
      greatest(p.bread_purchases + a.bread_adjustments - r.bread_redeemed, 0)::bigint as bread_total,
      greatest(p.granola_purchases + a.granola_adjustments - r.granola_redeemed, 0)::bigint as granola_total
    from purchases p
    cross join adjustments a
    cross join redemptions r
  )
  select
    t.bread_total,
    t.granola_total,
    (t.bread_total / 10)::bigint,
    (t.granola_total / 10)::bigint,
    mod(t.bread_total, 10)::integer,
    mod(t.granola_total, 10)::integer
  from totals t;
$$;

create or replace function public.admin_list_rewards()
returns table(
  phone_key text,
  customer_name text,
  customer_phone text,
  order_count bigint,
  total_spent_cents bigint,
  bread_purchases bigint,
  granola_purchases bigint,
  bread_adjustments bigint,
  granola_adjustments bigint,
  bread_total bigint,
  granola_total bigint,
  bread_rewards_available bigint,
  granola_rewards_available bigint,
  bread_progress integer,
  granola_progress integer
)
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;

  return query
  with eligible_orders as (
    select
      o.id,
      public.normalize_customer_phone(o.customer_phone) as phone_key,
      o.customer_name,
      o.customer_phone,
      o.total_cents,
      o.created_at
    from public.orders o
    where o.payment_status = 'paid'
      and o.fulfillment_status <> 'canceled'
      and public.normalize_customer_phone(o.customer_phone) ~ '^[0-9]{10}$'
  ),
  latest_order_customer as (
    select distinct on (eo.phone_key)
      eo.phone_key,
      eo.customer_name,
      eo.customer_phone
    from eligible_orders eo
    order by eo.phone_key, eo.created_at desc
  ),
  order_summary as (
    select
      eo.phone_key,
      count(*)::bigint as order_count,
      coalesce(sum(eo.total_cents), 0)::bigint as total_spent_cents
    from eligible_orders eo
    group by eo.phone_key
  ),
  item_summary as (
    select
      eo.phone_key,
      coalesce(sum(
        case
          when coalesce(p.capacity_units, oi.custom_capacity_units, 0) > 0
            then oi.quantity * coalesce(p.capacity_units, oi.custom_capacity_units, 0)
          else 0
        end
      ), 0)::bigint as bread_purchases,
      coalesce(sum(
        case
          when lower(trim(coalesce(p.display_group, ''))) = 'homemade granola'
            or lower(trim(coalesce(p.name, oi.custom_name, ''))) like '%granola%'
            or lower(trim(coalesce(p.name, oi.custom_name, ''))) like 'toasted coconut almond%'
            then oi.quantity
          else 0
        end
      ), 0)::bigint as granola_purchases
    from eligible_orders eo
    join public.order_items oi on oi.order_id = eo.id
    left join public.products p on p.id = oi.product_id
    group by eo.phone_key
  ),
  adjustment_summary as (
    select
      ra.phone_key,
      coalesce(sum(ra.bread_delta), 0)::bigint as bread_adjustments,
      coalesce(sum(ra.granola_delta), 0)::bigint as granola_adjustments
    from public.reward_adjustments ra
    group by ra.phone_key
  ),
  redemption_summary as (
    select
      public.normalize_customer_phone(o.customer_phone) as phone_key,
      count(*) filter (where o.reward_type = 'bread')::bigint * 10 as bread_redeemed,
      count(*) filter (where o.reward_type = 'granola')::bigint * 10 as granola_redeemed
    from public.orders o
    where o.fulfillment_status <> 'canceled'
      and o.reward_type is not null
      and public.normalize_customer_phone(o.customer_phone) ~ '^[0-9]{10}$'
    group by public.normalize_customer_phone(o.customer_phone)
  ),
  latest_adjustment_customer as (
    select distinct on (ra.phone_key)
      ra.phone_key,
      ra.customer_name
    from public.reward_adjustments ra
    where nullif(trim(coalesce(ra.customer_name, '')), '') is not null
    order by ra.phone_key, ra.created_at desc
  ),
  reward_customers as (
    select os.phone_key from order_summary os
    union
    select a.phone_key from adjustment_summary a
    union
    select r.phone_key from redemption_summary r
  ),
  reward_totals as (
    select
      rc.phone_key,
      coalesce(loc.customer_name, lac.customer_name, 'Customer') as customer_name,
      coalesce(loc.customer_phone, rc.phone_key) as customer_phone,
      coalesce(os.order_count, 0)::bigint as order_count,
      coalesce(os.total_spent_cents, 0)::bigint as total_spent_cents,
      coalesce(i.bread_purchases, 0)::bigint as bread_purchases,
      coalesce(i.granola_purchases, 0)::bigint as granola_purchases,
      coalesce(a.bread_adjustments, 0)::bigint as bread_adjustments,
      coalesce(a.granola_adjustments, 0)::bigint as granola_adjustments,
      greatest(
        coalesce(i.bread_purchases, 0) + coalesce(a.bread_adjustments, 0) - coalesce(r.bread_redeemed, 0),
        0
      )::bigint as bread_total,
      greatest(
        coalesce(i.granola_purchases, 0) + coalesce(a.granola_adjustments, 0) - coalesce(r.granola_redeemed, 0),
        0
      )::bigint as granola_total
    from reward_customers rc
    left join order_summary os on os.phone_key = rc.phone_key
    left join item_summary i on i.phone_key = rc.phone_key
    left join adjustment_summary a on a.phone_key = rc.phone_key
    left join redemption_summary r on r.phone_key = rc.phone_key
    left join latest_order_customer loc on loc.phone_key = rc.phone_key
    left join latest_adjustment_customer lac on lac.phone_key = rc.phone_key
  )
  select
    rt.phone_key,
    rt.customer_name,
    rt.customer_phone,
    rt.order_count,
    rt.total_spent_cents,
    rt.bread_purchases,
    rt.granola_purchases,
    rt.bread_adjustments,
    rt.granola_adjustments,
    rt.bread_total,
    rt.granola_total,
    (rt.bread_total / 10)::bigint,
    (rt.granola_total / 10)::bigint,
    mod(rt.bread_total, 10)::integer,
    mod(rt.granola_total, 10)::integer
  from reward_totals rt
  order by rt.customer_name asc, rt.customer_phone asc;
end;
$$;

create or replace function public.admin_adjust_rewards(
  p_customer_phone text,
  p_customer_name text,
  p_bread_delta integer,
  p_granola_delta integer,
  p_note text
)
returns table(
  phone_key text,
  customer_name text,
  customer_phone text,
  order_count bigint,
  total_spent_cents bigint,
  bread_purchases bigint,
  granola_purchases bigint,
  bread_adjustments bigint,
  granola_adjustments bigint,
  bread_total bigint,
  granola_total bigint,
  bread_rewards_available bigint,
  granola_rewards_available bigint,
  bread_progress integer,
  granola_progress integer
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_phone text := public.normalize_customer_phone(p_customer_phone);
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;

  if v_phone !~ '^[0-9]{10}$' then
    raise exception 'Enter a valid 10-digit customer phone number';
  end if;

  if coalesce(p_bread_delta, 0) = 0 and coalesce(p_granola_delta, 0) = 0 then
    raise exception 'Enter a bread or granola adjustment';
  end if;

  insert into public.reward_adjustments (
    phone_key,
    customer_name,
    bread_delta,
    granola_delta,
    note
  )
  values (
    v_phone,
    nullif(trim(coalesce(p_customer_name, '')), ''),
    coalesce(p_bread_delta, 0),
    coalesce(p_granola_delta, 0),
    nullif(trim(coalesce(p_note, '')), '')
  );

  return query
  select *
  from public.admin_list_rewards() r
  where r.phone_key = v_phone;
end;
$$;

create or replace function public.admin_update_reward_phone(
  p_old_phone text,
  p_new_phone text
)
returns table(orders_updated integer, adjustments_updated integer)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_old_phone text := public.normalize_customer_phone(p_old_phone);
  v_new_phone text := public.normalize_customer_phone(p_new_phone);
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;

  if v_old_phone !~ '^[0-9]{10}$' or v_new_phone !~ '^[0-9]{10}$' then
    raise exception 'Enter valid 10-digit phone numbers';
  end if;

  if v_old_phone = v_new_phone then
    raise exception 'Enter a different phone number';
  end if;

  update public.orders as o
  set customer_phone = v_new_phone
  where public.normalize_customer_phone(o.customer_phone) = v_old_phone;
  get diagnostics orders_updated = row_count;

  update public.reward_adjustments as ra
  set phone_key = v_new_phone
  where ra.phone_key = v_old_phone;
  get diagnostics adjustments_updated = row_count;

  if orders_updated = 0 and adjustments_updated = 0 then
    raise exception 'No orders or reward adjustments found for that phone number';
  end if;

  return next;
end;
$$;

create or replace function public.admin_update_product_flags(
  p_product_id uuid,
  p_active boolean,
  p_shippable boolean,
  p_tax_category text default 'home_bakery',
  p_track_inventory boolean default false,
  p_inventory_quantity integer default 0,
  p_flight_eligible boolean default false,
  p_mini_price_cents integer default null
)
returns table(
  saved_id uuid,
  saved_active boolean,
  saved_shippable boolean,
  saved_tax_category text,
  saved_track_inventory boolean,
  saved_inventory_quantity integer,
  saved_flight_eligible boolean,
  saved_mini_price_cents integer
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_inventory_group text;
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;

  if p_tax_category not in ('home_bakery','general_product') then
    raise exception 'Invalid tax type';
  end if;

  if coalesce(p_inventory_quantity, 0) < 0 then
    raise exception 'Inventory cannot be negative';
  end if;

  if p_mini_price_cents is not null and p_mini_price_cents < 0 then
    raise exception 'Mini price cannot be negative';
  end if;

  if coalesce(p_flight_eligible, false) and coalesce(p_mini_price_cents, 0) <= 0 then
    raise exception 'Enter a mini price before offering this loaf in flights';
  end if;

  select nullif(trim(p.inventory_group), '')
  into v_inventory_group
  from public.products p
  where p.id = p_product_id;

  update public.products as p
  set
    active = p_active,
    shippable = p_shippable,
    tax_category = p_tax_category,
    track_inventory = coalesce(p_track_inventory, false),
    inventory_quantity = greatest(coalesce(p_inventory_quantity, 0), 0),
    flight_eligible = case when p.product_type = 'flight_box' then false else coalesce(p_flight_eligible, false) end,
    mini_price_cents = case when p.product_type = 'flight_box' then null else p_mini_price_cents end
  where p.id = p_product_id
  returning
    p.id,
    p.active,
    p.shippable,
    p.tax_category,
    p.track_inventory,
    p.inventory_quantity,
    p.flight_eligible,
    p.mini_price_cents
  into
    saved_id,
    saved_active,
    saved_shippable,
    saved_tax_category,
    saved_track_inventory,
    saved_inventory_quantity,
    saved_flight_eligible,
    saved_mini_price_cents;

  if saved_id is null then
    raise exception 'Product not found';
  end if;

  if v_inventory_group is not null then
    update public.products as p
    set
      track_inventory = coalesce(p_track_inventory, false),
      inventory_quantity = greatest(coalesce(p_inventory_quantity, 0), 0)
    where p.inventory_group = v_inventory_group;
  end if;

  return next;
end;
$$;

create or replace function public.admin_get_tax_settings()
returns table(tax_enabled boolean, business_state text)
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;

  return query
  select
    coalesce((select lower(value) in ('true','1','yes','on') from public.app_settings where key = 'tax_enabled'), false),
    coalesce((select upper(value) from public.app_settings where key = 'business_state'), 'NV');
end;
$$;

create or replace function public.admin_save_tax_settings(
  p_tax_enabled boolean,
  p_business_state text
)
returns table(tax_enabled boolean, business_state text)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_state text := upper(trim(coalesce(p_business_state, 'NV')));
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;

  if not exists (select 1 from public.sales_tax_rates where state_code = v_state) then
    raise exception 'Unknown state code';
  end if;

  insert into public.app_settings (key, value)
  values ('tax_enabled', case when coalesce(p_tax_enabled, false) then 'true' else 'false' end)
  on conflict (key) do update set value = excluded.value;

  insert into public.app_settings (key, value)
  values ('business_state', v_state)
  on conflict (key) do update set value = excluded.value;

  return query select coalesce(p_tax_enabled, false), v_state;
end;
$$;

create or replace function public.admin_list_coupons()
returns table(
  code text,
  description text,
  applies_to text,
  discount_type text,
  percent_off integer,
  amount_off_cents integer,
  minimum_subtotal_cents integer,
  starts_on date,
  ends_on date,
  max_uses integer,
  active boolean,
  used_count integer,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;

  return query
  select
    c.code,
    c.description,
    c.applies_to,
    c.discount_type,
    c.percent_off,
    c.amount_off_cents,
    c.minimum_subtotal_cents,
    c.starts_on,
    c.ends_on,
    c.max_uses,
    c.active,
    count(o.id)::integer as used_count,
    c.created_at
  from public.coupons c
  left join public.orders o on o.coupon_code = c.code
    and o.fulfillment_status <> 'canceled'
  group by c.code
  order by c.active desc, c.created_at desc, c.code asc;
end;
$$;

create or replace function public.admin_save_coupon(
  p_original_code text,
  p_code text,
  p_description text,
  p_applies_to text,
  p_discount_type text,
  p_percent_off integer,
  p_amount_off_cents integer,
  p_minimum_subtotal_cents integer,
  p_starts_on date,
  p_ends_on date,
  p_max_uses integer,
  p_active boolean
)
returns table(saved_code text)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_original_code text;
  v_code text;
  v_applies_to text;
  v_discount_type text;
  v_used_count integer;
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;

  v_original_code := nullif(upper(trim(coalesce(p_original_code, ''))), '');
  v_code := upper(trim(coalesce(p_code, '')));
  v_applies_to := lower(trim(coalesce(p_applies_to, 'items')));
  v_discount_type := lower(trim(coalesce(p_discount_type, '')));

  if v_code = '' then
    raise exception 'Coupon code is required';
  end if;

  if v_code !~ '^[A-Z0-9_&-]+$' then
    raise exception 'Coupon code can only use letters, numbers, ampersands, underscores, and dashes';
  end if;

  if v_discount_type not in ('percent', 'amount') then
    raise exception 'Discount type must be percent or amount';
  end if;

  if v_applies_to not in ('items', 'shipping', 'order') then
    raise exception 'Coupon must apply to items, shipping, or whole order';
  end if;

  if v_discount_type = 'percent' and coalesce(p_percent_off, 0) not between 1 and 100 then
    raise exception 'Percent coupons need a percent from 1 to 100';
  end if;

  if v_discount_type = 'amount' and coalesce(p_amount_off_cents, 0) <= 0 then
    raise exception 'Dollar amount coupons need an amount greater than zero';
  end if;

  if p_starts_on is not null and p_ends_on is not null and p_starts_on > p_ends_on then
    raise exception 'Start date must be before end date';
  end if;

  if p_max_uses is not null and p_max_uses <= 0 then
    raise exception 'Max uses must be blank or greater than zero';
  end if;

  if v_original_code is not null and v_original_code <> v_code then
    select count(*)::integer
    into v_used_count
    from public.orders
    where coupon_code = v_original_code;

    if v_used_count > 0 then
      raise exception 'Coupon code cannot be renamed after it has been used';
    end if;

    delete from public.coupons
    where code = v_original_code;
  end if;

  insert into public.coupons (
    code,
    description,
    applies_to,
    discount_type,
    percent_off,
    amount_off_cents,
    minimum_subtotal_cents,
    starts_on,
    ends_on,
    max_uses,
    active
  )
  values (
    v_code,
    nullif(trim(coalesce(p_description, '')), ''),
    v_applies_to,
    v_discount_type,
    case when v_discount_type = 'percent' then p_percent_off else null end,
    case when v_discount_type = 'amount' then p_amount_off_cents else null end,
    greatest(coalesce(p_minimum_subtotal_cents, 0), 0),
    p_starts_on,
    p_ends_on,
    p_max_uses,
    coalesce(p_active, true)
  )
  on conflict (code)
  do update set
    description = excluded.description,
    applies_to = excluded.applies_to,
    discount_type = excluded.discount_type,
    percent_off = excluded.percent_off,
    amount_off_cents = excluded.amount_off_cents,
    minimum_subtotal_cents = excluded.minimum_subtotal_cents,
    starts_on = excluded.starts_on,
    ends_on = excluded.ends_on,
    max_uses = excluded.max_uses,
    active = excluded.active;

  return query select v_code;
end;
$$;

create or replace function public.admin_remove_coupon(
  p_code text
)
returns table(code text, removed boolean, active boolean)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_code text;
  v_used_count integer;
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;

  v_code := upper(trim(coalesce(p_code, '')));

  if v_code = '' then
    raise exception 'Coupon code is required';
  end if;

  select count(*)::integer
  into v_used_count
  from public.orders
  where coupon_code = v_code;

  if v_used_count > 0 then
    update public.coupons
    set active = false
    where coupons.code = v_code;

    if not found then
      raise exception 'Coupon not found';
    end if;

    return query select v_code, false, false;
  end if;

  delete from public.coupons
  where coupons.code = v_code;

  if not found then
    raise exception 'Coupon not found';
  end if;

  return query select v_code, true, false;
end;
$$;

revoke all on function public.place_order(uuid,text,text,text,text,text,boolean,text,text,text,integer,text,jsonb) from public;
grant execute on function public.place_order(uuid,text,text,text,text,text,boolean,text,text,text,integer,text,jsonb) to anon, authenticated;

revoke all on function public.validate_coupon_code(text,integer,text) from public;
grant execute on function public.validate_coupon_code(text,integer,text) to anon, authenticated;

revoke all on function public.calculate_order_totals(integer,integer,text,text) from public;
grant execute on function public.calculate_order_totals(integer,integer,text,text) to anon, authenticated;

revoke all on function public.calculate_order_totals(integer,integer,integer,integer,text,text,text) from public;
grant execute on function public.calculate_order_totals(integer,integer,integer,integer,text,text,text) to anon, authenticated;

revoke all on function public.bath_bomb_bundle_discount(jsonb) from public;
grant execute on function public.bath_bomb_bundle_discount(jsonb) to anon, authenticated;

revoke all on function public.foaming_hand_soap_bundle_discount(jsonb) from public;
grant execute on function public.foaming_hand_soap_bundle_discount(jsonb) to anon, authenticated;

revoke all on function public.product_bundle_discount(jsonb) from public;
grant execute on function public.product_bundle_discount(jsonb) to anon, authenticated;

revoke all on function public.flight_box_price(jsonb) from public;
revoke all on function public.flight_box_description(jsonb) from public;

revoke all on function public.generate_order_code() from public;
grant execute on function public.generate_order_code() to anon, authenticated;

revoke all on function public.get_order_invoice(text) from public;
grant execute on function public.get_order_invoice(text) to anon, authenticated;

revoke all on function public.get_sheet_sync_orders(text) from public;
grant execute on function public.get_sheet_sync_orders(text) to anon, authenticated;

revoke all on function public.mark_sheet_invoice_sent(text,text) from public;
grant execute on function public.mark_sheet_invoice_sent(text,text) to anon, authenticated;

revoke all on function public.update_order_payment_method(text,text) from public;
grant execute on function public.update_order_payment_method(text,text) to anon, authenticated;

revoke all on function public.is_admin() from public;
grant execute on function public.is_admin() to authenticated;

revoke all on function public.admin_list_orders(boolean) from public;
grant execute on function public.admin_list_orders(boolean) to authenticated;

revoke all on function public.admin_update_order_status(uuid,uuid,text,text,text,boolean,boolean,boolean,text,text) from public;
grant execute on function public.admin_update_order_status(uuid,uuid,text,text,text,boolean,boolean,boolean,text,text) to authenticated;

revoke all on function public.admin_update_order_items(uuid,integer,integer,jsonb) from public;
grant execute on function public.admin_update_order_items(uuid,integer,integer,jsonb) to authenticated;

revoke all on function public.admin_archive_orders_for_pickup_date(date) from public;
grant execute on function public.admin_archive_orders_for_pickup_date(date) to authenticated;

revoke all on function public.admin_create_manual_order(uuid,date,text,text,text,text,text,text,text,integer,integer,jsonb) from public;
grant execute on function public.admin_create_manual_order(uuid,date,text,text,text,text,text,text,text,integer,integer,jsonb) to authenticated;

revoke all on function public.admin_list_pickup_dates() from public;
grant execute on function public.admin_list_pickup_dates() to authenticated;

revoke all on function public.admin_save_pickup_date(uuid,date,integer,boolean) from public;
grant execute on function public.admin_save_pickup_date(uuid,date,integer,boolean) to authenticated;

revoke all on function public.admin_list_products() from public;
grant execute on function public.admin_list_products() to authenticated;

revoke all on function public.admin_save_product_label(uuid,text,text,text) from public;
grant execute on function public.admin_save_product_label(uuid,text,text,text) to authenticated;

revoke all on function public.adjust_product_inventory(uuid,integer) from public;

revoke all on function public.admin_update_product_flags(uuid,boolean,boolean,text,boolean,integer,boolean,integer) from public;
grant execute on function public.admin_update_product_flags(uuid,boolean,boolean,text,boolean,integer,boolean,integer) to authenticated;

revoke all on function public.admin_set_product_archived(uuid,boolean) from public;
grant execute on function public.admin_set_product_archived(uuid,boolean) to authenticated;

revoke all on function public.normalize_customer_phone(text) from public;

revoke all on function public.get_customer_rewards(text) from public;
grant execute on function public.get_customer_rewards(text) to anon, authenticated;

revoke all on function public.admin_list_rewards() from public;
grant execute on function public.admin_list_rewards() to authenticated;

revoke all on function public.admin_adjust_rewards(text,text,integer,integer,text) from public;
grant execute on function public.admin_adjust_rewards(text,text,integer,integer,text) to authenticated;

revoke all on function public.admin_update_reward_phone(text,text) from public;
grant execute on function public.admin_update_reward_phone(text,text) to authenticated;

revoke all on function public.admin_get_tax_settings() from public;
grant execute on function public.admin_get_tax_settings() to authenticated;

revoke all on function public.admin_save_tax_settings(boolean,text) from public;
grant execute on function public.admin_save_tax_settings(boolean,text) to authenticated;

revoke all on function public.admin_list_coupons() from public;
grant execute on function public.admin_list_coupons() to authenticated;

revoke all on function public.admin_save_coupon(text,text,text,text,text,integer,integer,integer,date,date,integer,boolean) from public;
grant execute on function public.admin_save_coupon(text,text,text,text,text,integer,integer,integer,date,date,integer,boolean) to authenticated;

revoke all on function public.admin_remove_coupon(text) from public;
grant execute on function public.admin_remove_coupon(text) to authenticated;

grant select on public.products to anon, authenticated;
grant select on public.pickup_dates to anon, authenticated;
grant select on public.pickup_date_status to anon, authenticated;

-- Run this file in the Supabase SQL Editor to limit flight boxes to four per week.
-- Deferred checks validate the finished order after its items have been saved.
create or replace function public.lock_weekly_flight_capacity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform pg_advisory_xact_lock(7142026, 4);
  if TG_OP = 'DELETE' then return OLD; end if;
  return NEW;
end;
$$;

create or replace function public.check_weekly_flight_capacity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order_id uuid;
  v_week date;
  v_count bigint;
begin
  if TG_TABLE_NAME = 'orders' then
    v_order_id := NEW.id;
  else
    v_order_id := NEW.order_id;
  end if;

  select date_trunc('week', d.pickup_date::timestamp)::date
  into v_week
  from public.orders o
  join public.pickup_dates d on d.id = o.pickup_date_id
  where o.id = v_order_id;

  if v_week is null then return NEW; end if;

  select coalesce(sum(oi.quantity), 0)
  into v_count
  from public.orders o
  join public.pickup_dates d on d.id = o.pickup_date_id
  join public.order_items oi on oi.order_id = o.id
  join public.products p on p.id = oi.product_id
  where d.pickup_date >= v_week
    and d.pickup_date < v_week + 7
    and o.fulfillment_status <> 'canceled'
    and p.product_type = 'flight_box';

  if v_count > 4 then
    raise exception 'Only 4 mini loaf flight boxes are available per pickup week. Please reduce the flight box quantity or choose another week.';
  end if;
  return NEW;
end;
$$;

drop trigger if exists lock_flight_capacity_orders on public.orders;
create trigger lock_flight_capacity_orders
before insert or update or delete on public.orders
for each row execute function public.lock_weekly_flight_capacity();

drop trigger if exists lock_flight_capacity_items on public.order_items;
create trigger lock_flight_capacity_items
before insert or update or delete on public.order_items
for each row execute function public.lock_weekly_flight_capacity();

drop trigger if exists check_flight_capacity_orders on public.orders;
create constraint trigger check_flight_capacity_orders
after insert or update on public.orders
deferrable initially deferred
for each row execute function public.check_weekly_flight_capacity();

drop trigger if exists check_flight_capacity_items on public.order_items;
create constraint trigger check_flight_capacity_items
after insert or update on public.order_items
deferrable initially deferred
for each row execute function public.check_weekly_flight_capacity();

revoke all on function public.lock_weekly_flight_capacity() from public;
revoke all on function public.check_weekly_flight_capacity() from public;

create table if not exists public.extra_bake_items (
  id uuid primary key default gen_random_uuid(),
  pickup_date_id uuid not null references public.pickup_dates(id),
  product_id uuid references public.products(id),
  item_name text not null check (length(trim(item_name)) > 0),
  batch_name text not null default 'Extra Stock',
  quantity integer not null check (quantity > 0),
  capacity_units integer not null check (capacity_units >= 0),
  is_flight_box boolean not null default false,
  note text not null default '',
  created_at timestamptz not null default now()
);
create index if not exists extra_bake_items_pickup_date_idx
  on public.extra_bake_items(pickup_date_id);
alter table public.extra_bake_items enable row level security;
revoke all on public.extra_bake_items from anon, authenticated;

drop function if exists public.admin_list_extra_bake_items();
create or replace function public.admin_list_extra_bake_items()
returns table(id uuid, pickup_date_id uuid, pickup_date date, product_id uuid,
  item_name text, batch_name text, quantity integer, capacity_units integer,
  is_flight_box boolean, note text)
language plpgsql security definer set search_path = public
as $$
begin
  if not public.is_admin() then raise exception 'Admin access required'; end if;
  return query
  select e.id, e.pickup_date_id, d.pickup_date, e.product_id,
    e.item_name, e.batch_name, e.quantity, e.capacity_units, e.is_flight_box, e.note
  from public.extra_bake_items e
  join public.pickup_dates d on d.id = e.pickup_date_id
  order by d.pickup_date, e.created_at;
end;
$$;

create or replace function public.admin_save_extra_bake_item(
  p_id uuid, p_pickup_date_id uuid, p_product_id uuid,
  p_item_name text, p_batch_name text, p_quantity integer,
  p_capacity_units integer, p_note text
)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare
  v_id uuid;
  v_name text;
  v_units integer;
  v_flight boolean := false;
begin
  if not public.is_admin() then raise exception 'Admin access required'; end if;
  if p_quantity is null or p_quantity < 1 then raise exception 'Quantity must be at least 1'; end if;
  perform 1 from public.pickup_dates where id = p_pickup_date_id for update;
  if not found then raise exception 'Choose a pickup date'; end if;
  perform pg_advisory_xact_lock(7142026, 4);

  v_name := nullif(trim(p_item_name), '');
  v_units := p_capacity_units;
  if p_product_id is not null then
    select case when nullif(p.display_group, '') is not null and nullif(p.option_label, '') is not null
      then p.display_group || ' - ' || p.option_label else p.name end,
      p.capacity_units, p.product_type = 'flight_box'
    into v_name, v_units, v_flight
    from public.products p
    where p.id = p_product_id and p.category <> 'Bath & Body';
    if not found then raise exception 'Choose a baked goods product'; end if;
  end if;
  if v_name is null then raise exception 'Enter an item name'; end if;
  if v_units is null or v_units < 0 then raise exception 'Loaf spots cannot be negative'; end if;

  if p_id is null then
    insert into public.extra_bake_items(pickup_date_id, product_id, item_name, batch_name,
      quantity, capacity_units, is_flight_box, note)
    values(p_pickup_date_id, p_product_id, v_name, coalesce(nullif(trim(p_batch_name), ''), 'Extra Stock'),
      p_quantity, v_units, v_flight, coalesce(trim(p_note), ''))
    returning id into v_id;
  else
    update public.extra_bake_items
    set pickup_date_id = p_pickup_date_id, product_id = p_product_id, item_name = v_name,
      batch_name = coalesce(nullif(trim(p_batch_name), ''), 'Extra Stock'),
      quantity = p_quantity, capacity_units = v_units, is_flight_box = v_flight,
      note = coalesce(trim(p_note), '')
    where id = p_id returning id into v_id;
    if v_id is null then raise exception 'Extra bake item not found'; end if;
  end if;
  return v_id;
end;
$$;

create or replace function public.admin_remove_extra_bake_item(p_id uuid)
returns void
language plpgsql security definer set search_path = public
as $$
begin
  if not public.is_admin() then raise exception 'Admin access required'; end if;
  delete from public.extra_bake_items where id = p_id;
end;
$$;

-- Keep the existing availability API shape; ordered_count includes reserved extras.
create or replace view public.pickup_date_status as
select d.id, d.pickup_date, d.capacity, d.is_open,
  (coalesce((select sum(o.total_loaves) from public.orders o
    where o.pickup_date_id = d.id and o.fulfillment_status <> 'canceled'), 0)
  + coalesce((select sum(e.quantity::bigint * e.capacity_units) from public.extra_bake_items e
    where e.pickup_date_id = d.id), 0))::integer as ordered_count
from public.pickup_dates d;

create or replace function public.check_extra_bake_capacity()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_date_id uuid;
  v_used bigint;
  v_capacity integer;
  v_week date;
  v_flights bigint;
begin
  if TG_TABLE_NAME = 'orders' or TG_TABLE_NAME = 'extra_bake_items' then
    v_date_id := NEW.pickup_date_id;
  elsif TG_TABLE_NAME = 'order_items' then
    select o.pickup_date_id into v_date_id from public.orders o where o.id = NEW.order_id;
  else
    v_date_id := NEW.id;
  end if;
  select d.capacity, date_trunc('week', d.pickup_date::timestamp)::date
    into v_capacity, v_week from public.pickup_dates d where d.id = v_date_id for update;
  if not found then return NEW; end if;

  select coalesce((select sum(o.total_loaves) from public.orders o
    where o.pickup_date_id = v_date_id and o.fulfillment_status <> 'canceled'), 0)
    + coalesce((select sum(e.quantity::bigint * e.capacity_units) from public.extra_bake_items e
    where e.pickup_date_id = v_date_id), 0) into v_used;
  if v_used > v_capacity then
    raise exception 'Not enough loaf spots: customer orders and extra bake items use % spots; this date has %.', v_used, v_capacity;
  end if;

  select coalesce((select sum(oi.quantity) from public.orders o
    join public.pickup_dates d on d.id = o.pickup_date_id
    join public.order_items oi on oi.order_id = o.id
    join public.products p on p.id = oi.product_id
    where d.pickup_date >= v_week and d.pickup_date < v_week + 7
      and o.fulfillment_status <> 'canceled' and p.product_type = 'flight_box'), 0)
    + coalesce((select sum(e.quantity) from public.extra_bake_items e
    join public.pickup_dates d on d.id = e.pickup_date_id
    where d.pickup_date >= v_week and d.pickup_date < v_week + 7 and e.is_flight_box), 0)
    into v_flights;
  if v_flights > 4 then
    raise exception 'Only 4 flight boxes can be baked per week, including extra bake items.';
  end if;
  return NEW;
end;
$$;

drop trigger if exists check_extra_bake_orders on public.orders;
create constraint trigger check_extra_bake_orders after insert or update on public.orders
  deferrable initially deferred for each row execute function public.check_extra_bake_capacity();
drop trigger if exists check_extra_bake_order_items on public.order_items;
create constraint trigger check_extra_bake_order_items after insert or update on public.order_items
  deferrable initially deferred for each row execute function public.check_extra_bake_capacity();
drop trigger if exists check_extra_bake_entries on public.extra_bake_items;
create constraint trigger check_extra_bake_entries after insert or update on public.extra_bake_items
  deferrable initially deferred for each row execute function public.check_extra_bake_capacity();
drop trigger if exists check_extra_bake_dates on public.pickup_dates;
create constraint trigger check_extra_bake_dates after update on public.pickup_dates
  deferrable initially deferred for each row execute function public.check_extra_bake_capacity();

revoke all on function public.admin_list_extra_bake_items() from public;
revoke all on function public.admin_save_extra_bake_item(uuid,uuid,uuid,text,text,integer,integer,text) from public;
revoke all on function public.admin_remove_extra_bake_item(uuid) from public;
revoke all on function public.check_extra_bake_capacity() from public;
grant execute on function public.admin_list_extra_bake_items() to authenticated;
grant execute on function public.admin_save_extra_bake_item(uuid,uuid,uuid,text,text,integer,integer,text) to authenticated;
grant execute on function public.admin_remove_extra_bake_item(uuid) to authenticated;
grant select on public.pickup_date_status to anon, authenticated;

alter table public.extra_bake_items add column if not exists batch_id uuid not null default gen_random_uuid();
create index if not exists extra_bake_items_batch_idx on public.extra_bake_items(batch_id);

drop function if exists public.admin_list_extra_bake_items();
create function public.admin_list_extra_bake_items()
returns table(id uuid, pickup_date_id uuid, pickup_date date, product_id uuid,
  item_name text, batch_name text, quantity integer, capacity_units integer,
  is_flight_box boolean, note text, batch_id uuid)
language plpgsql security definer set search_path = public
as $$
begin
  if not public.is_admin() then raise exception 'Admin access required'; end if;
  return query select e.id, e.pickup_date_id, d.pickup_date, e.product_id,
    e.item_name, e.batch_name, e.quantity, e.capacity_units, e.is_flight_box, e.note, e.batch_id
  from public.extra_bake_items e
  join public.pickup_dates d on d.id = e.pickup_date_id
  order by d.pickup_date, e.created_at, e.id;
end;
$$;

create or replace function public.admin_save_extra_bake_batch(
  p_batch_id uuid, p_pickup_date_id uuid, p_batch_name text, p_items jsonb
)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare
  v_batch_id uuid := coalesce(p_batch_id, gen_random_uuid());
  v_item jsonb;
  v_item_id uuid;
begin
  if not public.is_admin() then raise exception 'Admin access required'; end if;
  if jsonb_typeof(p_items) is distinct from 'array' then
    raise exception 'Add at least one bake item';
  end if;
  if jsonb_array_length(p_items) = 0 then raise exception 'Add at least one bake item'; end if;
  perform 1 from public.pickup_dates where id = p_pickup_date_id for update;
  if not found then raise exception 'Choose a bake date'; end if;
  perform pg_advisory_xact_lock(7142026, 4);
  if p_batch_id is not null then
    perform 1 from public.extra_bake_items where batch_id = p_batch_id for update;
    if not found then raise exception 'Extra bake batch no longer exists. Refresh and try again.'; end if;
  end if;
  -- Replacement is atomic; capacity triggers check the completed batch at commit.
  delete from public.extra_bake_items where batch_id = v_batch_id;
  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_item_id := public.admin_save_extra_bake_item(
      null, p_pickup_date_id, nullif(v_item->>'product_id', '')::uuid,
      v_item->>'item_name', p_batch_name, (v_item->>'quantity')::integer,
      (v_item->>'capacity_units')::integer, v_item->>'note'
    );
    update public.extra_bake_items set batch_id = v_batch_id where id = v_item_id;
  end loop;
  return v_batch_id;
end;
$$;

create or replace function public.admin_remove_extra_bake_batch(p_batch_id uuid)
returns void
language plpgsql security definer set search_path = public
as $$
begin
  if not public.is_admin() then raise exception 'Admin access required'; end if;
  delete from public.extra_bake_items where batch_id = p_batch_id;
end;
$$;
revoke all on function public.admin_list_extra_bake_items() from public;
revoke all on function public.admin_save_extra_bake_batch(uuid,uuid,text,jsonb) from public;
revoke all on function public.admin_remove_extra_bake_batch(uuid) from public;
grant execute on function public.admin_list_extra_bake_items() to authenticated;
grant execute on function public.admin_save_extra_bake_batch(uuid,uuid,text,jsonb) to authenticated;
grant execute on function public.admin_remove_extra_bake_batch(uuid) to authenticated;

create or replace function public.admin_save_extra_bake_batch_with_date(
  p_batch_id uuid, p_pickup_date_id uuid, p_special_pickup_date date,
  p_batch_name text, p_items jsonb
)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare
  v_date_id uuid := p_pickup_date_id;
begin
  if not public.is_admin() then raise exception 'Admin access required'; end if;
  if (p_pickup_date_id is null) = (p_special_pickup_date is null) then
    raise exception 'Choose an existing bake date or a special date';
  end if;
  if p_special_pickup_date is not null then
    -- A special date stays closed to website orders. Existing date settings are preserved.
    insert into public.pickup_dates(pickup_date, capacity, is_open)
    values(p_special_pickup_date, 14, false)
    on conflict on constraint pickup_dates_pickup_date_key do nothing;
    select d.id into v_date_id from public.pickup_dates d
    where d.pickup_date = p_special_pickup_date for update;
  end if;
  return public.admin_save_extra_bake_batch(p_batch_id, v_date_id, p_batch_name, p_items);
end;
$$;
revoke all on function public.admin_save_extra_bake_batch_with_date(uuid,uuid,date,text,jsonb) from public;
grant execute on function public.admin_save_extra_bake_batch_with_date(uuid,uuid,date,text,jsonb) to authenticated;

do $$
declare
  v_kind record;
  v_scent record;
  v_template public.products%rowtype;
  v_product_id uuid;
  v_keep uuid[];
  v_ingredients text;
  v_default_price integer;
begin
  if not exists (
    select 1 from public.products p
    where lower(trim(p.display_group)) = 'foaming hand soap'
      and not p.archived and nullif(trim(p.option_label), '') is not null
  ) then
    raise exception 'No current hand-soap scents were found. Update the hand-soap products first.';
  end if;
  if exists (
    select lower(trim(p.option_label)) from public.products p
    where lower(trim(p.display_group)) = 'foaming hand soap'
      and not p.archived and nullif(trim(p.option_label), '') is not null
    group by lower(trim(p.option_label)) having count(*) > 1
  ) then
    raise exception 'Duplicate hand-soap scent names were found. Keep one current soap product per scent.';
  end if;

  for v_kind in select * from (values
    ('scrub', 'Whipped Sugar Scrub', 'assets/sugar_scrub.png',
      'Ingredients: Glycerin, Water, Sodium Cocoyl Isethionate, Sorbitol, Propylene Glycol, Disodium Lauryl Sulfosuccinate, Stearic Acid, Sodium Chloride, Diazolidinyl Urea (and) Iodopropynyl Butylcarbamate, Regular Granulated Sugar, Sunflower Oil, IFRA-compliant Fragrance Oil, Vitamin E Oil, Mica Powder. Caution: For external use only. Not for consumption. Avoid contact with eyes. Discontinue use if irritation occurs.'),
    ('bomb', 'Bath Bombs', 'assets/bath_bombs.png',
      'Ingredients: Baking Soda, Citric Acid, Cornstarch, Epsom Salt, Kaolin Clay, Sunflower Oil, Polysorbate 80, Witch Hazel, IFRA-compliant Fragrance Oil, Mica Colorant, Isopropyl Alcohol. Caution: For external use only. Not for consumption. Avoid contact with eyes. Discontinue use if irritation occurs.')
  ) as kinds(kind, group_name, image_url, ingredients)
  loop
    v_keep := array[]::uuid[];
    select p.* into v_template from public.products p
    where (
      (v_kind.kind = 'scrub' and (lower(trim(p.display_group)) in ('whipped sugar scrub', 'sugar scrub', 'whipped sugar scrubs')
        or lower(p.name) like 'whipped sugar scrub%'))
      or (v_kind.kind = 'bomb' and (lower(trim(p.display_group)) in ('bath bombs', 'bath bomb') or lower(p.name) like 'bath bomb%'))
    )
      and (v_kind.kind <> 'scrub' or concat_ws(' ', p.name, p.option_label, p.label_net_weight) !~* '(^|[^0-9])8[[:space:]]*oz')
    order by p.archived, not p.active,
      (concat_ws(' ', p.name, p.option_label, p.label_net_weight) ~* '(^|[^0-9])4[[:space:]]*oz') desc,
      p.price_cents, p.id
    limit 1;
    v_default_price := coalesce(v_template.price_cents, 500);
    v_ingredients := coalesce(nullif(trim(v_template.label_ingredients), ''), v_kind.ingredients);

    for v_scent in
      select trim(p.option_label) as name, p.description as scent_notes, p.sort_order
      from public.products p
      where lower(trim(p.display_group)) = 'foaming hand soap'
        and not p.archived and nullif(trim(p.option_label), '') is not null
      order by p.sort_order, p.option_label
    loop
      v_product_id := null;
      select p.id into v_product_id from public.products p
      where (
        (v_kind.kind = 'scrub' and (lower(trim(p.display_group)) in ('whipped sugar scrub', 'sugar scrub', 'whipped sugar scrubs')
          or lower(p.name) like 'whipped sugar scrub%'))
        or (v_kind.kind = 'bomb' and (lower(trim(p.display_group)) in ('bath bombs', 'bath bomb') or lower(p.name) like 'bath bomb%'))
      )
        and (v_kind.kind <> 'scrub' or concat_ws(' ', p.name, p.option_label, p.label_net_weight) !~* '(^|[^0-9])8[[:space:]]*oz')
        and (
          lower(trim(regexp_replace(coalesce(p.option_label, ''), '^[[:space:]]*[0-9]+([.][0-9]+)?[[:space:]]*oz[[:space:]:-]*', '', 'i'))) = lower(v_scent.name)
          or lower(trim(p.name)) = lower(v_kind.group_name || ' - ' || v_scent.name)
          or lower(trim(p.name)) = lower(v_kind.group_name || ' - 4 oz - ' || v_scent.name)
        )
      order by p.archived, not p.active, p.id
      limit 1;

      if v_product_id is null then
        insert into public.products(name, description, price_cents, capacity_units,
          category, display_group, option_label, image_url, label_ingredients,
          label_net_weight, shippable, tax_category, track_inventory, inventory_quantity,
          inventory_group, active, archived, sort_order)
        values(v_kind.group_name || ' - 4 oz - ' || v_scent.name, v_scent.scent_notes,
          v_default_price, 0, 'Bath & Body', v_kind.group_name, v_scent.name,
          v_kind.image_url, v_ingredients, '4 oz (113 g)',
          coalesce(v_template.shippable, false), 'general_product', false, 0,
          null, true, false, v_scent.sort_order)
        returning id into v_product_id;
      else
        -- Keep the existing product ID and price for prior orders.
        update public.products set
          description = v_scent.scent_notes, capacity_units = 0, category = 'Bath & Body',
          display_group = v_kind.group_name, option_label = v_scent.name,
          image_url = v_kind.image_url, label_ingredients = v_ingredients,
          label_net_weight = '4 oz (113 g)', tax_category = 'general_product',
          track_inventory = false, inventory_group = null,
          active = true, archived = false, sort_order = v_scent.sort_order
        where id = v_product_id;
      end if;
      v_keep := array_append(v_keep, v_product_id);
    end loop;

    update public.products p set active = false, archived = true
    where (
      (v_kind.kind = 'scrub' and (lower(trim(p.display_group)) in ('whipped sugar scrub', 'sugar scrub', 'whipped sugar scrubs')
        or lower(p.name) like 'whipped sugar scrub%'))
      or (v_kind.kind = 'bomb' and (lower(trim(p.display_group)) in ('bath bombs', 'bath bomb') or lower(p.name) like 'bath bomb%'))
    ) and not (p.id = any(v_keep));
  end loop;
end;
$$;

create or replace function public.sugar_scrub_bundle_discount(p_items jsonb)
returns integer
language sql
security definer
set search_path = public
as $$
  select (coalesce(sum((item->>'quantity')::integer), 0)::integer / 2) * 200
  from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) item
  join public.products p on p.id = (item->>'product_id')::uuid
  where lower(trim(coalesce(p.display_group, ''))) = 'whipped sugar scrub'
    and coalesce(item->>'quantity', '') ~ '^[0-9]+$';
$$;

revoke all on function public.sugar_scrub_bundle_discount(jsonb) from public;
grant execute on function public.sugar_scrub_bundle_discount(jsonb) to anon, authenticated;

create or replace function public.product_bundle_discount(p_items jsonb)
returns integer
language sql
security definer
set search_path = public
as $$
  select public.bath_bomb_bundle_discount(p_items)
    + public.foaming_hand_soap_bundle_discount(p_items)
    + public.sugar_scrub_bundle_discount(p_items);
$$;

update public.products set price_cents = 600
where lower(trim(display_group)) = 'whipped sugar scrub'
  and not archived;

update public.products set price_cents = 900
where lower(trim(display_group)) = 'foaming hand soap' and not archived;

do $$
declare v_stock integer; v_group text; v_count integer; v_price integer; v_ingredients text;
begin
  select inventory_group into v_group from public.products
  where lower(trim(display_group)) = 'foaming hand soap' and track_inventory
    and nullif(trim(inventory_group), '') is not null limit 1;
  if v_group is null then raise exception 'Configure shared hand-soap inventory before adding spa boxes'; end if;
  perform 1 from public.products where inventory_group = v_group order by id for update;
  select min(inventory_quantity) into v_stock from public.products where inventory_group = v_group and track_inventory;
  select string_agg(kind || ': ' || ingredients, E'\n') into v_ingredients from (
    select distinct on (lower(trim(display_group))) display_group as kind, label_ingredients as ingredients
    from public.products where lower(trim(display_group)) in ('foaming hand soap','whipped sugar scrub','bath bombs')
      and not archived and nullif(trim(label_ingredients),'') is not null
    order by lower(trim(display_group)), id
  ) ingredients;
  for v_count in 1..3 loop
    v_price := 1800 + (v_count - 1) * 400;
    update public.products set price_cents=v_price, description='One 8 oz foaming hand soap, one 4 oz sugar scrub, and ' || v_count || ' four-ounce bath bomb' || case when v_count=1 then '.' else 's.' end,
      category='Bath & Body', display_group='Spa Gift Box', option_label=v_count || ' bath bomb' || case when v_count=1 then '' else 's' end,
      image_url='assets/spa_gift_box_3.png', label_ingredients=v_ingredients,
      track_inventory=true, inventory_group=v_group, inventory_quantity=v_stock,
      capacity_units=0, tax_category='general_product', active=true, archived=false, sort_order=v_count
    where name='Spa Gift Box - ' || v_count || ' bath bomb' || case when v_count=1 then '' else 's' end;
    if not found then
      insert into public.products(name,price_cents,description,category,display_group,option_label,image_url,label_ingredients,
        capacity_units,tax_category,track_inventory,inventory_group,inventory_quantity,active,archived,sort_order,shippable)
      values('Spa Gift Box - ' || v_count || ' bath bomb' || case when v_count=1 then '' else 's' end,v_price,
        'One 8 oz foaming hand soap, one 4 oz sugar scrub, and ' || v_count || ' four-ounce bath bomb' || case when v_count=1 then '.' else 's.' end,
        'Bath & Body','Spa Gift Box',v_count || ' bath bomb' || case when v_count=1 then '' else 's' end,
        'assets/spa_gift_box_3.png',v_ingredients,0,'general_product',true,v_group,v_stock,true,false,v_count,false);
    end if;
  end loop;
end;
$$;

do $$
declare v_flavor record; v_source public.products%rowtype;
begin
  for v_flavor in select * from (values ('Plain','Plain',1),('Chocolate','Chocolate',2),('Craisins','Craisins',3),('Craisins & Chocolate','Craisins and Chocolate',4)) f(label,source_label,position)
  loop
    select p.* into v_source from public.products p
    where lower(trim(p.display_group))='homemade granola'
      and (lower(trim(p.option_label))=lower(v_flavor.source_label)
        or lower(p.name) like '%with ' || lower(v_flavor.source_label)
        or lower(p.name) like '%- ' || lower(v_flavor.source_label))
    order by p.archived, p.id limit 1;
    if v_source.id is null then raise exception 'Missing full-size granola flavor: %',v_flavor.source_label; end if;
    update public.products set price_cents=400,capacity_units=0,category='Other Delicious Treats',
      display_group='Mini Granola Gift Pouches',option_label=v_flavor.label,image_url='assets/mini_granola_4oz.png',
      description=regexp_replace(v_source.description,'Homemade Granola[^' || chr(10) || chr(13) || ']*','Mini Granola Gift Pouches - 4 oz'),
      label_ingredients=coalesce(nullif(v_source.label_ingredients,''),substring(v_source.description from '(?is)Ingredients:.*')),label_net_weight='4 oz (113 g)',
      tax_category=v_source.tax_category,shippable=v_source.shippable,track_inventory=false,inventory_group=null,
      active=true,archived=false,sort_order=v_flavor.position
    where name='Mini Granola - ' || v_flavor.label;
    if not found then
      insert into public.products(name,price_cents,capacity_units,category,display_group,option_label,image_url,description,
        label_ingredients,label_net_weight,tax_category,shippable,track_inventory,active,archived,sort_order)
      values('Mini Granola - ' || v_flavor.label,400,0,'Other Delicious Treats','Mini Granola Gift Pouches',v_flavor.label,
        'assets/mini_granola_4oz.png',regexp_replace(v_source.description,'Homemade Granola[^' || chr(10) || chr(13) || ']*','Mini Granola Gift Pouches - 4 oz'),
        coalesce(nullif(v_source.label_ingredients,''),substring(v_source.description from '(?is)Ingredients:.*')),'4 oz (113 g)',v_source.tax_category,v_source.shippable,false,true,false,v_flavor.position);
    end if;
  end loop;
end;
$$;

-- Apply to the final order contents, including admin edits and multi-flavor orders.
create or replace function public.check_mini_granola_minimum()
returns trigger language plpgsql security definer set search_path=public as $$
declare v_order uuid; v_count integer; v_orders uuid[];
begin
  -- Admin-entered orders may use smaller quantities than the storefront minimum.
  if public.is_admin() then return null; end if;
  if TG_TABLE_NAME='orders' then
    v_orders:=array[OLD.id,NEW.id];
  elsif TG_OP='INSERT' then
    v_orders:=array[NEW.order_id];
  elsif TG_OP='DELETE' then
    v_orders:=array[OLD.order_id];
  else
    v_orders:=array[OLD.order_id,NEW.order_id];
  end if;
  for v_order in select distinct id from unnest(v_orders) id where id is not null
  loop
    if not exists(select 1 from public.orders where id=v_order and fulfillment_status <> 'canceled') then continue; end if;
    select coalesce(sum(oi.quantity),0) into v_count from public.order_items oi
    join public.products p on p.id=oi.product_id
    where oi.order_id=v_order and lower(trim(p.display_group))='mini granola gift pouches';
    if v_count > 0 and v_count < 5 then
      raise exception 'Mini granola requires at least 5 pouches total. Mix and match any flavors.';
    end if;
  end loop;
  return null;
end;
$$;
revoke all on function public.check_mini_granola_minimum() from public;
drop trigger if exists mini_granola_minimum on public.order_items;
create constraint trigger mini_granola_minimum after insert or update or delete on public.order_items
  deferrable initially deferred for each row execute function public.check_mini_granola_minimum();
drop trigger if exists mini_granola_order_minimum on public.orders;
create constraint trigger mini_granola_order_minimum after update on public.orders
  deferrable initially deferred for each row execute function public.check_mini_granola_minimum();

-- Exclude minis from full-size granola reward earning and redemption.
do $$
declare v_function record; v_definition text; v_updated text;
begin
  for v_function in select p.oid from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname in ('place_order','get_customer_rewards','admin_list_rewards')
  loop
    v_definition:=pg_get_functiondef(v_function.oid);
    v_updated:=replace(v_definition,
      'or lower(trim(p.name)) like ''%granola%''',
      'or (lower(trim(p.name)) like ''%granola%'' and lower(trim(p.name)) not like ''mini granola%'')');
    v_updated:=replace(v_updated,
      'or lower(trim(coalesce(p.name, oi.custom_name, ''''))) like ''%granola%''',
      'or (lower(trim(coalesce(p.name, oi.custom_name, ''''))) like ''%granola%'' and lower(trim(coalesce(p.name, oi.custom_name, ''''))) not like ''mini granola%'')');
    if v_updated <> v_definition then execute v_updated; end if;
  end loop;
end;
$$;

do $$
declare
  v_source public.products%rowtype;
  v_name text;
  v_ingredients text := 'Ingredients: Butter, organic honey, powdered sugar, vanilla extract, cinnamon, pumpkin spice (cinnamon, ginger, nutmeg, allspice, mace, cloves).' || chr(10) || 'Contains: Milk.';
begin
  if not exists(select 1 from public.products where lower(trim(display_group))='honey butter' and active and not archived) then
    raise exception 'No currently offered regular Honey Butter sizes were found';
  end if;
  for v_source in select * from public.products
    where lower(trim(display_group))='honey butter' and active and not archived
    order by sort_order,price_cents,id
  loop
    if nullif(trim(v_source.option_label),'') is null then raise exception 'Regular Honey Butter needs size labels'; end if;
    v_name := 'Pumpkin Spice Honey Butter - ' || trim(v_source.option_label);
    update public.products set price_cents=v_source.price_cents,capacity_units=0,
      description=v_ingredients,label_ingredients=v_ingredients,
      category=v_source.category,display_group='Pumpkin Spice Honey Butter',option_label=v_source.option_label,
      image_url='assets/pump_spice_honey_butter.png',tax_category=v_source.tax_category,
      shippable=v_source.shippable,sort_order=v_source.sort_order,active=true,archived=false
    where name=v_name;
    if not found then
      insert into public.products(name,description,price_cents,capacity_units,category,display_group,option_label,
        image_url,tax_category,shippable,track_inventory,active,archived,sort_order,label_net_weight,label_ingredients)
      values(v_name,v_ingredients,v_source.price_cents,0,v_source.category,'Pumpkin Spice Honey Butter',
        v_source.option_label,'assets/pump_spice_honey_butter.png',v_source.tax_category,v_source.shippable,
        false,true,false,v_source.sort_order,v_source.label_net_weight,v_ingredients);
    end if;
  end loop;
end;
$$;

notify pgrst, 'reload schema';
