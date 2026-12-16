-- Run in Supabase SQL Editor. Existing constraint triggers use this replacement.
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
