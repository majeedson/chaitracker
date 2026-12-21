-- Phase 3: server-side RPC guards. Activation remains disabled.
create function private.admin_scope_staff_history(p_staff_id integer) returns boolean
language sql stable security definer set search_path = '' as $$
 select private.admin_scope_staff(p_staff_id) and (not private.admin_scope_restricted() or (
   not exists(select 1 from public.attendance a where a.staff_id=p_staff_id and not private.admin_scope_allows(a.outlet_id))
   and not exists(select 1 from public.salary_records r where r.staff_id=p_staff_id and not private.admin_scope_allows(r.outlet_id))
   and not exists(select 1 from public.staff_advance_requests a where a.staff_id=p_staff_id and not private.admin_scope_allows(a.outlet_id))
   and not exists(select 1 from public.leave_requests l where l.staff_id=p_staff_id and not private.admin_scope_allows(l.outlet_id))
   and not exists(select 1 from public.staff_payments p where p.staff_id=p_staff_id and not private.admin_scope_allows(p.outlet_id))
   and not exists(select 1 from public.staff_shifts ss where ss.staff_id=p_staff_id and not private.admin_scope_allows(ss.outlet_id))
   and not exists(select 1 from public.extra_time_payments p join public.users u on u.id=p.staff_user_id
      join public.extra_time_dispatches d on d.id=p.dispatch_id join public.extra_time_requests r on r.id=d.request_id
      where u.staff_id=p_staff_id and not private.admin_scope_allows(r.source_outlet_id))
 ))
$$;
revoke all on function private.admin_scope_staff_history(integer) from public,anon,authenticated;
-- Refuse mixed-cafe payroll history until a separate historic-cafe access model is implemented.

