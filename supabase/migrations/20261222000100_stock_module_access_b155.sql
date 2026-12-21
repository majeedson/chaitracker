-- Stock permission follows the same role defaults and explicit overrides as other operational modules.
CREATE OR REPLACE FUNCTION private.has_module_access(p_module text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select coalesce((select case when u.access_class='ADMIN' then true
 when not private.has_photo_checkin(u.id) then false
 when p_module not in('orders','purchase','extra-time','delta','summary','cigarettes','stock') then false
 when jsonb_typeof(u.permissions->'module_access'->p_module)='boolean' then (u.permissions->'module_access'->>p_module)::boolean
 else p_module in('orders','purchase','extra-time','cigarettes','stock') or (p_module='summary' and u.role in('Manager','Ops Manager'))
 end from public.users u where u.auth_user_id=auth.uid() and u.active limit 1),false)
$function$;

CREATE OR REPLACE FUNCTION private.validate_module_permissions(p_permissions jsonb)
 RETURNS void
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
begin
 if p_permissions is null then return;end if;
 if jsonb_typeof(p_permissions)<>'object' then raise exception 'Permissions must be an object';end if;
 if p_permissions ? 'module_access' then
 if jsonb_typeof(p_permissions->'module_access')<>'object' then raise exception 'Module access must be an object';end if;
 if exists(select 1 from jsonb_each(p_permissions->'module_access') e where e.key not in('orders','purchase','extra-time','delta','summary','cigarettes','stock') or jsonb_typeof(e.value)<>'boolean') then
 raise exception 'Choose true or false for the supported access domains';end if;end if;
end $function$;

CREATE OR REPLACE FUNCTION public.close_stock_day(p_outlet_id integer, p_business_date date, p_user_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_admin boolean;
begin
  perform private.require_module_access('stock');
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_allows(p_outlet_id::integer)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 select * into v_actor from public.users where id=p_user_id and active=true and auth_user_id=auth.uid();if not found then raise exception 'Authenticated CafeTracker user required';end if;
 v_admin:=coalesce(v_actor.access_class,'STAFF')='ADMIN';
 if not v_admin and v_actor.role not in('Manager','Ops Manager') then raise exception 'Manager or Admin access required';end if;
 if not v_admin and v_actor.outlet_id<>p_outlet_id then raise exception 'You cannot close stock for another outlet';end if;
 insert into public.business_days(outlet_id,business_date,stock_status,stock_closed_by,stock_closed_at) values(p_outlet_id,p_business_date,'CLOSED',v_actor.id,now()) on conflict(outlet_id,business_date) do update set stock_status='CLOSED',stock_closed_by=excluded.stock_closed_by,stock_closed_at=excluded.stock_closed_at;
end $function$;

CREATE OR REPLACE FUNCTION public.get_monthly_stock(p_outlet_id bigint, p_business_date date)
 RETURNS TABLE(item_id text, item_name text, category_name text, stock_unit text, count_cycle text, order_strategy text, minimum_stock numeric, target_stock numeric, order_rounding numeric, preferred_vendor_id bigint, vendor_name text, last_count numeric, last_count_date date, pieces_per_pack integer)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
with take_counts as (
 select distinct on(sl.item_id) sl.item_id,sl.counted_quantity_base qty,st.business_date dt
 from public.stocktakes st join public.stocktake_lines sl on sl.stocktake_id=st.id
 where st.outlet_id=p_outlet_id and st.business_date<=p_business_date and st.status='SUBMITTED'
 order by sl.item_id,st.business_date desc,st.submitted_at desc nulls last,st.id desc
), legacy_counts as (
 select distinct on(ie.item_id) ie.item_id,ie.count_now::numeric qty,ie.business_date::date dt
 from public.inventory_entries ie where ie.outlet_id=p_outlet_id and ie.business_date<=p_business_date
 order by ie.item_id,ie.business_date desc,ie.created_at desc
), best as (
 select oi.item_id,case when tc.dt is not null and (lc.dt is null or tc.dt>=lc.dt) then tc.qty else lc.qty end qty,greatest(tc.dt,lc.dt) dt
 from public.outlet_items oi left join take_counts tc on tc.item_id=oi.item_id left join legacy_counts lc on lc.item_id=oi.item_id
 where oi.outlet_id=p_outlet_id
)
select oi.item_id::text,i.name,c.name,coalesce(oi.stock_unit,i.unit),oi.count_cycle,oi.order_strategy,
coalesce(oi.minimum_stock,i.minimum_stock,0),coalesce(oi.target_stock,i.reorder_qty,oi.minimum_stock,i.minimum_stock,0),
coalesce(oi.order_rounding,1),oi.preferred_vendor_id,v.name,coalesce(b.qty,0),b.dt,cp.pieces_per_pack
from public.outlet_items oi join public.items i on i.id=oi.item_id left join public.categories c on c.id=i.category_id
left join public.vendors v on v.id=oi.preferred_vendor_id left join best b on b.item_id=oi.item_id
left join public.cigarette_profiles cp on cp.item_id=oi.item_id
where oi.outlet_id=p_outlet_id and private.has_module_access('stock') and private.can_operate_outlet(p_outlet_id::integer) and oi.active=true and i.active=true
order by c.name,i.name $function$;

CREATE OR REPLACE FUNCTION public.get_stock_purchase_quantities(p_outlet_id integer, p_business_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_rows jsonb;
begin
  perform private.require_module_access('stock');
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_allows(p_outlet_id::integer)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
  if not private.can_operate_outlet(p_outlet_id) then raise exception 'Outlet access denied' using errcode='42501';end if;
  select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) into v_rows from(
    select p.item_id,p.business_date,p.qty,p.unit from public.purchases p
    where p.outlet_id=p_outlet_id and p.item_id is not null and p.business_date<=p_business_date
    order by p.business_date desc limit 500
  ) x;
  return v_rows;
end $function$;

CREATE OR REPLACE FUNCTION public.get_tonights_stock(p_outlet_id bigint, p_business_date date)
 RETURNS TABLE(item_id text, item_name text, category_name text, stock_unit text, count_cycle text, order_strategy text, minimum_stock numeric, target_stock numeric, order_rounding numeric, preferred_vendor_id bigint, vendor_name text, last_count numeric, last_count_date date, pieces_per_pack integer)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
with take_counts as (
 select distinct on(sl.item_id) sl.item_id,sl.counted_quantity_base qty,st.business_date dt
 from public.stocktakes st join public.stocktake_lines sl on sl.stocktake_id=st.id
 where st.outlet_id=p_outlet_id and st.business_date<=p_business_date and st.status='SUBMITTED'
 order by sl.item_id,st.business_date desc,st.submitted_at desc nulls last,st.id desc
), legacy_counts as (
 select distinct on(ie.item_id) ie.item_id,ie.count_now::numeric qty,ie.business_date::date dt
 from public.inventory_entries ie where ie.outlet_id=p_outlet_id and ie.business_date<=p_business_date
 order by ie.item_id,ie.business_date desc,ie.created_at desc
), best as (
 select oi.item_id,
 case when tc.dt is not null and (lc.dt is null or tc.dt>=lc.dt) then tc.qty else lc.qty end qty,
 greatest(tc.dt,lc.dt) dt
 from public.outlet_items oi left join take_counts tc on tc.item_id=oi.item_id left join legacy_counts lc on lc.item_id=oi.item_id
 where oi.outlet_id=p_outlet_id
)
select oi.item_id::text,i.name,c.name,coalesce(oi.stock_unit,i.unit),oi.count_cycle,oi.order_strategy,
coalesce(oi.minimum_stock,i.minimum_stock,0),coalesce(oi.target_stock,i.reorder_qty,oi.minimum_stock,i.minimum_stock,0),
coalesce(oi.order_rounding,1),oi.preferred_vendor_id,v.name,coalesce(b.qty,0),b.dt,cp.pieces_per_pack
from public.outlet_items oi join public.items i on i.id=oi.item_id left join public.categories c on c.id=i.category_id
left join public.vendors v on v.id=oi.preferred_vendor_id left join best b on b.item_id=oi.item_id
left join public.cigarette_profiles cp on cp.item_id=oi.item_id
where oi.outlet_id=p_outlet_id and private.has_module_access('stock') and private.can_operate_outlet(p_outlet_id::integer) and oi.active=true and i.active=true and
(oi.count_cycle in('DAILY','CONTROLLED') or (oi.count_cycle='WEEKLY' and extract(dow from p_business_date)::int=coalesce(oi.count_weekday,5)) or (oi.count_cycle='MONTHLY' and p_business_date=(date_trunc('month',p_business_date)+interval '1 month - 1 day')::date))
order by case oi.count_cycle when 'CONTROLLED' then 0 when 'DAILY' then 1 when 'WEEKLY' then 2 else 3 end,c.name,i.name
$function$;

CREATE OR REPLACE FUNCTION public.save_monthly_stocktake(p_outlet_id bigint, p_business_date date, p_user_id uuid, p_entries jsonb)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_location bigint;v_take bigint;e jsonb;
begin
  perform private.require_module_access('stock');
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_allows(p_outlet_id::integer)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 if not private.can_operate_outlet(p_outlet_id::integer) or p_user_id is distinct from private.actor_id() then
   raise exception 'Not authorized for this café';
 end if;
 if exists(select 1 from jsonb_array_elements(p_entries) z join public.cigarette_profiles c on c.item_id=z->>'item_id') then raise exception 'Use the Cigarettes module for cigarette stock';end if;
 select id into v_location from public.stock_locations where outlet_id=p_outlet_id and is_default=true limit 1;
 insert into public.stocktakes(outlet_id,location_id,business_date,stocktake_type,status,started_by,submitted_by,submitted_at)
 values(p_outlet_id,v_location,p_business_date,'MONTHLY','SUBMITTED',p_user_id,p_user_id,now()) returning id into v_take;
 for e in select * from jsonb_array_elements(p_entries) loop
  insert into public.stocktake_lines(stocktake_id,item_id,counted_quantity_base,display_quantity,display_unit,note)
  values(v_take,e->>'item_id',(e->>'count_now')::numeric,(e->>'count_now')::numeric,e->>'unit',null);
 end loop;
 return v_take;
end $function$;

CREATE OR REPLACE FUNCTION public.save_stock_counts(p_outlet_id integer, p_business_date date, p_user_id uuid, p_entries jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare inserted_count integer;v_actor public.users;v_admin boolean;v_first boolean;v_active_count int;v_entry_count int;
begin
  perform private.require_module_access('stock');
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_allows(p_outlet_id::integer)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 select * into v_actor from public.users where id=p_user_id and active=true and auth_user_id=auth.uid();if not found then raise exception 'Authenticated CafeTracker user required';end if;
 v_admin:=coalesce(v_actor.access_class,'STAFF')='ADMIN';if not v_admin and v_actor.outlet_id<>p_outlet_id then raise exception 'You cannot save stock for another outlet';end if;
 if p_entries is null or jsonb_typeof(p_entries)<>'array' then raise exception 'Stock entries must be an array';end if;
 if exists(select 1 from public.business_days where outlet_id=p_outlet_id and business_date=p_business_date and stock_status='CLOSED') then raise exception 'Stock day is already closed';end if;
 v_first:=not exists(select 1 from public.inventory_entries where outlet_id=p_outlet_id);
 if v_first then
  select count(*) into v_active_count from public.items where active=true;
  select count(distinct x.item_id) into v_entry_count from jsonb_to_recordset(p_entries) x(item_id varchar,count_now numeric,unit varchar) join public.items i on i.id=x.item_id and i.active=true;
  if v_entry_count<>v_active_count then raise exception 'First stock snapshot requires all active items (% required, % supplied)',v_active_count,v_entry_count;end if;
 end if;
 insert into public.inventory_entries(id,business_date,outlet_id,user_id,item_id,count_now,unit)
 select 'INV-'||to_char(clock_timestamp(),'YYYYMMDDHH24MISSMS')||'-'||substr(md5(random()::text),1,8),p_business_date,p_outlet_id,v_actor.id,x.item_id,x.count_now,x.unit
 from jsonb_to_recordset(p_entries) x(item_id varchar,count_now numeric,unit varchar) join public.items i on i.id=x.item_id and i.active=true;
 get diagnostics inserted_count=row_count;
 insert into public.business_days(outlet_id,business_date,stock_status) values(p_outlet_id,p_business_date,'OPEN') on conflict(outlet_id,business_date) do update set stock_status=case when public.business_days.stock_status='CLOSED' then 'CLOSED' else 'OPEN' end;
 return inserted_count;
end $function$;

CREATE OR REPLACE FUNCTION public.save_tonights_stocktake(p_outlet_id bigint, p_business_date date, p_user_id uuid, p_entries jsonb)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_location bigint; v_take bigint; e jsonb;
begin
  perform private.require_module_access('stock');
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_allows(p_outlet_id::integer)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 if not private.can_operate_outlet(p_outlet_id::integer) or p_user_id is distinct from private.actor_id() then
   raise exception 'Not authorized for this café';
 end if;
 if exists(select 1 from jsonb_array_elements(p_entries) z join public.cigarette_profiles c on c.item_id=z->>'item_id') then raise exception 'Use the Cigarettes module for cigarette stock';end if;
 select id into v_location from public.stock_locations where outlet_id=p_outlet_id and is_default=true limit 1;
 insert into public.stocktakes(outlet_id,location_id,business_date,stocktake_type,status,started_by,submitted_by,submitted_at)
 values(p_outlet_id,v_location,p_business_date,'DAILY','SUBMITTED',p_user_id,p_user_id,now())
 returning id into v_take;
 for e in select * from jsonb_array_elements(p_entries) loop
   insert into public.stocktake_lines(stocktake_id,item_id,counted_quantity_base,display_quantity,display_unit,note)
   values(v_take,e->>'item_id',(e->>'count_now')::numeric,(e->>'count_now')::numeric,e->>'unit',null);
 end loop;
 return v_take;
end $function$;

alter policy stocktakes_outlet on public.stocktakes using (private.has_module_access('stock') and private.can_operate_outlet(outlet_id));

CREATE OR REPLACE FUNCTION public.get_app_release() RETURNS jsonb LANGUAGE sql STABLE SET search_path TO '' AS $function$ select jsonb_build_object('schema_build',155) $function$;