CREATE OR REPLACE FUNCTION public.admin_reset_staff_access(p_staff_id integer, p_reset_type text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_user public.users;v_files jsonb:='[]'::jsonb;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_staff(p_staff_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 select * into v_actor from public.users where auth_user_id=auth.uid() and active=true;
 if v_actor.id is null or v_actor.access_class<>'ADMIN' then raise exception 'Admin access required' using errcode='42501';end if;
 if p_reset_type is null or p_reset_type not in('PIN','PROFILE') then raise exception 'Choose PIN or PROFILE reset';end if;
 perform 1 from public.staff where id=p_staff_id for update;
 select * into v_user from public.users where staff_id=p_staff_id for update;
 if v_user.id is null then raise exception 'Staff account not found';end if;
 if v_user.access_class<>'STAFF' or v_user.is_super_user then raise exception 'Only employee accounts can be reset';end if;
 if p_reset_type='PROFILE' then
  select coalesce(jsonb_agg(jsonb_build_object('bucket_id',bucket_id,'name',name)),'[]'::jsonb) into v_files
   from storage.objects where bucket_id in('employee-documents','employee-photos') and split_part(name,'/',1)=v_user.id::text;
  delete from public.employee_profiles where user_id=v_user.id;
 end if;
 update public.users set auth_user_id=null,pin_hash=null,pin_set_at=null,last_login_at=null,
  pin_setup_hash=case when p_reset_type='PIN' then encode(extensions.digest('1234','sha256'),'hex') end,
  pin_setup_expires_at=case when p_reset_type='PIN' then now()+interval '24 hours' end,
  failed_login_attempts=0,locked_until=null,setup_revision=gen_random_uuid() where id=v_user.id;
 insert into public.pin_reset_audit(target_user_id,reset_by,reset_type) values(v_user.id,v_actor.id,p_reset_type);
 return jsonb_build_object('user_id',v_user.id,'reset_type',p_reset_type,'files',v_files);
end $function$;

CREATE OR REPLACE FUNCTION public.admin_save_staff_shift(p_staff_id integer, p_start_time time without time zone, p_effective_from date)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_outlet integer;v_day date;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_staff(p_staff_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 select * into v_actor from public.users where auth_user_id=auth.uid() and active and deleted_at is null;
 if v_actor.id is null or coalesce(v_actor.access_class,'STAFF')<>'ADMIN' then raise exception 'Admin access required' using errcode='42501';end if;
 select outlet_id into v_outlet from public.staff where id=p_staff_id for update;
 if v_outlet is null or exists(select 1 from public.users where staff_id=p_staff_id and deleted_at is not null) then raise exception 'Active employment record required';end if;
 v_day:=public.get_effective_business_day(v_outlet,now());
 if p_effective_from is null or p_effective_from<v_day then raise exception 'Shift changes must take effect today or later; historical attendance is preserved';end if;
 insert into public.staff_shift_settings(staff_id,effective_from,start_time,changed_by) values(p_staff_id,p_effective_from,p_start_time,v_actor.id)
 on conflict(staff_id,effective_from) do update set start_time=excluded.start_time,changed_by=excluded.changed_by,created_at=now();
 if p_effective_from=v_day then perform private.recalculate_attendance_shift(p_staff_id,v_day,v_actor.id,'Regular shift changed effective today');end if;
 insert into public.admin_access_audit(action,target_user_id,target_name,performed_by,details)
 select 'SET_STAFF_SHIFT',id,name,v_actor.id,jsonb_build_object('start_time',p_start_time,'effective_from',p_effective_from) from public.users where staff_id=p_staff_id;
end $function$;

CREATE OR REPLACE FUNCTION public.admin_set_login_visibility(p_user_id uuid, p_visible boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_target public.users;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_user(p_user_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 select * into v_actor from public.users where auth_user_id=auth.uid() and active=true and deleted_at is null;
 if v_actor.id is null or v_actor.access_class<>'ADMIN' then raise exception 'Admin access required' using errcode='42501';end if;
 if p_visible is null then raise exception 'Choose whether to show this account';end if;
 -- Serialize admin visibility changes so at least one active administrator stays selectable.
 perform 1 from public.users where access_class='ADMIN' order by id for update;
 select * into v_target from public.users where id=p_user_id for update;
 if v_target.id is null then raise exception 'Account not found';end if;
 if v_target.deleted_at is not null then raise exception 'Archived accounts cannot appear in login';end if;
 if v_target.access_class='ADMIN' and not coalesce(v_actor.is_super_user,false) then raise exception 'Super User access required for administrator accounts' using errcode='42501';end if;
 if v_target.access_class='ADMIN' and v_target.active and not p_visible and not exists(select 1 from public.users where access_class='ADMIN' and active=true and show_on_login=true and deleted_at is null and id<>p_user_id) then raise exception 'Keep at least one active administrator visible in login';end if;
 if v_target.show_on_login is distinct from p_visible then
  update public.users set show_on_login=p_visible where id=p_user_id;
  insert into public.admin_access_audit(action,target_user_id,target_name,performed_by,details) values('SET_LOGIN_VISIBILITY',p_user_id,v_target.name,v_actor.id,jsonb_build_object('show_on_login',p_visible));
 end if;
end $function$;

CREATE OR REPLACE FUNCTION public.close_daily_summary(p_summary_id character varying, p_user_id uuid)
 RETURNS daily_summaries
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_summary public.daily_summaries;v_actor public.users;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_summary(p_summary_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 perform private.require_module_access('summary');
 select * into v_actor from public.users where id=p_user_id and active=true and auth_user_id=auth.uid();
 if not found or (coalesce(v_actor.access_class,'STAFF')<>'ADMIN' and not private.has_module_access('summary')) then raise exception 'Manager or Admin access required';end if;
 select * into v_summary from public.daily_summaries where id=p_summary_id;if not found then raise exception 'Daily summary not found: %',p_summary_id;end if;
 if coalesce(v_actor.access_class,'STAFF')<>'ADMIN' and v_actor.outlet_id<>v_summary.outlet_id then raise exception 'You cannot close another outlet summary';end if;
 update public.daily_summaries set is_closed=true,summary_status='CLOSED',closed_by=p_user_id,closed_at=now() where id=p_summary_id returning * into v_summary;
 update public.business_days set summary_status='CLOSED' where outlet_id=v_summary.outlet_id and business_date=v_summary.business_date;
 insert into public.daily_summary_audit(summary_id,outlet_id,business_date,action,actor_user_id,actor_name,actor_role) values(v_summary.id,v_summary.outlet_id,v_summary.business_date,'CLOSED',v_actor.id,v_actor.name,case when v_actor.access_class='ADMIN' then 'Admin' else v_actor.role end);
 return v_summary;
end $function$;

CREATE OR REPLACE FUNCTION public.close_stock_day(p_outlet_id integer, p_business_date date, p_user_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_admin boolean;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_allows(p_outlet_id::integer)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 select * into v_actor from public.users where id=p_user_id and active=true and auth_user_id=auth.uid();if not found then raise exception 'Authenticated CafeTracker user required';end if;
 v_admin:=coalesce(v_actor.access_class,'STAFF')='ADMIN';
 if not v_admin and v_actor.role not in('Manager','Ops Manager') then raise exception 'Manager or Admin access required';end if;
 if not v_admin and v_actor.outlet_id<>p_outlet_id then raise exception 'You cannot close stock for another outlet';end if;
 insert into public.business_days(outlet_id,business_date,stock_status,stock_closed_by,stock_closed_at) values(p_outlet_id,p_business_date,'CLOSED',v_actor.id,now()) on conflict(outlet_id,business_date) do update set stock_status='CLOSED',stock_closed_by=excluded.stock_closed_by,stock_closed_at=excluded.stock_closed_at;
end $function$;

CREATE OR REPLACE FUNCTION public.correct_attendance(p_attendance_id integer, p_punch_time time without time zone, p_reason text)
 RETURNS attendance
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_att public.attendance;v_result public.attendance;
begin
  if private.admin_scope_restricted() and not coalesce((exists(select 1 from public.attendance a where a.id=p_attendance_id and private.admin_scope_allows(a.outlet_id))),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 select * into v_att from public.attendance where id=p_attendance_id;
 if v_att.id is null then raise exception 'Attendance record not found';end if;
 select * into v_result from public.save_attendance_correction(v_att.staff_id,v_att.attendance_date,coalesce(v_att.shift_start,private.resolve_staff_shift(v_att.staff_id,v_att.attendance_date)),p_punch_time,'Present',p_reason,to_jsonb(v_att));
 return v_result;
end $function$;

CREATE OR REPLACE FUNCTION public.create_low_stock_purchase_order(p_outlet_id integer, p_vendor_id integer, p_user_id uuid)
 RETURNS character varying
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_date date;v_id varchar;v_count int;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_allows(p_outlet_id::integer)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 perform private.require_module_access('orders');
 select * into v_actor from public.users where id=p_user_id and active=true and auth_user_id=auth.uid();if not found or coalesce(v_actor.access_class,'STAFF')<>'ADMIN' then raise exception 'Admin access required';end if;
 if not exists(select 1 from public.vendors where id=p_vendor_id) then raise exception 'Vendor not found';end if;
 v_date:=public.get_effective_business_day(p_outlet_id,now());v_id:='PO-'||p_outlet_id||'-'||to_char(clock_timestamp(),'YYYYMMDDHH24MISSMS');
 insert into public.purchase_orders(id,business_date,outlet_id,vendor_id,created_by,status,message) values(v_id,v_date,p_outlet_id,p_vendor_id,v_actor.id,'DRAFT','Generated from current stock below minimum');
 insert into public.purchase_order_items(purchase_order_id,item_id,current_stock,minimum_stock,reorder_qty,order_qty)
 select v_id,c.item_id,c.count_now,c.minimum_stock,c.reorder_qty,greatest(coalesce(c.reorder_qty,0),coalesce(c.minimum_stock,0)-coalesce(c.count_now,0))
 from public.current_stock c join public.items i on i.id=c.item_id
 where c.outlet_id=p_outlet_id and i.vendor_id=p_vendor_id and coalesce(c.minimum_stock,0)>0 and coalesce(c.count_now,0)<c.minimum_stock;
 get diagnostics v_count=row_count;if v_count=0 then delete from public.purchase_orders where id=v_id;raise exception 'No below-minimum items for this vendor';end if;
 return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.create_manual_purchase_order(p_outlet_id integer, p_vendor_id integer, p_user_id uuid, p_lines jsonb)
 RETURNS character varying
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_id varchar;
  v_date date;
  v_line jsonb;
  v_item_id varchar;
  v_qty numeric;
  v_count integer := 0;
  v_current numeric;
  v_minimum numeric;
  v_target numeric;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_allows(p_outlet_id::integer)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 perform private.require_module_access('orders');
  if not private.is_admin() or p_user_id is distinct from private.actor_id() then
    raise exception 'Admin access required';
  end if;
  if not exists(select 1 from public.outlets where id=p_outlet_id) then
    raise exception 'Café not found';
  end if;
  if not exists(select 1 from public.vendors where id=p_vendor_id and purchase_enabled) then
    raise exception 'Vendor not found';
  end if;
  if jsonb_typeof(p_lines) is distinct from 'array' then
    raise exception 'Add at least one item';
  end if;
  if jsonb_array_length(p_lines)=0 then
    raise exception 'Add at least one item';
  end if;
  if jsonb_array_length(p_lines)>100 then raise exception 'Too many items in one order'; end if;

  -- Check the entire order before creating the header, so invalid input leaves no draft.
  for v_line in select value from jsonb_array_elements(p_lines) loop
    if jsonb_typeof(v_line) is distinct from 'object' or
       jsonb_typeof(v_line->'item_id') is distinct from 'string' or
       jsonb_typeof(v_line->'qty') is distinct from 'number' then
      raise exception 'Each item needs a quantity';
    end if;
    v_item_id:=v_line->>'item_id';
    v_qty:=(v_line->>'qty')::numeric;
    if v_qty<=0 or v_qty>1000000 then raise exception 'Quantity must be positive'; end if;
    if not exists(select 1 from public.outlet_items oi
      join public.items i on i.id=oi.item_id
      where oi.outlet_id=p_outlet_id and oi.item_id=v_item_id and oi.active=true
        and i.active=true and i.purchase_enabled and private.purchase_name_allowed((select name from public.vendors where id=p_vendor_id),i.name) and coalesce(oi.preferred_vendor_id,i.vendor_id)=p_vendor_id) then
      raise exception 'Item is unavailable from this vendor at this café';
    end if;
  end loop;
  if (select count(*) from jsonb_array_elements(p_lines)) <>
     (select count(distinct value->>'item_id') from jsonb_array_elements(p_lines)) then
    raise exception 'An item can appear only once';
  end if;

  v_date:=public.get_effective_business_day(p_outlet_id,now());
  v_id:='PO-'||p_outlet_id||'-'||to_char(clock_timestamp(),'YYYYMMDDHH24MISSMS');
  insert into public.purchase_orders(id,business_date,outlet_id,vendor_id,created_by,
    status,message,order_method)
  values(v_id,v_date,p_outlet_id,p_vendor_id,p_user_id,'DRAFT',
    'Manually selected items','MANUAL');

  for v_line in select value from jsonb_array_elements(p_lines) loop
    v_item_id:=v_line->>'item_id';
    v_qty:=(v_line->>'qty')::numeric;
    select c.count_now,coalesce(oi.minimum_stock,0),coalesce(oi.target_stock,0)
      into v_current,v_minimum,v_target
    from public.outlet_items oi
    left join public.current_stock c on c.outlet_id=oi.outlet_id and c.item_id=oi.item_id
    where oi.outlet_id=p_outlet_id and oi.item_id=v_item_id;
    insert into public.purchase_order_items(purchase_order_id,item_id,current_stock,
      minimum_stock,reorder_qty,order_qty,suggestion_method)
    values(v_id,v_item_id,coalesce(v_current,0),coalesce(v_minimum,0),
      coalesce(v_target,0),v_qty,'MANUAL');
    v_count:=v_count+1;
  end loop;
  return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.decide_staff_advance(p_id uuid, p_approve boolean, p_note text DEFAULT ''::text)
 RETURNS staff_advance_requests
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_row public.staff_advance_requests;v_owner boolean;
begin
  if private.admin_scope_restricted() and not coalesce((exists(select 1 from public.staff_advance_requests a where a.id=p_id and private.admin_scope_allows(a.outlet_id))),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
  select * into v_actor from public.users where auth_user_id=auth.uid() and active=true;
  if not found then raise exception 'Authenticated user required';end if;
  select * into v_row from public.staff_advance_requests where id=p_id for update;
  if not found or v_row.status<>'REQUESTED' then raise exception 'Request is not pending';end if;
  if p_approve is null then raise exception 'Decision is required';end if;
  v_owner:=coalesce(v_actor.access_class,'')='ADMIN';
  if v_actor.staff_id=v_row.staff_id then raise exception 'You cannot approve your own advance';end if;
  if not v_owner and (v_actor.role not in ('Manager','Ops Manager') or v_actor.outlet_id<>v_row.outlet_id or v_row.amount>500)
    then raise exception 'Owner approval required';end if;
  if length(coalesce(p_note,''))>500 then raise exception 'Note is too long';end if;
  update public.staff_advance_requests set status=case when p_approve then 'APPROVED' else 'REJECTED' end,
    decided_by=v_actor.id,decided_at=now(),decision_note=coalesce(p_note,'') where id=p_id returning * into v_row;
  return v_row;
end $function$;

CREATE OR REPLACE FUNCTION public.dispatch_transfer(p_outlet_id integer, p_prepared_by uuid, p_lines jsonb, p_prep_qty numeric DEFAULT NULL::numeric, p_rate numeric DEFAULT NULL::numeric)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor_id uuid; v_actor_outlet integer; v_actor_access text;
  v_request public.extra_time_requests; v_line jsonb;
  v_first_dispatch bigint; v_dispatch_id bigint; v_count integer := 0; v_category text; v_group uuid;
  v_staff_id uuid; v_qty numeric;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_allows(p_outlet_id::integer)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 perform private.require_module_access('extra-time');
  select id,outlet_id,access_class into v_actor_id,v_actor_outlet,v_actor_access
    from public.users where auth_user_id=auth.uid() and active=true;
  if not found or (coalesce(v_actor_access,'STAFF')<>'ADMIN' and v_actor_outlet<>p_outlet_id)
    then raise exception 'Not authorized for this café'; end if;
  select id into v_staff_id from public.users
    where id=p_prepared_by and active=true and outlet_id=p_outlet_id;
  if not found then raise exception 'Select an active preparer at this café'; end if;
  if jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)=0 then raise exception 'No items to dispatch'; end if;
  if (select count(*) from jsonb_array_elements(p_lines) x) <>
     (select count(distinct (x->>'request_id')::bigint) from jsonb_array_elements(p_lines) x)
    then raise exception 'Duplicate request line'; end if;
  for v_line in select * from jsonb_array_elements(p_lines) loop
    select * into v_request from public.extra_time_requests
      where id=(v_line->>'request_id')::bigint and source_outlet_id=p_outlet_id
      and status='REQUESTED' for update;
    if not found then raise exception 'Request is missing or already dispatched'; end if;
    if v_count>0 and (v_request.request_group<>v_group or v_request.category<>v_category)
      then raise exception 'Dispatch one request category at a time'; end if;
    v_group:=v_request.request_group; v_category:=v_request.category;
    v_qty:=(v_line->>'qty')::numeric;
    if v_qty is null or v_qty<=0 then raise exception 'Prepared quantity must be positive'; end if;
    insert into public.extra_time_dispatches(request_id,prepared_by,prep_qty,prep_unit,
      dispatched_qty,dispatch_unit,dispatched_by)
      values(v_request.id,p_prepared_by,case when v_count=0 then p_prep_qty end,
        case when v_count=0 and p_prep_qty is not null then
          case when v_category='CHICKEN_PATTY' then 'Chicken' else 'Pc' end end,
        v_qty,v_request.unit,v_actor_id)
      returning id into v_dispatch_id;
    if v_count=0 then v_first_dispatch:=v_dispatch_id; end if;
    update public.extra_time_requests set status='DISPATCHED' where id=v_request.id;
    v_count:=v_count+1;
  end loop;
  if v_category<>'JUICES' then
    if p_prep_qty is null or p_prep_qty<=0 or p_rate is null or p_rate<0
      then raise exception 'Preparation quantity and non-negative rate are required'; end if;
    insert into public.extra_time_payments(dispatch_id,staff_user_id,category,basis_qty,basis_unit,rate,status)
      values(v_first_dispatch,p_prepared_by,v_category,
        p_prep_qty,case when v_category='CHICKEN_PATTY' then 'Chicken' else 'Pc' end,p_rate,'READY');
  end if;
  return v_count;
end $function$;

CREATE OR REPLACE FUNCTION public.get_attendance_calendar(p_outlet_id integer, p_staff_id integer DEFAULT NULL::integer, p_start_date date DEFAULT CURRENT_DATE, p_end_date date DEFAULT CURRENT_DATE)
 RETURNS TABLE(attendance_date date, staff_id integer, staff_name character varying, outlet_id integer, outlet_name character varying, shift_start time without time zone, punch_time time without time zone, late_mins integer, status character varying, half_day boolean, photo_url text, is_future boolean, needs_review boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_actor public.users;
  v_tz text;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_allows(p_outlet_id) and (p_staff_id is null or private.admin_scope_staff(p_staff_id))),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
  select * into v_actor from public.users where auth_user_id=auth.uid() and active=true;
  if not found then raise exception 'Authenticated CafeTracker user required'; end if;
  if v_actor.role <> 'Owner' and v_actor.outlet_id <> p_outlet_id then raise exception 'Outlet access denied'; end if;
  if v_actor.role not in ('Owner','Manager','Ops Manager') then
    if v_actor.staff_id is null then raise exception 'Staff profile not linked'; end if;
    if p_staff_id is null or p_staff_id <> v_actor.staff_id then raise exception 'Attendance access denied'; end if;
  end if;
  if p_end_date < p_start_date or p_end_date-p_start_date > 62 then raise exception 'Invalid attendance date range'; end if;

  select coalesce(o.timezone,'Asia/Kolkata') into v_tz from public.outlets o where o.id=p_outlet_id;

  return query
  with dates as (
    select generate_series(p_start_date,p_end_date,interval '1 day')::date d
  ),
  people as (
    select s.id,s.name,s.outlet_id,s.joining_date,s.employment_end_date,
           coalesce(u.role,'Staff') role
    from public.staff s
    left join public.users u on u.staff_id=s.id and u.active=true
    where s.outlet_id=p_outlet_id
      and (p_staff_id is null or s.id=p_staff_id)
      and (s.active=true or (v_actor.access_class='ADMIN' and p_staff_id=s.id))
  ),
  grid as (
    select d.d,p.*
    from dates d cross join people p
    where ((p.joining_date is null or d.d>=p.joining_date)
      and (p.employment_end_date is null or d.d<=p.employment_end_date))
      or exists(select 1 from public.attendance recorded where recorded.staff_id=p.id and recorded.attendance_date=d.d)
  ),
  resolved as (
    select g.*,a.outlet_id recorded_outlet_id,
      a.id attendance_id,a.punch_time,a.photo_url,a.half_day stored_half_day,a.status stored_status,a.late_mins stored_late,
      lr.id leave_id,lr.leave_type approved_leave_type,
      ss.shift_type,ss.status shift_status,
      coalesce(a.shift_start,private.resolve_staff_shift(g.id,g.d)) effective_shift,
      coalesce(o.attendance_grace_minutes,15) grace_mins,
      coalesce(o.half_day_late_minutes,240) half_threshold,
      coalesce(h.close_time,o.default_close_time,o.attendance_absent_cutoff,time '22:00') effective_close,
      coalesce(h.is_closed,false) outlet_closed,
      exists(
        select 1 from public.staff_weekly_offs wo
        where wo.staff_id=g.id
          and wo.day_of_week=extract(dow from g.d)::smallint
          and wo.effective_from<=g.d
          and (wo.effective_to is null or wo.effective_to>=g.d)
      ) weekly_off
    from grid g
    join public.outlets o on o.id=g.outlet_id
    left join public.attendance a on a.staff_id=g.id and a.attendance_date=g.d
    left join public.leave_requests lr on lr.staff_id=g.id and lr.status='APPROVED' and g.d between lr.start_date and lr.end_date
    left join public.staff_shifts ss on ss.staff_id=g.id and ss.shift_date=g.d
    left join lateral public.get_outlet_hours(g.outlet_id,g.d) h on true
  ),
  calc as (
    select r.*,
      case when r.punch_time is null then 0
           else coalesce(r.stored_late,greatest(0,round(extract(epoch from (r.punch_time-r.effective_shift))/60)::int)) end raw_late
    from resolved r
  )
  select
    c.d,c.id,c.name,coalesce(c.recorded_outlet_id,c.outlet_id),o.name,c.effective_shift,c.punch_time,
    case when upper(coalesce(c.approved_leave_type,''))='HALF_DAY' or c.raw_late<=c.grace_mins then 0 else c.raw_late end,
    (case
      when c.attendance_id is not null and c.stored_status not in('Absent','Leave') and c.leave_id is not null and upper(coalesce(c.approved_leave_type,''))<>'HALF_DAY' then 'NEEDS_REVIEW'
      when c.stored_status='Leave' then 'LEAVE'
      when c.stored_status='Absent' then case when c.leave_id is not null and upper(coalesce(c.approved_leave_type,''))<>'HALF_DAY' then 'LEAVE' else 'ABSENT' end
      when c.attendance_id is not null and upper(coalesce(c.approved_leave_type,''))='HALF_DAY' then 'HALF_DAY'
      when c.attendance_id is not null and (coalesce(c.stored_half_day,false) or (case when c.raw_late<=c.grace_mins then 0 else c.raw_late end)>=c.half_threshold) then 'HALF_DAY'
      when c.attendance_id is not null and (case when c.raw_late<=c.grace_mins then 0 else c.raw_late end)>0 then 'LATE'
      when c.attendance_id is not null then 'PRESENT'
      when c.leave_id is not null and upper(coalesce(c.approved_leave_type,''))='HALF_DAY' then 'HALF_DAY_LEAVE'
      when c.leave_id is not null then 'LEAVE'
      when c.outlet_closed or c.weekly_off or upper(coalesce(c.shift_type,''))='OFF' or upper(coalesce(c.shift_status,''))='OFF' then 'WEEKLY_OFF'
      when c.d > (now() at time zone v_tz)::date then 'UPCOMING'
      when c.d = (now() at time zone v_tz)::date and (now() at time zone v_tz)::time < c.effective_close then 'NOT_CHECKED_IN'
      else 'ABSENT'
    end)::varchar,
    (c.attendance_id is not null and c.stored_status not in('Absent','Leave') and (upper(coalesce(c.approved_leave_type,''))='HALF_DAY' or coalesce(c.stored_half_day,false) or (case when c.raw_late<=c.grace_mins then 0 else c.raw_late end)>=c.half_threshold)),
    c.photo_url,
    c.d > (now() at time zone v_tz)::date,
    c.attendance_id is not null and c.stored_status not in('Absent','Leave') and c.leave_id is not null and upper(coalesce(c.approved_leave_type,''))<>'HALF_DAY'
  from calc c
  join public.outlets o on o.id=coalesce(c.recorded_outlet_id,c.outlet_id) and private.admin_scope_allows(coalesce(c.recorded_outlet_id,c.outlet_id))
  order by c.d desc,c.name;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_attendance_correction_context(p_staff_id integer, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_staff public.staff;v_att public.attendance;v_outlet integer;v_day date;v_history jsonb;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_staff(p_staff_id) and not exists(select 1 from public.attendance a where a.staff_id=p_staff_id and a.attendance_date=p_date and not private.admin_scope_allows(a.outlet_id))),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 select * into v_actor from public.users where auth_user_id=auth.uid() and active and deleted_at is null;
 if v_actor.id is null or (coalesce(v_actor.access_class,'STAFF')<>'ADMIN' and v_actor.role not in('Manager','Ops Manager')) then raise exception 'Manager or admin access required' using errcode='42501';end if;
 select * into v_staff from public.staff where id=p_staff_id;
 if v_staff.id is null then raise exception 'Staff not found';end if;
 select * into v_att from public.attendance where staff_id=p_staff_id and attendance_date=p_date;
 v_outlet:=coalesce(v_att.outlet_id,v_staff.outlet_id);v_day:=public.get_effective_business_day(v_outlet,now());
 if p_date is null or p_date>v_day then raise exception 'Future attendance cannot be corrected';end if;
 if coalesce(v_actor.access_class,'STAFF')<>'ADMIN' then
  if v_actor.staff_id=p_staff_id then raise exception 'Managers cannot correct their own attendance; ask an admin';end if;
  if v_actor.outlet_id is distinct from v_outlet then raise exception 'Outlet access denied' using errcode='42501';end if;
  if p_date<v_day-1 then raise exception 'Manager can correct only today or yesterday. Owner access required.';end if;
  if v_att.id is null or not exists(select 1 from storage.objects where bucket_id='attendance-photos' and name=v_att.photo_url) then raise exception 'Photo check-in required before manager correction';end if;
 end if;
 if v_att.id is null and ((v_staff.joining_date is not null and p_date<v_staff.joining_date) or (v_staff.employment_end_date is not null and p_date>v_staff.employment_end_date)) then raise exception 'Date is outside the employment period';end if;
 select coalesce(jsonb_agg(to_jsonb(h)),'[]'::jsonb) into v_history from (
  select reason,reviewed_at,correction_type,before_record,after_record from public.attendance_corrections where staff_id=p_staff_id and attendance_date=p_date order by reviewed_at desc limit 5
 ) h;
 return jsonb_build_object('record',case when v_att.id is null then null else to_jsonb(v_att) end,
  'shift_start',coalesce(v_att.shift_start,private.resolve_staff_shift(p_staff_id,p_date)),
  'can_edit_status',coalesce(v_actor.access_class,'STAFF')='ADMIN','history',v_history);
end $function$;

CREATE OR REPLACE FUNCTION public.get_employee_document_metadata(p_staff_id integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_result jsonb;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_staff(p_staff_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 select * into v_actor from public.users where auth_user_id=auth.uid() and active=true;if not found or coalesce(v_actor.access_class,'STAFF')<>'ADMIN' then raise exception 'Admin access required';end if;
 select jsonb_build_object('onboarding_status',coalesce(ep.onboarding_status,'invited'),'identity_type',ep.identity_type,'identity_document_on_file',ep.identity_document_path is not null,'profile_photo_on_file',ep.profile_photo_path is not null,'onboarding_completed_at',ep.onboarding_completed_at) into v_result from public.staff s left join public.users u on u.staff_id=s.id left join public.employee_profiles ep on ep.user_id=u.id where s.id=p_staff_id limit 1;
 return coalesce(v_result,jsonb_build_object('onboarding_status','invited','identity_document_on_file',false,'profile_photo_on_file',false));
end $function$;

CREATE OR REPLACE FUNCTION public.get_employee_profile_data(p_staff_id integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_target public.users;v_result jsonb;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_staff(p_staff_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 select * into v_actor from public.users where auth_user_id=auth.uid() and active=true and deleted_at is null;
 if v_actor.id is null then raise exception 'Authenticated user required' using errcode='42501';end if;
 if v_actor.access_class<>'ADMIN' and coalesce(p_staff_id,v_actor.staff_id) is distinct from v_actor.staff_id then
  raise exception 'You can only view your own onboarding details' using errcode='42501';end if;
 select * into v_target from public.users where staff_id=coalesce(p_staff_id,v_actor.staff_id) order by active desc,id limit 1;
 if v_target.id is null then raise exception 'Employee account not found';end if;
 select jsonb_build_object('staff_id',s.id,'user_id',v_target.id,'name',s.name,'outlet_name',o.name,'role',v_target.role,
  'joining_date',s.joining_date,'employment_end_date',s.employment_end_date,'employment_status',s.employment_status,
  'deleted_at',v_target.deleted_at,'onboarding_status',coalesce(ep.onboarding_status,'invited'),
  'full_legal_name',ep.full_legal_name,'date_of_birth',ep.date_of_birth,'father_name',ep.father_name,'nationality',ep.nationality,
  'mobile_phone',ep.mobile_phone,'home_address',ep.home_address,'emergency_contact_name',ep.emergency_contact_name,
  'emergency_contact_relation',ep.emergency_contact_relation,'emergency_contact_phone',ep.emergency_contact_phone,
  'identity_type',ep.identity_type,'identity_number',ep.identity_number,'identity_document_path',ep.identity_document_path,
  'profile_photo_path',ep.profile_photo_path,'onboarding_started_at',ep.onboarding_started_at,'onboarding_completed_at',ep.onboarding_completed_at,
  'details_confirmed_at',ep.details_confirmed_at) into v_result
 from public.staff s left join public.outlets o on o.id=s.outlet_id left join public.employee_profiles ep on ep.user_id=v_target.id
 where s.id=v_target.staff_id;
 return v_result;
end $function$;

CREATE OR REPLACE FUNCTION public.get_expected_cash(p_summary_id character varying)
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_outlet integer;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_summary(p_summary_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 select outlet_id into v_outlet from public.daily_summaries where id=p_summary_id;
 if not private.can_use_summary(v_outlet) then raise exception 'Summary access denied' using errcode='42501';end if;
 return private.expected_cash(p_summary_id);
end $function$;

CREATE OR REPLACE FUNCTION public.get_leave_requests(p_outlet_id integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_admin boolean;v_result jsonb;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_allows(coalesce(p_outlet_id,private.actor_outlet()))),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 select * into v_actor from public.users where auth_user_id=auth.uid() and active=true;if not found then raise exception 'Authenticated CafeTracker user required';end if;
 v_admin:=coalesce(v_actor.access_class,'STAFF')='ADMIN';
 if v_admin or v_actor.role in('Manager','Ops Manager') then
   if not v_admin and p_outlet_id is distinct from v_actor.outlet_id then raise exception 'You cannot view another outlet requests';end if;
   select coalesce(jsonb_agg(to_jsonb(x) order by x.requested_at desc),'[]'::jsonb) into v_result from (select l.id,l.staff_id,s.name staff_name,l.outlet_id,l.leave_type,l.start_date,l.end_date,l.reason,l.status,l.requested_at,l.review_note from public.leave_requests l join public.staff s on s.id=l.staff_id where l.outlet_id=coalesce(p_outlet_id,v_actor.outlet_id)) x;
 else
   select coalesce(jsonb_agg(to_jsonb(x) order by x.requested_at desc),'[]'::jsonb) into v_result from (select l.id,l.staff_id,s.name staff_name,l.outlet_id,l.leave_type,l.start_date,l.end_date,l.reason,l.status,l.requested_at,l.review_note from public.leave_requests l join public.staff s on s.id=l.staff_id where l.staff_id=v_actor.staff_id) x;
 end if;return v_result;
end $function$;

CREATE OR REPLACE FUNCTION public.get_salary_estimate(p_staff_id integer, p_start date, p_end date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_target public.staff;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_staff_history(p_staff_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 select * into v_actor from public.users where auth_user_id=auth.uid() and active=true;
 if not found then raise exception 'Authenticated CafeTracker user required';end if;
 select * into v_target from public.staff where id=p_staff_id;if not found then raise exception 'Staff not found';end if;
 if coalesce(v_actor.access_class,'STAFF')<>'ADMIN' and coalesce(v_actor.staff_id,0)<>p_staff_id then raise exception 'You can only view your own salary';end if;
 return public.get_salary_estimate_internal(p_staff_id,p_start,p_end);
end $function$;

CREATE OR REPLACE FUNCTION public.get_salary_estimate_v2(p_staff_id integer, p_start date, p_end date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_est jsonb;v_due numeric;v_balance numeric;v_take numeric;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_staff_history(p_staff_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 v_est:=public.get_salary_estimate(p_staff_id,p_start,p_end);
 select coalesce(sum(due),0),coalesce(sum(balance),0) into v_due,v_balance from private.advance_due(p_staff_id,p_start,p_end);
 v_take:=least(v_due,greatest(0,(v_est->>'estimated_net')::numeric));
 return v_est||jsonb_build_object('advance_installment_due',v_due,'advance_installment_deduction',v_take,
  'advance_balance_before_payroll',v_balance,'estimated_net',round((v_est->>'estimated_net')::numeric-v_take,0));
end $function$;

CREATE OR REPLACE FUNCTION public.get_salary_record(p_staff_id integer, p_period_start date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_row public.salary_records;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_staff_history(p_staff_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 select * into v_actor from public.users where auth_user_id=auth.uid() and active=true;
 if not found then raise exception 'Authenticated CafeTracker user required';end if;
 if coalesce(v_actor.access_class,'STAFF')<>'ADMIN' and coalesce(v_actor.staff_id,0)<>p_staff_id then raise exception 'You can only view your own salary';end if;
 select * into v_row from public.salary_records where staff_id=p_staff_id and period_start=p_period_start order by created_at desc limit 1;
 if not found then return null;end if;
 return to_jsonb(v_row);
end $function$;

CREATE OR REPLACE FUNCTION public.get_salary_transfer_payments(p_staff_id integer, p_start date, p_end date, p_after_id bigint DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_rows jsonb;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_staff_history(p_staff_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 select * into v_actor from public.users where auth_user_id=auth.uid() and active=true;
 if not found or (coalesce(v_actor.access_class,'STAFF')<>'ADMIN' and coalesce(v_actor.staff_id,0)<>p_staff_id) then
   raise exception 'You can only view your own salary' using errcode='42501';end if;
 if p_start is null or p_end is null or p_end<p_start or p_end-p_start>366 then raise exception 'Invalid salary period';end if;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.id),'[]'::jsonb) into v_rows from(
  select ep.id,ep.category,ep.basis_qty,ep.basis_unit,ep.rate,ep.amount,ep.status,ep.salary_record_id,
    jsonb_build_object('extra_time_requests',jsonb_build_object('request_group',r.request_group,'requested_at',r.requested_at)) extra_time_dispatches
  from public.extra_time_payments ep join public.users u on u.id=ep.staff_user_id
  join public.extra_time_dispatches d on d.id=ep.dispatch_id join public.extra_time_requests r on r.id=d.request_id
  where u.staff_id=p_staff_id and ep.status in('READY','PAID') and ep.id>coalesce(p_after_id,0)
    and (r.requested_at at time zone 'Asia/Kolkata')::date between p_start and p_end
  order by ep.id limit 300
 ) x;
 return v_rows;
end $function$;

CREATE OR REPLACE FUNCTION public.get_staff_avatar_data(p_staff_ids integer[] DEFAULT NULL::integer[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_result jsonb;
begin
  select * into v_actor from public.users where auth_user_id=auth.uid() and active=true;
  if not found then raise exception 'Authenticated CafeTracker user required';end if;
  select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) into v_result from (
    select s.id staff_id,s.name,u.id user_id,ep.profile_photo_path photo_path,
      public.get_effective_business_day(s.outlet_id,now()) business_date,
      exists(select 1 from public.attendance a where a.staff_id=s.id and private.admin_scope_allows(a.outlet_id) and a.punch_time is not null
        and a.attendance_date=public.get_effective_business_day(s.outlet_id,now())
        and a.status not in('Absent','Leave')) checked_in
    from public.staff s
    left join lateral(select id from public.users where staff_id=s.id order by active desc,id limit 1) u on true
    left join public.employee_profiles ep on ep.user_id=u.id
    where private.admin_scope_allows(s.outlet_id) and (p_staff_ids is null or s.id=any(p_staff_ids))
      and (coalesce(v_actor.access_class,'STAFF')='ADMIN' or s.id=v_actor.staff_id
        or (v_actor.role in('Manager','Ops Manager') and s.outlet_id=v_actor.outlet_id))
  ) x;
  return v_result;
end $function$;

CREATE OR REPLACE FUNCTION public.get_staff_shift_settings(p_staff_id integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_date date;v_time time;v_history jsonb;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_staff(p_staff_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 select * into v_actor from public.users where auth_user_id=auth.uid() and active and deleted_at is null;
 if v_actor.id is null or (v_actor.access_class<>'ADMIN' and v_actor.staff_id is distinct from p_staff_id) then raise exception 'Shift access denied' using errcode='42501';end if;
 select public.get_effective_business_day(outlet_id,now()) into v_date from public.staff where id=p_staff_id;
 if v_date is null then raise exception 'Employee not found';end if;
 v_time:=private.resolve_staff_shift(p_staff_id,v_date);
 select coalesce(jsonb_agg(jsonb_build_object('effective_from',effective_from,'start_time',start_time) order by effective_from desc),'[]'::jsonb) into v_history from public.staff_shift_settings where staff_id=p_staff_id;
 return jsonb_build_object('business_date',v_date,'effective_start',v_time,'history',v_history);
end $function$;

CREATE OR REPLACE FUNCTION public.get_staff_status_history(p_staff_id integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_result jsonb;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_staff(p_staff_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 select * into v_actor from public.users where auth_user_id=auth.uid() and active=true;if not found or coalesce(v_actor.access_class,'STAFF')<>'ADMIN' then raise exception 'Admin access required';end if;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.effective_from desc,x.changed_at desc),'[]'::jsonb) into v_result from (select status,effective_from,note,changed_at from public.staff_status_history where staff_id=p_staff_id) x;return v_result;
end $function$;

CREATE OR REPLACE FUNCTION public.get_stock_purchase_quantities(p_outlet_id integer, p_business_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_rows jsonb;
begin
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

CREATE OR REPLACE FUNCTION public.get_summary_advances(p_outlet_id integer, p_business_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_result jsonb;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_allows(p_outlet_id::integer)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 if not private.can_use_summary(p_outlet_id) then raise exception 'Summary access denied' using errcode='42501';end if;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.status,x.id),'[]'::jsonb) into v_result from
  (select id,staff_id,amount,mode,status,business_date from public.staff_advance_requests
   where outlet_id=p_outlet_id and (status='APPROVED' or (status='PAID' and business_date=p_business_date))) x;
 return v_result;
end $function$;

CREATE OR REPLACE FUNCTION public.owner_add_staff(p_name text, p_outlet_id integer, p_role text, p_basic_salary numeric, p_joining_date date, p_permissions jsonb DEFAULT '{"stock": true, "salary": false, "summary": true, "purchase": true, "attendance": true}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare actor uuid; new_staff_id integer; new_user_id uuid;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_allows(p_outlet_id::integer)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 perform private.validate_module_permissions(p_permissions);
 if p_role is null or p_role not in('Staff','Manager','Ops Manager') then raise exception 'Choose a valid staff role';end if;
 actor:=auth.uid();
 if actor is null or not exists(select 1 from public.users u where u.auth_user_id=actor and u.role='Owner' and u.active=true) then raise exception 'Owner access required.'; end if;
 if nullif(trim(p_name),'') is null then raise exception 'Staff name is required.'; end if;
 if p_outlet_id is null or not exists(select 1 from public.outlets where id=p_outlet_id) then raise exception 'Valid outlet is required.'; end if;
 if p_basic_salary is null or p_basic_salary <= 0 then raise exception 'Agreed salary must be greater than zero.'; end if;
 if p_joining_date is null then raise exception 'Joining date is required.'; end if;
 insert into public.staff(name,outlet_id,basic_salary,joining_date,active) values(trim(p_name),p_outlet_id,p_basic_salary,p_joining_date,true) returning id into new_staff_id;
 insert into public.users(name,pin_hash,role,outlet_id,can_switch_outlet,active,permissions,staff_id,pin_setup_hash,pin_setup_expires_at)
 values(trim(p_name),null,coalesce(nullif(trim(p_role),''),'Staff'),p_outlet_id,false,true,coalesce(p_permissions,'{}'::jsonb),new_staff_id,null,null)
 returning id into new_user_id;
 return jsonb_build_object('staff_id',new_staff_id,'user_id',new_user_id);
end $function$;

CREATE OR REPLACE FUNCTION public.owner_save_staff_profile(p_staff_id integer, p_expected jsonb, p_changes jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_staff public.staff;v_user public.users;v_snapshot jsonb;v_status text;v_result jsonb;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_staff(p_staff_id) and private.admin_scope_allows((p_changes->>'outlet_id')::integer)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 if not private.is_admin() then raise exception 'Owner access required' using errcode='42501';end if;
 select * into v_staff from public.staff where id=p_staff_id for update;
 select * into v_user from public.users where staff_id=p_staff_id for update;
 if v_staff.id is null or v_user.id is null then raise exception 'Staff profile not found';end if;
 v_snapshot:=jsonb_build_object('name',v_staff.name,'outlet_id',v_staff.outlet_id,'basic_salary',v_staff.basic_salary,
  'joining_date',v_staff.joining_date,'notes',v_staff.notes,'role',v_user.role,'permissions',coalesce(v_user.permissions,'{}'::jsonb),
  'employment_status',v_staff.employment_status,'status_effective_from',v_staff.status_effective_from,'status_note',v_staff.status_note);
 if p_expected is distinct from v_snapshot then raise exception 'This profile changed since you opened it. Reopen it before saving';end if;
 v_status:=upper(p_changes->>'employment_status');
 if v_status is null or v_status not in('ACTIVE','VACATION','LEAVE','INACTIVE','LEFT') then raise exception 'Choose a valid employment status';end if;
 v_result:=public.owner_update_staff(p_staff_id,p_changes->>'name',(p_changes->>'outlet_id')::integer,p_changes->>'role',
   (p_changes->>'basic_salary')::numeric,nullif(trim(p_changes->>'joining_date'),'')::date,v_status not in('INACTIVE','LEFT'),p_changes->'permissions',p_changes->>'notes');
 if v_status is distinct from v_staff.employment_status or nullif(trim(p_changes->>'status_effective_from'),'')::date is distinct from v_staff.status_effective_from
   or nullif(trim(coalesce(p_changes->>'status_note','')),'') is distinct from v_staff.status_note then
   perform public.owner_set_staff_status(p_staff_id,v_status,nullif(trim(p_changes->>'status_effective_from'),'')::date,p_changes->>'status_note');end if;
 return v_result;
end $function$;

CREATE OR REPLACE FUNCTION public.owner_set_staff_status(p_staff_id integer, p_status text, p_effective_from date DEFAULT CURRENT_DATE, p_note text DEFAULT NULL::text)
 RETURNS staff
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_staff public.staff;v_status text:=upper(trim(p_status));v_date date:=coalesce(p_effective_from,current_date);
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_staff(p_staff_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 select * into v_actor from public.users where auth_user_id=auth.uid() and active=true;if not found or coalesce(v_actor.access_class,'STAFF')<>'ADMIN' then raise exception 'Admin access required';end if;
 if v_status not in('ACTIVE','VACATION','LEAVE','INACTIVE','LEFT') then raise exception 'Invalid staff status';end if;
 update public.staff set employment_status=v_status,status_effective_from=v_date,status_note=nullif(trim(coalesce(p_note,'')),''),active=(v_status not in('INACTIVE','LEFT')),employment_end_date=case when v_status='LEFT' then v_date when v_status='ACTIVE' then null else employment_end_date end where id=p_staff_id returning * into v_staff;if not found then raise exception 'Staff not found';end if;
 insert into public.staff_status_history(staff_id,status,effective_from,note,changed_by) values(p_staff_id,v_status,v_date,nullif(trim(coalesce(p_note,'')),''),v_actor.id);
 update public.users set active=(v_status not in('INACTIVE','LEFT')),deactivated_at=case when v_status in('INACTIVE','LEFT') then now() else null end where staff_id=p_staff_id;return v_staff;
end $function$;

CREATE OR REPLACE FUNCTION public.pay_staff_advance(p_id uuid, p_mode text)
 RETURNS staff_advance_requests
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_row public.staff_advance_requests;v_day date;v_summary public.daily_summaries;
begin
  if private.admin_scope_restricted() and not coalesce((exists(select 1 from public.staff_advance_requests a where a.id=p_id and private.admin_scope_allows(a.outlet_id))),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
  select * into v_actor from public.users where auth_user_id=auth.uid() and active=true;
  if not found then raise exception 'Authenticated user required';end if;
  select * into v_row from public.staff_advance_requests where id=p_id for update;
  if not found or v_row.status<>'APPROVED' then raise exception 'Advance must be approved and unpaid';end if;
  if coalesce(v_actor.access_class,'')<>'ADMIN' and (v_actor.role not in ('Manager','Ops Manager') or v_actor.outlet_id<>v_row.outlet_id)
    then raise exception 'Manager or owner of this café required';end if;
  if v_actor.staff_id=v_row.staff_id then raise exception 'You cannot record your own payout';end if;
  if p_mode not in ('Cash','UPI') or p_mode is null then raise exception 'Choose Cash or UPI';end if;
  v_day:=public.get_effective_business_day(v_row.outlet_id,now());
  select * into v_summary from public.daily_summaries where outlet_id=v_row.outlet_id and business_date=v_day for update;
  if found and v_summary.is_closed then raise exception 'Daily Summary is closed; reopen it before paying';end if;
  update public.staff_advance_requests set status='PAID',paid_by=v_actor.id,paid_at=now(),mode=p_mode,
    business_date=v_day,first_period=(select private.salary_period_containing(v_day,s.joining_date) from public.staff s where s.id=v_row.staff_id),repayment_anchor_date=(select coalesce(s.joining_date,date_trunc('month',v_day)::date) from public.staff s where s.id=v_row.staff_id) where id=p_id returning * into v_row;
  if v_summary.id is not null then
    update public.daily_summaries set expected_cash=private.expected_cash(v_summary.id),
      short_excess=physical_cash-private.expected_cash(v_summary.id) where id=v_summary.id;
  end if;
  return v_row;
end $function$;

CREATE OR REPLACE FUNCTION public.receive_transfer(p_outlet_id integer, p_lines jsonb, p_note text DEFAULT NULL::text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor_id uuid; v_actor_outlet integer; v_actor_access text;
  v_request public.extra_time_requests; v_dispatch public.extra_time_dispatches;
  v_line jsonb; v_qty numeric; v_count integer:=0;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_allows(p_outlet_id::integer)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 perform private.require_module_access('extra-time');
  select id,outlet_id,access_class into v_actor_id,v_actor_outlet,v_actor_access
    from public.users where auth_user_id=auth.uid() and active=true;
  if not found or (coalesce(v_actor_access,'STAFF')<>'ADMIN' and v_actor_outlet<>p_outlet_id)
    then raise exception 'Not authorized for this café'; end if;
  if jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)=0 then raise exception 'No items to receive'; end if;
  if (select count(*) from jsonb_array_elements(p_lines) x) <>
     (select count(distinct (x->>'request_id')::bigint) from jsonb_array_elements(p_lines) x)
    then raise exception 'Duplicate request line'; end if;
  for v_line in select * from jsonb_array_elements(p_lines) loop
    select * into v_request from public.extra_time_requests
      where id=(v_line->>'request_id')::bigint and request_outlet_id=p_outlet_id
      and status='DISPATCHED' for update;
    if not found then raise exception 'Request is missing or already received'; end if;
    select * into v_dispatch from public.extra_time_dispatches where request_id=v_request.id for update;
    if not found then raise exception 'Dispatch record is missing'; end if;
    v_qty:=(v_line->>'qty')::numeric;
    if v_qty is null or v_qty<0 then raise exception 'Received quantity must be zero or greater'; end if;
    if v_qty<>v_dispatch.dispatched_qty and nullif(trim(p_note),'') is null
      then raise exception 'Explain any difference from the dispatched quantity'; end if;
    update public.extra_time_dispatches set received_qty=v_qty,received_by=v_actor_id,
      received_at=now(),receipt_note=nullif(trim(p_note),'') where id=v_dispatch.id;
    update public.extra_time_requests set status='RECEIVED',received_at=now() where id=v_request.id;
    v_count:=v_count+1;
  end loop;
  return v_count;
end $function$;

CREATE OR REPLACE FUNCTION public.owner_update_staff(p_staff_id integer, p_name text, p_outlet_id integer, p_role text, p_basic_salary numeric, p_joining_date date, p_active boolean, p_permissions jsonb, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$ declare actor uuid; uid uuid; begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_staff(p_staff_id) and private.admin_scope_allows(p_outlet_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 perform private.validate_module_permissions(p_permissions);
 if p_role is null or p_role not in('Staff','Manager','Ops Manager') then raise exception 'Choose a valid staff role';end if; actor:=auth.uid(); if actor is null or not exists(select 1 from public.users u where u.auth_user_id=actor and u.role='Owner' and u.active=true) then raise exception 'Owner access required.'; end if; if nullif(trim(p_name),'') is null or p_basic_salary is null or p_basic_salary<=0 or p_joining_date is null then raise exception 'Name, salary and joining date are required.'; end if; select u.id into uid from public.users u where u.staff_id=p_staff_id; if uid is null then raise exception 'User profile not found.'; end if; update public.staff set name=trim(p_name),outlet_id=p_outlet_id,basic_salary=p_basic_salary,joining_date=p_joining_date,active=p_active,notes=nullif(trim(coalesce(p_notes,'')),'') where id=p_staff_id; update public.users set name=trim(p_name),outlet_id=p_outlet_id,role=coalesce(nullif(trim(p_role),''),'Staff'),active=p_active,permissions=coalesce(p_permissions,'{}'::jsonb),deactivated_at=case when p_active then null else coalesce(deactivated_at,now()) end where id=uid; return jsonb_build_object('staff_id',p_staff_id,'user_id',uid,'active',p_active); end $function$;

CREATE OR REPLACE FUNCTION public.reopen_daily_summary(p_summary_id character varying, p_user_id uuid)
 RETURNS daily_summaries
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_summary public.daily_summaries;v_actor public.users;v_deadline timestamptz;v_admin boolean;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_summary(p_summary_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 perform private.require_module_access('summary');
 select * into v_actor from public.users where id=p_user_id and active=true and auth_user_id=auth.uid();
 v_admin:=coalesce(v_actor.access_class,'STAFF')='ADMIN';
 if not found or (not v_admin and not private.has_module_access('summary')) then raise exception 'Manager or Admin access required';end if;
 select * into v_summary from public.daily_summaries where id=p_summary_id;if not found then raise exception 'Daily summary not found: %',p_summary_id;end if;
 if not v_summary.is_closed then return v_summary;end if;
 if not v_admin then
  if v_actor.outlet_id<>v_summary.outlet_id then raise exception 'You cannot reopen another outlet summary';end if;
  v_deadline:=public.get_daily_summary_reopen_deadline(p_summary_id);
  if now()>=v_deadline then raise exception 'Manager reopen window has closed. Admin access required.';end if;
 end if;
 update public.daily_summaries set is_closed=false,summary_status='OPEN',closed_by=null,closed_at=null where id=p_summary_id returning * into v_summary;
 update public.business_days set summary_status='OPEN' where outlet_id=v_summary.outlet_id and business_date=v_summary.business_date;
 insert into public.daily_summary_audit(summary_id,outlet_id,business_date,action,actor_user_id,actor_name,actor_role) values(v_summary.id,v_summary.outlet_id,v_summary.business_date,'REOPENED',v_actor.id,v_actor.name,case when v_admin then 'Admin' else v_actor.role end);
 return v_summary;
end $function$;

CREATE OR REPLACE FUNCTION public.review_leave_request(p_request_id bigint, p_status character varying, p_review_note text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_req public.leave_requests;v_admin boolean;
begin
  if private.admin_scope_restricted() and not coalesce((exists(select 1 from public.leave_requests l where l.id=p_request_id and private.admin_scope_allows(l.outlet_id))),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 select * into v_actor from public.users where auth_user_id=auth.uid() and active=true;if not found then raise exception 'Authenticated CafeTracker user required';end if;
 v_admin:=coalesce(v_actor.access_class,'STAFF')='ADMIN';if not v_admin and v_actor.role not in('Manager','Ops Manager') then raise exception 'Manager or Admin access required';end if;
 select * into v_req from public.leave_requests where id=p_request_id for update;if not found then raise exception 'Leave request not found';end if;
 if not v_admin and v_actor.outlet_id<>v_req.outlet_id then raise exception 'You cannot review another outlet request';end if;
 if v_req.status<>'PENDING' then raise exception 'This request has already been reviewed';end if;
 perform 1 from public.staff where id=v_req.staff_id for update;
 if upper(p_status)='APPROVED' and exists(select 1 from public.leave_requests l
   where l.staff_id=v_req.staff_id and l.id<>v_req.id and l.status='APPROVED'
   and daterange(l.start_date,l.end_date,'[]') && daterange(v_req.start_date,v_req.end_date,'[]')) then
   raise exception 'Another approved leave request already covers these dates';
 end if;
 if upper(p_status) not in('APPROVED','REJECTED') then raise exception 'Status must be APPROVED or REJECTED';end if;
 update public.leave_requests set status=upper(p_status),reviewed_by=v_actor.id,reviewed_at=now(),review_note=nullif(trim(p_review_note),'') where id=p_request_id;return true;
end $function$;

CREATE OR REPLACE FUNCTION public.save_attendance_correction(p_staff_id integer, p_date date, p_shift_start time without time zone, p_punch_time time without time zone, p_status text, p_reason text, p_expected jsonb)
 RETURNS attendance
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_staff public.staff;v_old public.attendance;v_new public.attendance;v_context jsonb;v_outlet public.outlets;v_late integer;v_half boolean;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_staff(p_staff_id) and not exists(select 1 from public.attendance a where a.staff_id=p_staff_id and a.attendance_date=p_date and not private.admin_scope_allows(a.outlet_id))),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 select * into v_actor from public.users where auth_user_id=auth.uid() and active and deleted_at is null;
 if v_actor.id is null or (coalesce(v_actor.access_class,'STAFF')<>'ADMIN' and v_actor.role not in('Manager','Ops Manager')) then raise exception 'Manager or admin access required' using errcode='42501';end if;
 if length(trim(coalesce(p_reason,'')))<3 then raise exception 'Correction reason is required';end if;
 if p_shift_start is null then raise exception 'Shift start is required';end if;
 if p_status is null or p_status not in('Present','HalfDay','Absent','Leave') then raise exception 'Choose a valid attendance status';end if;
 if p_status in('Present','HalfDay') and p_punch_time is null then raise exception 'Arrival time is required';end if;
 if p_status in('Absent','Leave') and p_punch_time is not null then raise exception 'Absent or leave records cannot have an arrival time';end if;
 select * into v_staff from public.staff where id=p_staff_id for update;
 if v_staff.id is null then raise exception 'Staff not found';end if;
 select * into v_old from public.attendance where staff_id=p_staff_id and attendance_date=p_date for update;
 v_context:=public.get_attendance_correction_context(p_staff_id,p_date);
 if coalesce(p_expected,'null'::jsonb) is distinct from coalesce(v_context->'record','null'::jsonb) then raise exception 'Attendance changed since you opened it. Reopen the correction and try again.' using errcode='40001';end if;
 if coalesce(v_actor.access_class,'STAFF')<>'ADMIN' and (p_status<>'Present' or p_shift_start is distinct from v_old.shift_start) then raise exception 'Only an admin can change the shift or attendance status' using errcode='42501';end if;
 select * into v_outlet from public.outlets where id=coalesce(v_old.outlet_id,v_staff.outlet_id);
 v_late:=case when p_punch_time is null then 0 else greatest(0,floor(extract(epoch from(p_punch_time-p_shift_start))/60)::integer) end;
 if v_late<=coalesce(v_outlet.attendance_grace_minutes,15) then v_late:=0;end if;
 v_half:=p_status='HalfDay' or (p_status='Present' and v_late>=coalesce(v_outlet.half_day_late_minutes,240));
 if v_old.id is null then
  insert into public.attendance(staff_id,outlet_id,attendance_date,shift_start,punch_time,late_mins,half_day,status,manual_entry,manual_half_day,shift_override)
  values(p_staff_id,v_outlet.id,p_date,p_shift_start,p_punch_time,v_late,v_half,case when v_half then 'HalfDay' else p_status end,true,p_status='HalfDay',p_shift_start is distinct from private.resolve_staff_shift(p_staff_id,p_date)) returning * into v_new;
 else
  update public.attendance set shift_start=p_shift_start,punch_time=p_punch_time,late_mins=v_late,half_day=v_half,
   status=case when v_half then 'HalfDay' else p_status end,
   manual_entry=manual_entry or (coalesce(v_actor.access_class,'STAFF')='ADMIN' and p_punch_time is not null and not exists(select 1 from storage.objects where bucket_id='attendance-photos' and name=v_old.photo_url)),
   manual_half_day=p_status='HalfDay',shift_override=case when coalesce(v_actor.access_class,'STAFF')='ADMIN' then p_shift_start is distinct from private.resolve_staff_shift(p_staff_id,p_date) else shift_override end
  where id=v_old.id returning * into v_new;
 end if;
 insert into public.attendance_corrections(attendance_id,staff_id,outlet_id,attendance_date,requested_punch_time,reason,status,requested_by,reviewed_by,reviewed_at,review_note,original_punch_time,original_photo_url,before_record,after_record,correction_type)
 values(v_new.id,p_staff_id,v_outlet.id,p_date,(p_date+p_punch_time) at time zone coalesce(v_outlet.timezone,'Asia/Kolkata'),trim(p_reason),'APPROVED',v_actor.id,v_actor.id,now(),
  'Direct attendance correction',v_old.punch_time,v_old.photo_url,case when v_old.id is null then null else to_jsonb(v_old) end,to_jsonb(v_new),case when v_old.id is null then 'MANUAL_ENTRY' else 'MANUAL_CORRECTION' end);
 return v_new;
end $function$;

CREATE OR REPLACE FUNCTION public.save_daily_summary(p_summary_id character varying, p_outlet_id integer, p_business_date date, p_user_id uuid, p_user_name character varying, p_role character varying, p_cash_sale numeric DEFAULT 0, p_upi_sale numeric DEFAULT 0, p_swiggy_gross numeric DEFAULT 0, p_swiggy_payout numeric DEFAULT 0, p_zomato_gross numeric DEFAULT 0, p_zomato_payout numeric DEFAULT 0, p_own_digital numeric DEFAULT 0, p_discount numeric DEFAULT 0, p_opening_cash_system numeric DEFAULT 0, p_opening_cash_actual numeric DEFAULT 0, p_physical_cash numeric DEFAULT 0, p_expenses jsonb DEFAULT '[]'::jsonb, p_vendor_payouts jsonb DEFAULT '[]'::jsonb, p_staff_payouts jsonb DEFAULT '[]'::jsonb)
 RETURNS daily_summaries
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_summary public.daily_summaries;v_net numeric;v_expected numeric;v_actor public.users;v_admin boolean;v_old_advances jsonb;v_new_advances jsonb;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_allows(p_outlet_id::integer)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 perform private.require_module_access('summary');
 select * into v_actor from public.users where id=p_user_id and active=true and auth_user_id=auth.uid();
 if not found then raise exception 'Authenticated CafeTracker user required';end if;
 v_admin:=coalesce(v_actor.access_class,'STAFF')='ADMIN';
 if not v_admin and not private.has_module_access('summary') then raise exception 'Manager or Admin access required';end if;
 if not v_admin and v_actor.outlet_id<>p_outlet_id then raise exception 'You cannot save another outlet summary';end if;
 if not exists(select 1 from public.outlets where id=p_outlet_id) then raise exception 'Outlet not found';end if;
 if exists(select 1 from public.daily_summaries where id=p_summary_id and is_closed=true) then raise exception 'Daily summary is already closed';end if;
 if exists(select 1 from public.daily_summaries where id=p_summary_id and (outlet_id<>p_outlet_id or business_date<>p_business_date)) then raise exception 'Summary identity does not match outlet and business date';end if;

 if jsonb_typeof(coalesce(p_staff_payouts,'[]'::jsonb))<>'array' then raise exception 'Staff payouts must be a list';end if;
 if exists(select 1 from jsonb_to_recordset(coalesce(p_staff_payouts,'[]'::jsonb)) x(staff_id integer,payout_type varchar,amount numeric,mode varchar)
   where x.amount is null or x.amount<=0 or coalesce(x.mode,'Cash') not in('Cash','UPI')
     or x.payout_type is null or x.payout_type not in('Salary','Reimbursement','Other','Advance')
     or not exists(select 1 from public.staff s where s.id=x.staff_id and s.outlet_id=p_outlet_id)) then
   raise exception 'Choose valid staff, payout type, amount and mode';end if;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.staff_id,x.amount,x.mode),'[]'::jsonb) into v_old_advances from
   (select staff_id,amount,mode from public.summary_staff_payouts where summary_id=p_summary_id and payout_type='Advance') x;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.staff_id,x.amount,x.mode),'[]'::jsonb) into v_new_advances from
   (select staff_id,amount,coalesce(mode,'Cash') mode from jsonb_to_recordset(coalesce(p_staff_payouts,'[]'::jsonb))
     x(staff_id integer,payout_type varchar,amount numeric,mode varchar) where payout_type='Advance') x;
 if v_new_advances is distinct from v_old_advances then
   raise exception 'Advances must use the approved advance payout workflow; legacy advance rows cannot be changed here';end if;
 insert into public.daily_summaries(id,outlet_id,business_date,saved_by,saved_by_name,role,cash_sale,upi_sale,swiggy_gross,swiggy_payout,zomato_gross,zomato_payout,own_digital,discount,net_sale,opening_cash_system,opening_cash_actual,physical_cash,expected_cash,short_excess,summary_status,is_closed)
 values(p_summary_id,p_outlet_id,p_business_date,v_actor.id,v_actor.name,case when v_admin then 'Admin' else v_actor.role end,coalesce(p_cash_sale,0),coalesce(p_upi_sale,0),coalesce(p_swiggy_gross,0),coalesce(p_swiggy_payout,0),coalesce(p_zomato_gross,0),coalesce(p_zomato_payout,0),coalesce(p_own_digital,0),coalesce(p_discount,0),0,coalesce(p_opening_cash_system,0),coalesce(p_opening_cash_actual,0),coalesce(p_physical_cash,0),0,0,'OPEN',false)
 on conflict(id) do update set saved_by=excluded.saved_by,saved_by_name=excluded.saved_by_name,role=excluded.role,cash_sale=excluded.cash_sale,upi_sale=excluded.upi_sale,swiggy_gross=excluded.swiggy_gross,swiggy_payout=excluded.swiggy_payout,zomato_gross=excluded.zomato_gross,zomato_payout=excluded.zomato_payout,own_digital=excluded.own_digital,discount=excluded.discount,opening_cash_system=excluded.opening_cash_system,opening_cash_actual=excluded.opening_cash_actual,physical_cash=excluded.physical_cash,summary_status='OPEN',is_closed=false;
 delete from public.summary_expenses where summary_id=p_summary_id;delete from public.summary_vendor_payouts where summary_id=p_summary_id;delete from public.summary_staff_payouts where summary_id=p_summary_id;
 insert into public.summary_expenses(summary_id,category,amount,mode) select p_summary_id,x.category,x.amount,coalesce(x.mode,'Cash') from jsonb_to_recordset(coalesce(p_expenses,'[]'::jsonb)) x(category varchar,amount numeric,mode varchar);
 insert into public.summary_vendor_payouts(summary_id,vendor_name,amount,mode) select p_summary_id,x.vendor_name,x.amount,coalesce(x.mode,'Cash') from jsonb_to_recordset(coalesce(p_vendor_payouts,'[]'::jsonb)) x(vendor_name varchar,amount numeric,mode varchar);
 insert into public.summary_staff_payouts(summary_id,staff_id,staff_name,payout_type,amount,mode)
 select p_summary_id,x.staff_id,s.name,x.payout_type,x.amount,coalesce(x.mode,'Cash')
 from jsonb_to_recordset(coalesce(p_staff_payouts,'[]'::jsonb)) x(staff_id integer,staff_name varchar,payout_type varchar,amount numeric,mode varchar)
 join public.staff s on s.id=x.staff_id and s.outlet_id=p_outlet_id;
 v_net:=coalesce(p_cash_sale,0)+coalesce(p_upi_sale,0)+coalesce(p_swiggy_payout,0)+coalesce(p_zomato_payout,0)+coalesce(p_own_digital,0)-coalesce(p_discount,0);
 v_expected:=private.expected_cash(p_summary_id);
 update public.daily_summaries set net_sale=v_net,expected_cash=v_expected,short_excess=coalesce(p_physical_cash,0)-v_expected where id=p_summary_id returning * into v_summary;
 insert into public.business_days(outlet_id,business_date,summary_status) values(p_outlet_id,p_business_date,'OPEN') on conflict(outlet_id,business_date) do update set summary_status='OPEN';
 return v_summary;
end $function$;

CREATE OR REPLACE FUNCTION public.save_monthly_stocktake(p_outlet_id bigint, p_business_date date, p_user_id uuid, p_entries jsonb)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_location bigint;v_take bigint;e jsonb;
begin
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

CREATE OR REPLACE FUNCTION public.save_salary_payroll(p_staff_id integer, p_period_start date, p_period_end date, p_pay_date date, p_details jsonb, p_action text, p_user_id uuid, p_payment_method text DEFAULT NULL::text, p_payment_reference text DEFAULT NULL::text)
 RETURNS salary_records
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_actor public.users;
  v_staff public.staff;
  v_row public.salary_records;
  v_replace public.salary_records;
  v_existing public.salary_records;
  v_half_days numeric;
  v_estimate jsonb;
  v_payroll_outlet integer;
  v_replace_id varchar;
  v_old_status text;
  v_new_status text;
  v_period_days integer;
  v_basic numeric;
  v_holiday numeric;
  v_holiday_days numeric;
  v_present numeric;
  v_absent numeric;
  v_absent_deduction numeric;
  v_half_day_deduction numeric;
  v_late_mins integer;
  v_late_hours numeric;
  v_late_penalty numeric;
  v_late_waived boolean;
  v_manual_advance numeric;
  v_scheduled_advance numeric;
  v_ot numeric;
  v_loan_balance numeric;
  v_loan_deduction numeric;
  v_extra_earnings numeric;
  v_extra_deductions numeric;
  v_net_before_advance numeric;
  v_left numeric;
  v_due record;
  v_take numeric;
  v_schedule_posted numeric := 0;
  v_net numeric;
  v_late_final numeric;
  v_id varchar;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_staff_history(p_staff_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
  select * into v_actor from public.users
  where auth_user_id=auth.uid() and active=true and id=p_user_id;
  if not found or coalesce(v_actor.access_class,'')<>'ADMIN' then
    raise exception 'Owner access required';
  end if;
  select * into v_staff from public.staff where id=p_staff_id for update;
  if not found then raise exception 'Staff not found'; end if;
  if p_period_start is null or p_period_end is null or p_period_end<p_period_start then
    raise exception 'Enter a valid pay period';
  end if;
  if p_pay_date is null then raise exception 'Pay date is required'; end if;
  if p_action is null or p_action not in ('SAVE_DRAFT','FINALIZE','MARK_PAID') then raise exception 'Invalid payroll action'; end if;
  if jsonb_typeof(coalesce(p_details,'{}'::jsonb))<>'object' then raise exception 'Payroll details must be an object'; end if;
  if p_payment_method is not null and p_payment_method not in ('Cash','UPI','Bank','Other') then raise exception 'Invalid payment method'; end if;
  if length(coalesce(p_payment_reference,''))>120 then raise exception 'Payment reference is too long'; end if;

  v_period_days:=(p_period_end-p_period_start)+1;
  v_basic:=coalesce((p_details->>'basic_salary')::numeric,0);
  v_holiday:=coalesce((p_details->>'holiday_pay')::numeric,0);
  v_holiday_days:=coalesce((p_details->>'holiday_days')::numeric,0);
  v_present:=coalesce((p_details->>'present_days')::numeric,0);
  v_absent:=coalesce((p_details->>'absent_days')::numeric,0);
  v_absent_deduction:=coalesce((p_details->>'absent_deduction')::numeric,0);
  v_half_days:=coalesce((p_details->>'half_days')::numeric,0);
  v_half_day_deduction:=coalesce((p_details->>'half_day_deduction')::numeric,0);
  v_late_mins:=greatest(0,coalesce((p_details->>'late_mins')::integer,0));
  v_late_hours:=coalesce((p_details->>'late_hours')::numeric,0);
  v_late_penalty:=coalesce((p_details->>'late_penalty')::numeric,0);
  v_late_waived:=coalesce((p_details->>'late_penalty_waived')::boolean,false);
  v_manual_advance:=coalesce((p_details->>'advance_deduction')::numeric,0);
  v_scheduled_advance:=coalesce((p_details->>'advance_installment_deduction')::numeric,0);
  v_ot:=coalesce((p_details->>'ot_credit')::numeric,0);
  v_loan_balance:=coalesce((p_details->>'loan_prev_balance')::numeric,0);
  v_loan_deduction:=coalesce((p_details->>'loan_deduct_this_month')::numeric,0);
  if p_details ? 'extra_earnings' and jsonb_typeof(p_details->'extra_earnings')<>'array' then raise exception 'Extra earnings must be a list'; end if;
  if p_details ? 'extra_deductions' and jsonb_typeof(p_details->'extra_deductions')<>'array' then raise exception 'Extra deductions must be a list'; end if;
  if exists(select 1 from jsonb_array_elements(coalesce(p_details->'extra_earnings','[]'::jsonb)) x
      where coalesce(x->>'label','')='' or coalesce((x->>'amount')::numeric,-1)<0)
     or exists(select 1 from jsonb_array_elements(coalesce(p_details->'extra_deductions','[]'::jsonb)) x
      where coalesce(x->>'label','')='' or coalesce((x->>'amount')::numeric,-1)<0) then
    raise exception 'Each payroll adjustment needs a description and non-negative amount';
  end if;
  select coalesce(sum((x->>'amount')::numeric),0) into v_extra_earnings
    from jsonb_array_elements(coalesce(p_details->'extra_earnings','[]'::jsonb)) x;
  select coalesce(sum((x->>'amount')::numeric),0) into v_extra_deductions
    from jsonb_array_elements(coalesce(p_details->'extra_deductions','[]'::jsonb)) x;
  if v_basic<0 or v_holiday<0 or v_holiday_days<0 or v_present<0 or v_absent<0
     or v_absent_deduction<0 or v_half_day_deduction<0 or v_late_hours<0 or v_late_penalty<0
     or v_manual_advance<0 or v_scheduled_advance<0 or v_ot<0
     or v_loan_balance<0 or v_loan_deduction<0 or v_extra_earnings<0 or v_extra_deductions<0 then
    raise exception 'Payroll amounts cannot be negative';
  end if;
  if v_loan_deduction>v_loan_balance then raise exception 'Loan deduction exceeds the previous balance'; end if;


  if v_half_days<0 or v_half_days>v_present then raise exception 'Half days cannot exceed present days';end if;
  if p_action='FINALIZE' and abs(v_present+v_absent-v_period_days)>0.001 then raise exception 'Present plus absent days must equal period days';end if;
  if not coalesce((p_details->>'absence_deduction_manual')::boolean,false) then
    v_absent_deduction:=case when v_absent<=3 then 0 else round(v_basic-least(v_basic,v_basic/30.0*greatest(0,v_period_days-v_absent)),0) end;
  end if;
  if not coalesce((p_details->>'holiday_days_manual')::boolean,false) then
    v_holiday_days:=case when abs(v_present+v_absent-v_period_days)<=0.001 then greatest(0,3-v_absent) else 0 end;
  end if;
  if not coalesce((p_details->>'holiday_pay_manual')::boolean,false) then v_holiday:=round(v_holiday_days*v_basic/30.0,0);end if;
  if not coalesce((p_details->>'half_day_deduction_manual')::boolean,false) then v_half_day_deduction:=round(v_half_days*v_basic/60.0,0);end if;
  if not coalesce((p_details->>'late_penalty_manual')::boolean,false) then
    if not coalesce((p_details->>'late_hours_manual')::boolean,false) then
      v_estimate:=public.get_salary_estimate(p_staff_id,p_period_start,p_period_end);
      v_late_hours:=coalesce((v_estimate->>'deductible_late_hours')::numeric,0);v_late_mins:=coalesce((v_estimate->>'late_mins')::integer,0);
    end if;
    v_late_penalty:=round(v_late_hours*v_basic/360.0,0);
  end if;
  v_replace_id:=nullif(p_details->>'replace_record_id','');
  if v_replace_id is not null then
    if p_action='MARK_PAID' then raise exception 'Cannot change dates while recording a payment'; end if;
    select * into v_replace from public.salary_records
      where id=v_replace_id and staff_id=p_staff_id for update;
    if not found then raise exception 'Payroll to revise was not found'; end if;
    if v_replace.payroll_status='PAID' or v_replace.payroll_details='{}'::jsonb then
      raise exception 'Paid or legacy payroll cannot be revised';
    end if;
    if v_replace.period_start=p_period_start or
       not (daterange(v_replace.period_start,v_replace.period_end,'[]') && daterange(p_period_start,p_period_end,'[]')) then
      raise exception 'Select the overlapping payroll to revise';
    end if;
    if exists(select 1 from public.staff_advance_deductions where salary_record_id=v_replace.id)
       or exists(select 1 from public.extra_time_payments where salary_record_id=v_replace.id) then
      raise exception 'This payroll has posted advances or transfers; reconcile those before changing its period';
    end if;
    v_old_status:=v_replace.payroll_status;
  else
    select * into v_existing from public.salary_records where staff_id=p_staff_id and period_start=p_period_start for update;
    v_old_status:=v_existing.payroll_status;
    if v_existing.id is not null and v_existing.period_end<>p_period_end and
      (exists(select 1 from public.staff_advance_deductions where salary_record_id=v_existing.id)
       or exists(select 1 from public.extra_time_payments where salary_record_id=v_existing.id)) then
      raise exception 'This payroll has posted advances or transfers; its dates cannot be changed';end if;
  end if;
  if v_old_status='PAID' and p_action<>'MARK_PAID' then raise exception 'Paid payroll is locked; use a separate adjustment'; end if;
  if p_action='MARK_PAID' and v_old_status is distinct from 'FINALIZED' then raise exception 'Finalize payroll before marking it paid'; end if;
  if p_action='MARK_PAID' and p_payment_method is null then raise exception 'Choose a payment method'; end if;
  if p_action='SAVE_DRAFT' and v_old_status='FINALIZED' then raise exception 'This payroll is already finalized'; end if;
  if exists(select 1 from public.salary_records r where r.staff_id=p_staff_id
      and r.period_start<>p_period_start and (v_replace_id is null or r.id<>v_replace_id)
      and daterange(r.period_start,r.period_end,'[]') && daterange(p_period_start,p_period_end,'[]')) then
    raise exception 'This pay period overlaps another payroll period for this staff member';
  end if;
  v_payroll_outlet:=coalesce(v_existing.outlet_id,v_replace.outlet_id,v_staff.outlet_id);
  v_new_status:=case p_action when 'SAVE_DRAFT' then 'DRAFT' when 'FINALIZE' then 'FINALIZED' else 'PAID' end;
  if p_action='MARK_PAID' then
    if v_existing.period_end is distinct from p_period_end or v_existing.pay_date is distinct from p_pay_date then raise exception 'Save finalized payroll changes before recording payment';end if;
    update public.salary_records set payroll_status='PAID',payment_method=p_payment_method,
      payment_reference=nullif(btrim(coalesce(p_payment_reference,'')),''),paid_at=now(),
      saved_by=v_actor.id,saved_by_name=v_actor.name,created_at=now()
      where id=v_existing.id
      returning * into v_row;
    insert into public.salary_payroll_audit(salary_record_id,actor_user_id,action,prior_status,new_status,payroll_details)
      values(v_row.id,v_actor.id,p_action,v_old_status,v_new_status,coalesce(v_row.payroll_details,'{}'::jsonb));
    return v_row;
  end if;


  if exists(select 1 from public.extra_time_payments ep join public.salary_records old on old.id=ep.salary_record_id
      join lateral jsonb_array_elements(coalesce(old.payroll_details->'extra_earnings','[]'::jsonb)) previous on (previous->>'transfer_id')::bigint=ep.id
      join lateral jsonb_array_elements(coalesce(p_details->'extra_earnings','[]'::jsonb)) next on (next->>'transfer_id')::bigint=ep.id
      where ep.salary_record_id=coalesce(v_existing.id,v_replace.id) and (previous->>'amount')::numeric<>(next->>'amount')::numeric) then
      raise exception 'Posted transfer amounts are locked; use a separate payroll adjustment';end if;
  v_late_final:=case when v_late_waived then 0 else v_late_penalty end;
  v_net_before_advance:=v_basic+v_holiday+v_ot+v_extra_earnings-v_absent_deduction-v_half_day_deduction-v_late_final
    -v_manual_advance-v_loan_deduction-v_extra_deductions;
  v_net:=v_net_before_advance;
  if p_action='FINALIZE' then
    if v_net_before_advance<0 then raise exception 'Deductions exceed earnings; adjust the payroll before finalizing'; end if;
    if exists(select 1 from public.salary_records where staff_id=p_staff_id and period_start>p_period_start
      and (v_replace_id is null or id<>v_replace_id) and payroll_status<>'DRAFT') then
      raise exception 'A later payroll exists; reconcile it before finalizing this period';
    end if;
    delete from public.staff_advance_deductions d using public.staff_advance_requests a
      where d.advance_id=a.id and a.staff_id=p_staff_id and d.period_start=p_period_start;
    v_left:=least(v_scheduled_advance,greatest(0,v_net_before_advance));
    for v_due in select * from private.advance_due(p_staff_id,p_period_start,p_period_end) where due>0 loop
      v_take:=least(v_due.due,v_due.balance,v_left);
      if v_take>0 then
        v_schedule_posted:=v_schedule_posted+v_take;v_left:=v_left-v_take;
      end if;
    end loop;
    if abs(v_schedule_posted-v_scheduled_advance)>0.01 then
      raise exception 'Scheduled advance deduction exceeds the installment due or payable balance';
    end if;
  v_net:=round(v_net_before_advance-v_schedule_posted,0);
  else
    v_net:=round(v_net-v_scheduled_advance,0);
  end if;

  p_details:=coalesce(p_details,'{}'::jsonb)||jsonb_build_object(
    'period_start',p_period_start,'period_end',p_period_end,'pay_date',p_pay_date,
    'calculated_net_salary',v_net,'basic_salary',v_basic,'holiday_days',v_holiday_days,'holiday_pay',v_holiday,
    'absent_deduction',v_absent_deduction,'half_days',v_half_days,'half_day_deduction',v_half_day_deduction,
    'late_mins',v_late_mins,'late_hours',v_late_hours,'late_penalty',v_late_penalty,
    'advance_installment_deduction',case when p_action='FINALIZE' then v_schedule_posted else v_scheduled_advance end,
    'loan_prev_balance',v_loan_balance,'loan_deduct_this_month',v_loan_deduction,
    'loan_remaining',case when coalesce((p_details->>'loan_remaining_manual')::boolean,false)
      then coalesce((p_details->>'loan_remaining')::numeric,0) else greatest(0,v_loan_balance-v_loan_deduction) end);
  if v_replace_id is not null then
    update public.salary_records set period_start=p_period_start where id=v_replace_id;
  end if;
  v_id:='SAL-'||v_payroll_outlet||'-'||p_staff_id||'-'||to_char(p_period_start,'YYYYMMDD');
  insert into public.salary_records(
    id,outlet_id,staff_id,period_start,period_end,pay_date,period_days,basic_salary,
    holiday_pay,holiday_days,present_days,absent_days,absent_deduction,late_mins,
    late_hours_edited,late_penalty,late_penalty_waived,petty_advance,ot_credit,
    loan_prev_balance,loan_deduct_this_month,loan_remaining,net_salary,saved_by,
    saved_by_name,created_at,payroll_status,payroll_details,payment_method,payment_reference,paid_at
  ) values (
    v_id,v_payroll_outlet,p_staff_id,p_period_start,p_period_end,p_pay_date,v_period_days,v_basic,
    v_holiday,v_holiday_days,v_present,v_absent,v_absent_deduction,v_late_mins,
    v_late_hours,v_late_final,v_late_waived,v_manual_advance+case when p_action='FINALIZE' then v_schedule_posted else v_scheduled_advance end,v_ot,
    v_loan_balance,v_loan_deduction,greatest(0,v_loan_balance-v_loan_deduction),v_net,v_actor.id,
    v_actor.name,now(),v_new_status,coalesce(p_details,'{}'::jsonb),null,null,null
  ) on conflict(outlet_id,staff_id,period_start) do update set
    period_end=excluded.period_end,pay_date=excluded.pay_date,period_days=excluded.period_days,
    basic_salary=excluded.basic_salary,holiday_pay=excluded.holiday_pay,holiday_days=excluded.holiday_days,
    present_days=excluded.present_days,absent_days=excluded.absent_days,absent_deduction=excluded.absent_deduction,
    late_mins=excluded.late_mins,late_hours_edited=excluded.late_hours_edited,late_penalty=excluded.late_penalty,
    late_penalty_waived=excluded.late_penalty_waived,petty_advance=excluded.petty_advance,ot_credit=excluded.ot_credit,
    loan_prev_balance=excluded.loan_prev_balance,loan_deduct_this_month=excluded.loan_deduct_this_month,
    loan_remaining=excluded.loan_remaining,net_salary=excluded.net_salary,saved_by=excluded.saved_by,
    saved_by_name=excluded.saved_by_name,created_at=now(),payroll_status=excluded.payroll_status,
    payroll_details=excluded.payroll_details,payment_method=null,payment_reference=null,paid_at=null
  returning * into v_row;
  if p_action='FINALIZE' then
    v_left:=v_schedule_posted;
    for v_due in select * from private.advance_due(p_staff_id,p_period_start,p_period_end) where due>0 loop
      v_take:=least(v_due.due,v_due.balance,v_left);
      if v_take>0 then
        insert into public.staff_advance_deductions(advance_id,period_start,amount,salary_record_id)
          values(v_due.advance_id,p_period_start,v_take,v_row.id);
        v_left:=v_left-v_take;
      end if;
    end loop;

    if exists(select 1 from public.extra_time_payments ep where ep.salary_record_id=v_row.id
      and (not exists(select 1 from jsonb_array_elements_text(coalesce(p_details->'included_transfer_ids','[]'::jsonb)) x where x.value::bigint=ep.id)
        or not exists(select 1 from jsonb_array_elements(coalesce(p_details->'extra_earnings','[]'::jsonb)) x where (x->>'transfer_id')::bigint=ep.id))) then
      raise exception 'Posted transfer earnings must remain included in this payroll';end if;
    if exists(select 1 from jsonb_array_elements_text(coalesce(p_details->'included_transfer_ids','[]'::jsonb)) t
      where (select count(*) from jsonb_array_elements(coalesce(p_details->'extra_earnings','[]'::jsonb)) x where (x->>'transfer_id')::bigint=t.value::bigint)<>1) then
      raise exception 'Each selected transfer needs exactly one earning entry';end if;
    if p_details ? 'included_transfer_ids' then
      if jsonb_typeof(p_details->'included_transfer_ids')<>'array' then raise exception 'Transfer selection must be a list'; end if;
      update public.extra_time_payments ep set status='PAID',salary_record_id=v_row.id,
        rate=(select (x->>'amount')::numeric / nullif(ep.basis_qty,0) from jsonb_array_elements(p_details->'extra_earnings') x where (x->>'transfer_id')::bigint=ep.id)
      where ep.id in (select value::bigint from jsonb_array_elements_text(p_details->'included_transfer_ids'))
        and ep.status='READY'
        and exists (
          select 1 from public.users u
          join public.extra_time_dispatches d on d.prepared_by=u.id
          join public.extra_time_requests r on r.id=d.request_id
          where u.staff_id=p_staff_id and d.id=ep.dispatch_id
            and (r.requested_at at time zone 'Asia/Kolkata')::date between p_period_start and p_period_end
        );
      if (select count(*) from jsonb_array_elements_text(p_details->'included_transfer_ids')) <>
         (select count(*) from public.extra_time_payments ep where ep.salary_record_id=v_row.id and ep.id in
           (select value::bigint from jsonb_array_elements_text(p_details->'included_transfer_ids'))) then
        raise exception 'One or more transfer payments are unavailable or already included in another payroll';
      end if;
    end if;
  end if;
  insert into public.salary_payroll_audit(salary_record_id,actor_user_id,action,prior_status,new_status,payroll_details)
    values(v_row.id,v_actor.id,p_action,v_old_status,v_new_status,coalesce(p_details,'{}'::jsonb));
  return v_row;
end $function$;

CREATE OR REPLACE FUNCTION public.save_stock_counts(p_outlet_id integer, p_business_date date, p_user_id uuid, p_entries jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare inserted_count integer;v_actor public.users;v_admin boolean;v_first boolean;v_active_count int;v_entry_count int;
begin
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

CREATE OR REPLACE FUNCTION public.set_employee_profile_photo(p_staff_id integer, p_path text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_target public.users;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_staff(p_staff_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
  select * into v_actor from public.users where auth_user_id=auth.uid() and active=true;
  if not found then raise exception 'Authenticated CafeTracker user required';end if;
  if coalesce(v_actor.access_class,'STAFF')<>'ADMIN' and v_actor.staff_id is distinct from p_staff_id then
    raise exception 'You can only change your own profile picture';
  end if;
  select * into v_target from public.users where staff_id=p_staff_id order by active desc,id limit 1;
  if not found then raise exception 'Staff login profile not found';end if;
  if p_path is null or split_part(p_path,'/',1)<>v_target.id::text
    or p_path !~ '^[0-9a-f-]+/profile-[0-9a-f-]+\.(jpg|jpeg|png|webp)$'
    or not exists(select 1 from storage.objects where bucket_id='employee-photos' and name=p_path) then
    raise exception 'Upload a profile picture for this staff member first';
  end if;
  insert into public.employee_profiles(user_id,profile_photo_path,updated_at)
    values(v_target.id,p_path,now()) on conflict(user_id) do update
    set profile_photo_path=excluded.profile_photo_path,updated_at=now();
  return true;
end $function$;

CREATE OR REPLACE FUNCTION private.business_dashboard(p_outlet_id integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_result jsonb;
begin
  if private.admin_scope_restricted() and not coalesce((p_outlet_id is null or private.admin_scope_allows(p_outlet_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
  if auth.uid() is null or not private.is_admin() then
    raise exception 'Admin access required' using errcode='42501';
  end if;
  if p_outlet_id is not null and not exists(select 1 from public.outlets where id=p_outlet_id) then
    raise exception 'Outlet not found';
  end if;
  with scope as (
    select o.id,o.name,o.theme_color,o.timezone,public.get_effective_business_day(o.id,now()) as business_day,
      (select min(d.business_date) from public.daily_summaries d where d.outlet_id=o.id) as first_summary,
      least((select min(d.business_date) from public.daily_summaries d where d.outlet_id=o.id),
        (select min(public.get_effective_business_day(o.id,p.paid_at)) from public.salary_records p where p.outlet_id=o.id and p.payroll_status='PAID' and p.paid_at is not null and coalesce(p.payroll_details->'salary_sheet_import'->'superseded','false'::jsonb)<>'true'::jsonb)) as first_activity,
      (select max(d.business_date) from public.daily_summaries d where d.outlet_id=o.id and d.business_date<public.get_effective_business_day(o.id,now())) as latest_summary
    from public.outlets o where private.admin_scope_allows(o.id) and (p_outlet_id is null or o.id=p_outlet_id)
  ), bounds as (
    select (date_trunc('month',min(business_day))-interval '12 months')::date as history_start,
      min(business_day) as business_day from scope
  ), summaries as (
    select d.* from public.daily_summaries d join scope o on o.id=d.outlet_id
    where d.business_date>=(select history_start from bounds) and d.business_date<o.business_day
  ), expense_totals as (
    select e.summary_id,
      sum(e.amount) filter(where coalesce(lower(btrim(e.category)),'') !~ '^(pigmy|pigmi)( |$)') as operating_expenses,
      sum(e.amount) filter(where coalesce(lower(btrim(e.category)),'') ~ '^(pigmy|pigmi)( |$)') as savings
    from public.summary_expenses e join summaries d on d.id=e.summary_id group by e.summary_id
  ), vendor_totals as (
    select v.summary_id,sum(v.amount) as vendor_payments from public.summary_vendor_payouts v join summaries d on d.id=v.summary_id group by v.summary_id
  ), linked_summary_salaries as (
    select (link->>'id')::bigint as payout_id
    from public.salary_records p join scope o on o.id=p.outlet_id
    cross join lateral jsonb_array_elements(coalesce(p.payroll_details->'salary_sheet_import'->'summary_salary_links','[]'::jsonb)) link
    join public.summary_staff_payouts s on s.id=(link->>'id')::bigint and s.staff_id=p.staff_id
    join public.daily_summaries d on d.id=s.summary_id and d.outlet_id=p.outlet_id
    where p.payroll_status='PAID' and p.paid_at is not null
      and p.payroll_details->'salary_sheet_import'->'owner_confirmed_paid'='true'::jsonb
      and coalesce(p.payroll_details->'salary_sheet_import'->'superseded','false'::jsonb)<>'true'::jsonb
      and s.payout_type='Salary' and s.amount=(link->>'amount')::numeric
      and d.business_date=(link->>'business_date')::date and s.summary_id=link->>'summary_id'
  ), effective_summary_staff as (
    select s.* from public.summary_staff_payouts s join summaries d on d.id=s.summary_id
    where not exists(select 1 from linked_summary_salaries l where l.payout_id=s.id)
  ), staff_totals as (
    select s.summary_id,
      sum(s.amount) filter(where lower(btrim(coalesce(s.payout_type,''))) not in('advance','petty advance','loan')) as staff_costs,
      sum(s.amount) filter(where lower(btrim(coalesce(s.payout_type,''))) in('advance','petty advance','loan')) as advances
    from effective_summary_staff s group by s.summary_id
  ), payroll as (
    select p.id,p.outlet_id,p.staff_id,p.net_salary as amount,
      public.get_effective_business_day(p.outlet_id,p.paid_at) as business_date,
      row_number() over(partition by p.outlet_id,p.staff_id,public.get_effective_business_day(p.outlet_id,p.paid_at),p.net_salary order by p.paid_at,p.id) as payment_number
    from public.salary_records p join scope o on o.id=p.outlet_id
    where p.payroll_status='PAID' and p.paid_at is not null
      and coalesce(p.payroll_details->'salary_sheet_import'->'superseded','false'::jsonb)<>'true'::jsonb
      and public.get_effective_business_day(p.outlet_id,p.paid_at)>=(select history_start from bounds)
      and public.get_effective_business_day(p.outlet_id,p.paid_at)<o.business_day
  ), extra_payroll as (
    -- Match repeated equal payments one-to-one; do not count the summary and payroll copy twice.
    select p.* from payroll p where p.payment_number>(select count(*) from effective_summary_staff s join summaries d on d.id=s.summary_id
      where d.outlet_id=p.outlet_id and d.business_date=p.business_date and s.staff_id=p.staff_id
        and lower(btrim(s.payout_type))='salary' and s.amount=p.amount)
  ), paid_advances as (
    select a.outlet_id,a.staff_id,a.amount,coalesce(a.business_date,public.get_effective_business_day(a.outlet_id,a.paid_at)) as business_date,
      row_number() over(partition by a.outlet_id,a.staff_id,coalesce(a.business_date,public.get_effective_business_day(a.outlet_id,a.paid_at)),a.amount order by a.paid_at,a.id) as payment_number
    from public.staff_advance_requests a join scope o on o.id=a.outlet_id
    where a.status='PAID' and coalesce(a.business_date,public.get_effective_business_day(a.outlet_id,a.paid_at))>=(select history_start from bounds)
      and coalesce(a.business_date,public.get_effective_business_day(a.outlet_id,a.paid_at))<o.business_day
  ), extra_advances as (
    select a.* from paid_advances a where a.payment_number>(select count(*) from public.summary_staff_payouts s join summaries d on d.id=s.summary_id
      where d.outlet_id=a.outlet_id and d.business_date=a.business_date and s.staff_id=a.staff_id
        and lower(btrim(s.payout_type)) in('advance','petty advance','loan') and s.amount=a.amount)
  ), events as (
    select d.outlet_id,d.business_date,true as has_summary,(d.is_closed or d.summary_status='CLOSED') as is_closed,
      coalesce(d.cash_sale,0)+coalesce(d.upi_sale,0)+coalesce(d.own_digital,0)+coalesce(d.swiggy_gross,0)+coalesce(d.zomato_gross,0) as gross_sales,
      coalesce(d.net_sale,0) as net_sales,coalesce(d.discount,0) as discounts,
      coalesce(d.swiggy_gross,0)+coalesce(d.zomato_gross,0) as online_gross,
      coalesce(d.swiggy_payout,0)+coalesce(d.zomato_payout,0) as online_net,
      coalesce(d.cash_sale,0) as cash_sales,coalesce(d.upi_sale,0)+coalesce(d.own_digital,0) as direct_digital,
      coalesce(e.operating_expenses,0) as operating_expenses,coalesce(v.vendor_payments,0) as vendor_payments,
      coalesce(s.staff_costs,0) as staff_costs,coalesce(e.savings,0) as savings,coalesce(s.advances,0) as advances,
      greatest(0,-coalesce(d.short_excess,0)) as cash_shortage,greatest(0,coalesce(d.short_excess,0)) as cash_excess,
      coalesce(d.physical_cash,0) as physical_cash
    from summaries d left join expense_totals e on e.summary_id=d.id left join vendor_totals v on v.summary_id=d.id left join staff_totals s on s.summary_id=d.id
    union all select p.outlet_id,p.business_date,false,false,0,0,0,0,0,0,0,0,0,p.amount,0,0,0,0,0 from extra_payroll p
    union all select a.outlet_id,a.business_date,false,false,0,0,0,0,0,0,0,0,0,0,0,a.amount,0,0,0 from extra_advances a
  ), days as (
    select outlet_id,business_date,bool_or(has_summary) as has_summary,bool_or(is_closed) as is_closed,
      sum(gross_sales) as gross_sales,sum(net_sales) as net_sales,sum(discounts) as discounts,
      sum(online_gross) as online_gross,sum(online_net) as online_net,sum(cash_sales) as cash_sales,sum(direct_digital) as direct_digital,
      sum(operating_expenses) as operating_expenses,sum(vendor_payments) as vendor_payments,sum(staff_costs) as staff_costs,
      sum(savings) as savings,sum(advances) as advances,sum(cash_shortage) as cash_shortage,sum(cash_excess) as cash_excess,sum(physical_cash) as physical_cash
    from events group by outlet_id,business_date
  ), costs as (
    select d.outlet_id,d.business_date,e.category as label,'Expense' as kind,e.amount from public.summary_expenses e join summaries d on d.id=e.summary_id where coalesce(lower(btrim(e.category)),'') !~ '^(pigmy|pigmi)( |$)'
    union all select d.outlet_id,d.business_date,v.vendor_name,'Vendor',v.amount from public.summary_vendor_payouts v join summaries d on d.id=v.summary_id
    union all select d.outlet_id,d.business_date,coalesce(s.payout_type,'Staff payment'),'Staff',s.amount from effective_summary_staff s join summaries d on d.id=s.summary_id where lower(btrim(coalesce(s.payout_type,''))) not in('advance','petty advance','loan')
    union all select p.outlet_id,p.business_date,'Paid payroll','Staff',p.amount from extra_payroll p
  )
  select jsonb_build_object(
    'business_day',(select business_day from bounds),'history_start',(select history_start from bounds),'generated_at',now(),
    'outlets',coalesce((select jsonb_agg(to_jsonb(o) order by o.id) from scope o),'[]'::jsonb),
    'days',coalesce((select jsonb_agg(to_jsonb(d) order by d.business_date,d.outlet_id) from days d),'[]'::jsonb),
    'costs',coalesce((select jsonb_agg(to_jsonb(c) order by c.business_date,c.kind,c.label) from costs c),'[]'::jsonb),
    'payroll_not_marked_paid',coalesce((select sum(p.net_salary) from public.salary_records p join scope o on o.id=p.outlet_id where p.payroll_status='FINALIZED' and coalesce(p.payroll_details->'salary_sheet_import'->'superseded','false'::jsonb)<>'true'::jsonb),0),
    'payroll_records_not_marked_paid',(select count(*) from public.salary_records p join scope o on o.id=p.outlet_id where p.payroll_status='FINALIZED' and coalesce(p.payroll_details->'salary_sheet_import'->'superseded','false'::jsonb)<>'true'::jsonb)
  ) into v_result;
  return v_result;
end $function$;

CREATE OR REPLACE FUNCTION private.get_customer_credits(p_outlet_id integer DEFAULT NULL::integer, p_month date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare today date; selected date;
begin
  if private.admin_scope_restricted() and not coalesce((p_outlet_id is null or private.admin_scope_allows(p_outlet_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 if auth.uid() is null or not coalesce(private.is_admin(),false) then raise exception 'Admin access required'; end if;
 if p_outlet_id is not null and not exists(select 1 from public.outlets where id=p_outlet_id) then raise exception 'Outlet not found'; end if;
 select coalesce(max(public.get_effective_business_day(o.id,now())),current_date) into today from public.outlets o where private.admin_scope_allows(o.id) and (p_outlet_id is null or o.id=p_outlet_id);
 selected:=coalesce(p_month,date_trunc('month',today)::date);
 if selected<>date_trunc('month',selected)::date or selected>date_trunc('month',today)::date then raise exception 'Invalid reporting month'; end if;
 return (with scoped as(select id,name,least(public.get_effective_business_day(id,now()),(selected+interval '1 month - 1 day')::date) as as_of from public.outlets where private.admin_scope_allows(id) and (p_outlet_id is null or id=p_outlet_id)),
 accounts as(select o.id outlet_id,o.name outlet_name,v.id customer_id,v.name customer_name,v.phone,o.as_of,
  b.period_month confirmed_month,b.balance confirmed_balance,
  m.effect movements,coalesce(b.balance,0)+m.effect balance
 from scoped o join private.credit_customers v on v.outlet_id=o.id and v.created_business_date<=o.as_of
 left join lateral(select cb.period_month,cb.balance from private.customer_credit_balances cb join private.customer_credit_months cm using(outlet_id,period_month)
  where cb.outlet_id=o.id and cb.customer_id=v.id and cm.status in('CLOSED','REOPENED') and (cb.period_month+interval '1 month - 1 day')::date<=o.as_of order by cb.period_month desc limit 1) b on true
 cross join lateral(select coalesce(sum(effect),0) effect from private.customer_credit_movements
  where outlet_id=o.id and customer_id=v.id and voided_at is null and business_date<=o.as_of
   and (b.period_month is null or business_date>=b.period_month+interval '1 month')) m)
 select jsonb_build_object('business_day',today,'month',selected,
  'revision',case when p_outlet_id is not null then (select count(*) from private.customer_credit_audit where outlet_id=p_outlet_id) end,
  'outlets',(select coalesce(jsonb_agg(to_jsonb(o) order by o.name),'[]'::jsonb) from scoped o),
  'customers',(select coalesce(jsonb_agg(jsonb_build_object('id',v.id,'name',v.name,'phone',v.phone) order by v.name),'[]'::jsonb) from private.credit_customers v join scoped o on o.id=v.outlet_id and v.created_business_date<=o.as_of),
  'accounts',(select coalesce(jsonb_agg(to_jsonb(a) order by a.customer_name,a.outlet_name),'[]'::jsonb) from accounts a),
  'month_states',(select coalesce(jsonb_agg(to_jsonb(c) order by c.period_month desc),'[]'::jsonb) from private.customer_credit_months c join scoped o on o.id=c.outlet_id),
  'movements',(select coalesce(jsonb_agg(to_jsonb(m)||jsonb_build_object('customer_name',v.name,'phone',v.phone,'outlet_name',o.name) order by m.business_date desc,m.created_at desc),'[]'::jsonb) from private.customer_credit_movements m join scoped o on o.id=m.outlet_id join private.credit_customers v on v.id=m.customer_id where m.business_date>=selected and m.business_date<=o.as_of)));
end $function$;

CREATE OR REPLACE FUNCTION private.get_vendor_credits(p_outlet_id integer DEFAULT NULL::integer, p_month date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare today date; selected date;
begin
  if private.admin_scope_restricted() and not coalesce((p_outlet_id is null or private.admin_scope_allows(p_outlet_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 if auth.uid() is null or not coalesce(private.is_admin(),false) then raise exception 'Admin access required'; end if;
 if p_outlet_id is not null and not exists(select 1 from public.outlets where id=p_outlet_id) then raise exception 'Outlet not found'; end if;
 select coalesce(max(public.get_effective_business_day(o.id,now())),current_date) into today from public.outlets o where private.admin_scope_allows(o.id) and (p_outlet_id is null or o.id=p_outlet_id);
 selected:=coalesce(p_month,date_trunc('month',today)::date);
 if selected<>date_trunc('month',selected)::date or selected>date_trunc('month',today)::date then raise exception 'Invalid reporting month'; end if;
 return (with scoped as(select id,name,least(public.get_effective_business_day(id,now()),(selected+interval '1 month - 1 day')::date) as as_of from public.outlets where private.admin_scope_allows(id) and (p_outlet_id is null or id=p_outlet_id)),
 accounts as(select o.id as outlet_id,o.name as outlet_name,v.id as vendor_id,v.name as vendor_name,o.as_of,
  b.period_month as confirmed_month,b.balance as confirmed_balance,
  (select coalesce(sum(m.effect),0) from private.vendor_credit_movements m where m.outlet_id=o.id and m.vendor_id=v.id and m.voided_at is null and m.business_date>(b.period_month+interval '1 month - 1 day')::date and m.business_date<=o.as_of) as movements,
  case when b.period_month is not null then b.balance+(select coalesce(sum(m.effect),0) from private.vendor_credit_movements m where m.outlet_id=o.id and m.vendor_id=v.id and m.voided_at is null and m.business_date>(b.period_month+interval '1 month - 1 day')::date and m.business_date<=o.as_of) end as balance
 from scoped o cross join public.vendors v left join lateral(
  select cb.period_month,cb.balance from private.vendor_credit_balances cb join private.vendor_credit_months cm using(outlet_id,period_month)
  where cb.outlet_id=o.id and cb.vendor_id=v.id and cm.status='CLOSED' and (cb.period_month+interval '1 month - 1 day')::date<=o.as_of order by cb.period_month desc limit 1) b on true)
 select jsonb_build_object('business_day',today,'month',selected,
  'revision',case when p_outlet_id is not null then (select count(*) from private.vendor_credit_audit where outlet_id=p_outlet_id) end,
  'outlets',(select coalesce(jsonb_agg(to_jsonb(o) order by o.name),'[]'::jsonb) from scoped o),
  'vendors',(select coalesce(jsonb_agg(jsonb_build_object('id',v.id,'name',v.name) order by v.name),'[]'::jsonb) from public.vendors v),
  'accounts',(select coalesce(jsonb_agg(to_jsonb(a) order by a.vendor_name,a.outlet_name),'[]'::jsonb) from accounts a),
  'month_states',(select coalesce(jsonb_agg(to_jsonb(c) order by c.period_month desc),'[]'::jsonb) from private.vendor_credit_months c join scoped o on o.id=c.outlet_id),
  'movements',(select coalesce(jsonb_agg(to_jsonb(m)||jsonb_build_object('vendor_name',v.name,'outlet_name',o.name) order by m.business_date desc,m.created_at desc),'[]'::jsonb) from private.vendor_credit_movements m join scoped o on o.id=m.outlet_id join public.vendors v on v.id=m.vendor_id where m.business_date>=selected and m.business_date<=o.as_of)));
end $function$;

CREATE OR REPLACE FUNCTION private.manage_customer_credits(p_action text, p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare actor uuid; outlet integer; req uuid; today date; month_day date; last_closed date; movement_day date;
 customer uuid; amount numeric; effect numeric; kind text; v_note text; before_data jsonb; result_data jsonb; prior private.customer_credit_audit; entry private.customer_credit_movements;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_allows((p_payload->>'outlet_id')::integer)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 if auth.uid() is null or not coalesce(private.is_admin(),false) then raise exception 'Admin access required'; end if;
 actor:=private.actor_id();outlet:=(p_payload->>'outlet_id')::integer;req:=(p_payload->>'request_id')::uuid;v_note:=btrim(coalesce(p_payload->>'note',''));
 if outlet is null or req is null or length(v_note)<3 then raise exception 'Café, request ID and a note are required'; end if;
 perform 1 from public.outlets where id=outlet for update;if not found then raise exception 'Outlet not found'; end if;
 select * into prior from private.customer_credit_audit where request_id=req;
 if found then
  if prior.outlet_id<>outlet or prior.actor_id<>actor or prior.action<>p_action or prior.payload<>p_payload then raise exception 'Request ID already used'; end if;
  return prior.result;
 end if;
 if (p_payload->>'expected_revision')::bigint is distinct from (select count(*) from private.customer_credit_audit where outlet_id=outlet) then raise exception 'Credits changed; refresh before saving'; end if;
 today:=public.get_effective_business_day(outlet,now());
 select max(period_month) into last_closed from private.customer_credit_months where outlet_id=outlet and status='CLOSED';
 if p_action in('CUSTOMER','EDIT_CUSTOMER') then
  if length(btrim(coalesce(p_payload->>'name','')))<2 or length(btrim(p_payload->>'name'))>100
   or length(coalesce(p_payload->>'phone',''))>32 or coalesce(p_payload->>'phone','') !~ '^[+0-9 ()-]+$'
   or length(regexp_replace(coalesce(p_payload->>'phone',''),'[^0-9]','','g')) not between 7 and 15 then raise exception 'Enter a customer name and valid phone number'; end if;
  if p_action='CUSTOMER' then
   amount:=round(coalesce((p_payload->>'amount')::numeric,0),2);
   if amount<0 or amount>=1000000000000 then raise exception 'Invalid opening credit'; end if;
   insert into private.credit_customers(id,outlet_id,name,phone,created_business_date,created_by)
    values(req,outlet,btrim(p_payload->>'name'),btrim(p_payload->>'phone'),today,actor);
   customer:=req;
   if amount>0 then
    insert into private.customer_credit_movements(id,outlet_id,customer_id,business_date,kind,amount,effect,note,created_by)
     values(req,outlet,customer,today,'ADD_CREDIT',amount,amount,v_note,actor);
   end if;
  else
   customer:=(p_payload->>'customer_id')::uuid;
   select to_jsonb(c) into before_data from private.credit_customers c where c.id=customer and c.outlet_id=outlet for update;
   if not found then raise exception 'Customer not found in this café'; end if;
   update private.credit_customers set name=btrim(p_payload->>'name'),phone=btrim(p_payload->>'phone') where id=customer;
  end if;
  result_data:=jsonb_build_object('customer_id',customer,'action',p_action);
 elsif p_action='MOVEMENT' then
  customer:=(p_payload->>'customer_id')::uuid;movement_day:=(p_payload->>'business_date')::date;amount:=round((p_payload->>'amount')::numeric,2);kind:=p_payload->>'kind';
  if customer is null or not exists(select 1 from private.credit_customers where id=customer and outlet_id=outlet) then raise exception 'Customer not found'; end if;
  if movement_day is null or movement_day>today or movement_day<(select created_business_date from private.credit_customers where id=customer) or (last_closed is not null and movement_day<last_closed+interval '1 month') then raise exception 'Movement date is future or in a closed period'; end if;
  if amount is null or amount<=0 or amount>=1000000000000 or kind not in('ADD_CREDIT','RECEIVE_CUSTOMER') or kind is null then raise exception 'Invalid movement amount or type'; end if;
  effect:=case when kind='RECEIVE_CUSTOMER' then -amount else amount end;
  insert into private.customer_credit_movements(id,outlet_id,customer_id,business_date,kind,amount,effect,note,created_by) values(req,outlet,customer,movement_day,kind,amount,effect,v_note,actor);
  perform private.check_customer_credit_balance(outlet,customer);
  result_data:=jsonb_build_object('movement_id',req,'action','MOVEMENT');
 elsif p_action='VOID' then
  select * into entry from private.customer_credit_movements where id=(p_payload->>'movement_id')::uuid and outlet_id=outlet for update;
  if not found or entry.voided_at is not null then raise exception 'Movement unavailable or already voided'; end if;
  if last_closed is not null and entry.business_date<last_closed+interval '1 month' then raise exception 'Reopen the closed period before correcting this movement'; end if;
  before_data:=to_jsonb(entry);update private.customer_credit_movements set voided_at=now(),voided_by=actor,void_reason=v_note where id=entry.id;
  perform private.check_customer_credit_balance(outlet,entry.customer_id);
  result_data:=jsonb_build_object('movement_id',entry.id,'action','VOID');
 elsif p_action in('CLOSE','REOPEN') then
  month_day:=(p_payload->>'month')::date;
  if month_day is null or month_day<>date_trunc('month',month_day)::date or month_day>=date_trunc('month',today)::date then raise exception 'Choose a completed calendar month'; end if;
  select jsonb_build_object('state',to_jsonb(c),'balances',(select jsonb_agg(to_jsonb(b) order by b.customer_id) from private.customer_credit_balances b where b.outlet_id=outlet and b.period_month=month_day)) into before_data from private.customer_credit_months c where c.outlet_id=outlet and c.period_month=month_day;
  if p_action='REOPEN' then
   if last_closed is distinct from month_day then raise exception 'Only the latest closed month can be reopened'; end if;
   update private.customer_credit_months set status='REOPENED',note=v_note||' | Reopened: '||private.customer_credit_months.note where outlet_id=outlet and period_month=month_day;
  else
   if last_closed is not null and month_day<=last_closed then raise exception 'Month already closed or older than the latest closing'; end if;
   if exists(select 1 from private.customer_credit_months where outlet_id=outlet and status='REOPENED' and period_month<>month_day) then raise exception 'Finish the reopened month before closing another month'; end if;
   if jsonb_typeof(p_payload->'balances') is distinct from 'array' then raise exception 'Confirmed customer balances required'; end if;
   if (select count(*) from jsonb_to_recordset(p_payload->'balances') x(customer_id uuid,balance numeric))<>(select count(*) from private.credit_customers where outlet_id=outlet and created_business_date<month_day+interval '1 month')
    or exists(select 1 from jsonb_to_recordset(p_payload->'balances') x(customer_id uuid,balance numeric) where x.balance is null or x.balance<0 or x.balance>=1000000000000 or not exists(select 1 from private.credit_customers v where v.id=x.customer_id and v.outlet_id=outlet and v.created_business_date<month_day+interval '1 month'))
    or exists(select customer_id from jsonb_to_recordset(p_payload->'balances') x(customer_id uuid,balance numeric) group by customer_id having count(*)>1) then raise exception 'Confirm every customer exactly once; enter zero for settled customers'; end if;
   insert into private.customer_credit_months(outlet_id,period_month,status,note,closed_by,closed_at) values(outlet,month_day,'CLOSED',v_note,actor,now())
    on conflict(outlet_id,period_month) do update set status='CLOSED',note=excluded.note,closed_by=excluded.closed_by,closed_at=excluded.closed_at;
   delete from private.customer_credit_balances where outlet_id=outlet and period_month=month_day;
   insert into private.customer_credit_balances(outlet_id,period_month,customer_id,balance) select outlet,month_day,x.customer_id,round(x.balance,2) from jsonb_to_recordset(p_payload->'balances') x(customer_id uuid,balance numeric);
  end if;
  for customer in select id from private.credit_customers where outlet_id=outlet loop perform private.check_customer_credit_balance(outlet,customer); end loop;
  result_data:=jsonb_build_object('action',p_action,'month',month_day);
 else raise exception 'Unknown credit action';
 end if;
 insert into private.customer_credit_audit(request_id,outlet_id,actor_id,action,payload,before_record,result) values(req,outlet,actor,p_action,p_payload,before_data,result_data);
 return result_data;
end $function$;

CREATE OR REPLACE FUNCTION private.manage_vendor_credits(p_action text, p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare actor uuid; outlet integer; req uuid; today date; month_day date; last_closed date; movement_day date;
 vendor integer; amount numeric; effect numeric; kind text; v_note text; before_data jsonb; result_data jsonb; prior private.vendor_credit_audit; entry private.vendor_credit_movements;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_allows((p_payload->>'outlet_id')::integer)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 if auth.uid() is null or not coalesce(private.is_admin(),false) then raise exception 'Admin access required'; end if;
 actor:=private.actor_id();outlet:=(p_payload->>'outlet_id')::integer;req:=(p_payload->>'request_id')::uuid;v_note:=btrim(coalesce(p_payload->>'note',''));
 if outlet is null or req is null or length(v_note)<3 then raise exception 'Café, request ID and a note are required'; end if;
 perform 1 from public.outlets where id=outlet for update;if not found then raise exception 'Outlet not found'; end if;
 select * into prior from private.vendor_credit_audit where request_id=req;
 if found then
  if prior.outlet_id<>outlet or prior.actor_id<>actor or prior.action<>p_action or prior.payload<>p_payload then raise exception 'Request ID already used'; end if;
  return prior.result;
 end if;
 if (p_payload->>'expected_revision')::bigint is distinct from (select count(*) from private.vendor_credit_audit where outlet_id=outlet) then raise exception 'Credits changed; refresh before saving'; end if;
 today:=public.get_effective_business_day(outlet,now());
 select max(period_month) into last_closed from private.vendor_credit_months where outlet_id=outlet and status='CLOSED';
 if p_action='MOVEMENT' then
  vendor:=(p_payload->>'vendor_id')::integer;movement_day:=(p_payload->>'business_date')::date;amount:=round((p_payload->>'amount')::numeric,2);kind:=p_payload->>'kind';
  if vendor is null or not exists(select 1 from public.vendors where id=vendor) then raise exception 'Vendor not found'; end if;
  if movement_day is null or movement_day>today or (last_closed is not null and movement_day<last_closed+interval '1 month') then raise exception 'Movement date is future or in a closed period'; end if;
  if amount is null or amount<=0 or amount>=1000000000000 or kind not in('PAY_VENDOR','RECEIVE_VENDOR','ADD_PAYABLE','ADD_RECEIVABLE') or kind is null then raise exception 'Invalid movement amount or type'; end if;
  effect:=case when kind in('PAY_VENDOR','ADD_RECEIVABLE') then -amount else amount end;
  insert into private.vendor_credit_movements(id,outlet_id,vendor_id,business_date,kind,amount,effect,note,created_by) values(req,outlet,vendor,movement_day,kind,amount,effect,v_note,actor);
  result_data:=jsonb_build_object('movement_id',req,'action','MOVEMENT');
 elsif p_action='VOID' then
  select * into entry from private.vendor_credit_movements where id=(p_payload->>'movement_id')::uuid and outlet_id=outlet for update;
  if not found or entry.voided_at is not null then raise exception 'Movement unavailable or already voided'; end if;
  if last_closed is not null and entry.business_date<last_closed+interval '1 month' then raise exception 'Reopen the closed period before correcting this movement'; end if;
  before_data:=to_jsonb(entry);update private.vendor_credit_movements set voided_at=now(),voided_by=actor,void_reason=v_note where id=entry.id;
  result_data:=jsonb_build_object('movement_id',entry.id,'action','VOID');
 elsif p_action in('CLOSE','REOPEN') then
  month_day:=(p_payload->>'month')::date;
  if month_day is null or month_day<>date_trunc('month',month_day)::date or month_day>=date_trunc('month',today)::date then raise exception 'Choose a completed calendar month'; end if;
  select jsonb_build_object('state',to_jsonb(c),'balances',(select jsonb_agg(to_jsonb(b) order by b.vendor_id) from private.vendor_credit_balances b where b.outlet_id=outlet and b.period_month=month_day)) into before_data from private.vendor_credit_months c where c.outlet_id=outlet and c.period_month=month_day;
  if p_action='REOPEN' then
   if last_closed is distinct from month_day then raise exception 'Only the latest closed month can be reopened'; end if;
   update private.vendor_credit_months set status='REOPENED',note=v_note||' | Reopened: '||private.vendor_credit_months.note where outlet_id=outlet and period_month=month_day;
  else
   if last_closed is not null and month_day<=last_closed then raise exception 'Month already closed or older than the latest closing'; end if;
   if jsonb_typeof(p_payload->'balances') is distinct from 'array' then raise exception 'Confirmed vendor balances required'; end if;
   if (select count(*) from jsonb_to_recordset(p_payload->'balances') x(vendor_id integer,balance numeric))<>(select count(*) from public.vendors)
    or exists(select 1 from jsonb_to_recordset(p_payload->'balances') x(vendor_id integer,balance numeric) where x.balance is null or abs(x.balance)>=1000000000000 or not exists(select 1 from public.vendors v where v.id=x.vendor_id))
    or exists(select vendor_id from jsonb_to_recordset(p_payload->'balances') x(vendor_id integer,balance numeric) group by vendor_id having count(*)>1) then raise exception 'Confirm every vendor exactly once; enter zero for settled vendors'; end if;
   insert into private.vendor_credit_months(outlet_id,period_month,status,note,closed_by,closed_at) values(outlet,month_day,'CLOSED',v_note,actor,now())
    on conflict(outlet_id,period_month) do update set status='CLOSED',note=excluded.note,closed_by=excluded.closed_by,closed_at=excluded.closed_at;
   delete from private.vendor_credit_balances where outlet_id=outlet and period_month=month_day;
   insert into private.vendor_credit_balances(outlet_id,period_month,vendor_id,balance) select outlet,month_day,x.vendor_id,round(x.balance,2) from jsonb_to_recordset(p_payload->'balances') x(vendor_id integer,balance numeric);
  end if;
  result_data:=jsonb_build_object('action',p_action,'month',month_day);
 else raise exception 'Unknown credit action';
 end if;
 insert into private.vendor_credit_audit(request_id,outlet_id,actor_id,action,payload,before_record,result) values(req,outlet,actor,p_action,p_payload,before_data,result_data);
 return result_data;
end $function$;

CREATE OR REPLACE FUNCTION private.salary_payroll_context(p_staff_id integer, p_month_start date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_current public.salary_records;v_prior public.salary_records;
begin
  if private.admin_scope_restricted() and not coalesce((private.admin_scope_staff_history(p_staff_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
  select * into v_actor from public.users where auth_user_id=auth.uid() and active=true;
  if not found then raise exception 'Authenticated CafeTracker user required';end if;
  if coalesce(v_actor.access_class,'STAFF')<>'ADMIN' and coalesce(v_actor.staff_id,0)<>p_staff_id then
    raise exception 'You can only view your own salary';
  end if;
  select * into v_current from public.salary_records r where r.staff_id=p_staff_id
    and coalesce(r.payroll_details->'salary_sheet_import'->'superseded','false'::jsonb)<>'true'::jsonb
    and r.period_start>=date_trunc('month',p_month_start)::date
    and r.period_start<(date_trunc('month',p_month_start)+interval '1 month')::date
  order by r.period_start desc,r.created_at desc limit 1;
  select * into v_prior from public.salary_records r where r.staff_id=p_staff_id
    and coalesce(r.payroll_details->'salary_sheet_import'->'superseded','false'::jsonb)<>'true'::jsonb
    and r.period_start<date_trunc('month',p_month_start)::date
    and r.payroll_status in ('FINALIZED','PAID')
  order by r.period_start desc,r.created_at desc limit 1;
  return jsonb_build_object('current',case when v_current.id is null then null else to_jsonb(v_current) end,
    'prior',case when v_prior.id is null then null else to_jsonb(v_prior) end);
end $function$;
