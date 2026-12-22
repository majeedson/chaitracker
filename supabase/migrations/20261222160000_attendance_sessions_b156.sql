-- Additive rollout. Existing attendance without sessions is left untouched.
alter table public.outlets add column attendance_duty_minutes integer not null default 720 check(attendance_duty_minutes between 60 and 1440),
 add column attendance_close_time time not null default '23:00',
 add column attendance_compensate boolean not null default false,
 add column enabled_modules jsonb not null default '{}'::jsonb check(jsonb_typeof(enabled_modules)='object');
update public.outlets set attendance_duty_minutes=600,attendance_compensate=true,
 enabled_modules='{"dashboard":false,"credits":false,"orders":false,"purchase":false,"extra-time":false,"summary":false,"cigarettes":false,"stock":false,"delta":false}' where id in(5,6);
update public.outlets set attendance_close_time='02:00' where id=5;

alter table public.attendance add column session_close_at timestamptz,
 add column completed_at timestamptz,
 add column required_duty_minutes integer,
 add column compensate_duty boolean,
 add column duty_type text check(duty_type in('regular','catering')),
 add column duty_minutes integer,
 add column break_minutes integer,
 add column arrival_late_mins integer,
 add column auto_completed boolean not null default false;

create table private.attendance_sessions(
 id bigint generated always as identity primary key,
 attendance_id integer not null references public.attendance(id),
 checked_in_at timestamptz not null,
 checked_out_at timestamptz,
 photo_path text not null unique,
 checkout_type text check(checkout_type in('break','end','auto')),
 check(checked_out_at is null or checked_out_at>=checked_in_at),
 check((checked_out_at is null)=(checkout_type is null))
);
create index attendance_sessions_day on private.attendance_sessions(attendance_id,checked_in_at);
create unique index attendance_sessions_one_open on private.attendance_sessions(attendance_id) where checked_out_at is null;
create index attendance_due_close on public.attendance(session_close_at) where completed_at is null and session_close_at is not null;
create table private.attendance_overtime(
 attendance_id integer primary key references public.attendance(id),
 approved_minutes integer not null check(approved_minutes>0),
 hourly_rate numeric(12,2) not null check(hourly_rate>0),
 amount numeric(12,2) not null check(amount>0),
 mode text not null check(mode in('Cash','UPI')),
 paid_by uuid not null references public.users(id),
 paid_at timestamptz not null default now()
);
alter table private.attendance_sessions enable row level security;
alter table private.attendance_overtime enable row level security;
revoke all on private.attendance_sessions,private.attendance_overtime from public,anon,authenticated;

-- A module is enabled by default; the super user can access all cafés regardless of these switches.
create or replace function private.outlet_module_enabled(p_outlet integer,p_module text) returns boolean
 language sql stable security definer set search_path='' as $$
 select coalesce((select case when u.is_super_user then true else coalesce((o.enabled_modules->>p_module)::boolean,true) end
 from public.users u join public.outlets o on o.id=p_outlet
 where u.auth_user_id=auth.uid() and u.active and u.deleted_at is null),false)
$$;
revoke all on function private.outlet_module_enabled(integer,text) from public,anon;
grant execute on function private.outlet_module_enabled(integer,text) to authenticated;
create or replace function public.set_outlet_modules(p_outlet_id integer,p_modules jsonb) returns jsonb
 language plpgsql security definer set search_path='' as $$
declare v_before jsonb;v_actor uuid;
begin
 select id into v_actor from public.users where auth_user_id=auth.uid() and active and deleted_at is null and access_class='ADMIN' and is_super_user;
 if v_actor is null then raise exception 'Super User access required' using errcode='42501';end if;
 if p_modules is null or jsonb_typeof(p_modules)<>'object' or exists(select 1 from jsonb_each(p_modules) e where e.key not in('dashboard','credits','orders','purchase','extra-time','summary','cigarettes','stock','delta') or jsonb_typeof(e.value)<>'boolean') then raise exception 'Invalid module configuration';end if;
 select enabled_modules into v_before from public.outlets where id=p_outlet_id for update;
 if not found then raise exception 'Outlet not found';end if;
 update public.outlets set enabled_modules=p_modules where id=p_outlet_id;
 insert into public.audit_events(actor_user_id,outlet_id,event_type,entity_type,entity_id,description,before_data,after_data)
 values(v_actor,p_outlet_id,'UPDATE','outlet',p_outlet_id::text,'Updated outlet modules',v_before,p_modules);
 return p_modules;
end $$;
revoke all on function public.set_outlet_modules(integer,jsonb) from public,anon;
grant execute on function public.set_outlet_modules(integer,jsonb) to authenticated;

create or replace function private.has_module_access(p_module text) returns boolean
 language sql stable security definer set search_path='' as $$
 select coalesce((select case
 when u.access_class='ADMIN' then u.is_super_user or exists(select 1 from public.outlets o where private.admin_scope_allows(o.id) and private.outlet_module_enabled(o.id,p_module))
 when not private.has_photo_checkin(u.id) or not private.outlet_module_enabled(u.outlet_id,p_module) then false
 when p_module not in('orders','purchase','extra-time','delta','summary','cigarettes','stock') then false
 when jsonb_typeof(u.permissions->'module_access'->p_module)='boolean' then (u.permissions->'module_access'->>p_module)::boolean
 else p_module in('orders','purchase','extra-time','cigarettes','stock') or (p_module='summary' and u.role in('Manager','Ops Manager')) end
 from public.users u where u.auth_user_id=auth.uid() and u.active limit 1),false)
$$;

-- Snapshot the closing timestamp on each new daily attendance row.
create or replace function private.attendance_close(p_outlet integer,p_day date) returns timestamptz
 language sql stable set search_path='' as $$
 select (p_day+case when attendance_close_time<time '04:00' then 1 else 0 end+attendance_close_time) at time zone coalesce(timezone,'Asia/Kolkata')
 from public.outlets where id=p_outlet
$$;
revoke all on function private.attendance_close(integer,date) from public,anon,authenticated;

create or replace function private.attendance_penalty(p_required integer,p_worked integer,p_arrival integer,p_flexible boolean,p_half boolean,p_grace integer)
 returns integer language sql immutable set search_path='' as $$
 select case when x<=p_grace then 0 else x end from
 (select greatest(0,(case when p_half then p_required/2 else p_required end)-p_worked,
 case when p_flexible then 0 else p_arrival end) x) s
$$;

-- Recompute only tracked attendance, at the final checkout. Breaks are gaps between sessions,
-- not the time after the last checkout. No session extends beyond the closing timestamp.
create or replace function private.complete_attendance(p_id integer,p_at timestamptz,p_auto boolean) returns void
 language plpgsql security definer set search_path='' as $$
declare a public.attendance;o public.outlets;v_end timestamptz;v_work integer;v_break integer;v_half boolean;v_approved_half boolean;v_penalty integer;
begin
 select * into a from public.attendance where id=p_id for update;
 if a.session_close_at is null or a.completed_at is not null then return;end if;
 select * into o from public.outlets where id=a.outlet_id;
 v_end:=least(p_at,a.session_close_at);
 update private.attendance_sessions set checked_out_at=v_end,checkout_type=case when p_auto then 'auto' else 'end' end
 where attendance_id=a.id and checked_out_at is null;
 select floor(coalesce(sum(extract(epoch from (checked_out_at-checked_in_at))),0)/60)::integer,
 greatest(0,floor(coalesce(extract(epoch from(max(checked_out_at)-min(checked_in_at)))-sum(extract(epoch from(checked_out_at-checked_in_at))),0)/60)::integer)
 into v_work,v_break from private.attendance_sessions where attendance_id=a.id;
 select exists(select 1 from public.leave_requests l where l.staff_id=a.staff_id and a.attendance_date between l.start_date and l.end_date and l.status='APPROVED' and upper(l.leave_type)='HALF_DAY') into v_approved_half;
 -- Retain the existing 240-minute half-day rule, applied to uncompensated duty time for flexible outlets.
 v_half:=coalesce(a.manual_half_day,false) or v_approved_half or (case when a.compensate_duty then greatest(0,a.required_duty_minutes-v_work) else a.arrival_late_mins end)>=coalesce(o.half_day_late_minutes,240);
 v_penalty:=private.attendance_penalty(a.required_duty_minutes,v_work,coalesce(a.arrival_late_mins,0),a.compensate_duty,v_half,coalesce(o.attendance_grace_minutes,15));
 update public.attendance set completed_at=v_end,auto_completed=p_auto,duty_minutes=v_work,break_minutes=v_break,
 late_mins=v_penalty,half_day=v_half,status=case when v_half then 'HalfDay' else 'Present' end where id=a.id;
end $$;
revoke all on function private.complete_attendance(integer,timestamptz,boolean) from public,anon,authenticated;

create or replace function private.close_due_attendance() returns integer language plpgsql security definer set search_path='' as $$
declare r record;n integer:=0;
begin
 for r in select id,session_close_at from public.attendance where session_close_at<=now() and completed_at is null order by id for update skip locked loop
  perform private.complete_attendance(r.id,r.session_close_at,true);n:=n+1;
 end loop;
 return n;
end $$;
revoke all on function private.close_due_attendance() from public,anon,authenticated;

create or replace function public.record_staff_photo_checkin(p_user_id uuid,p_photo_path text,p_duty_type text) returns public.attendance
 language plpgsql security definer set search_path='' as $$
declare u public.users;s public.staff;o public.outlets;a public.attendance;v_now timestamptz:=clock_timestamp();v_day date;v_shift time;v_close timestamptz;v_late integer;v_early boolean;
begin
 select * into u from public.users where id=p_user_id for update;
 if u.id is null or not u.active or u.deleted_at is not null or u.access_class='ADMIN' then raise exception 'Active employee required';end if;
 select * into s from public.staff where id=u.staff_id for update;
 if s.id is null or not s.active or s.outlet_id is distinct from u.outlet_id then raise exception 'Active staff link required';end if;
 select * into o from public.outlets where id=u.outlet_id;
 v_day:=public.get_effective_business_day(u.outlet_id,v_now);v_close:=private.attendance_close(u.outlet_id,v_day);
 if v_now>=v_close then raise exception 'The café day has closed';end if;
 if p_photo_path is null or p_photo_path not like s.id::text||'/'||v_day::text||'/%' or not exists(select 1 from storage.objects where bucket_id='attendance-photos' and name=p_photo_path) then raise exception 'Stored check-in photo required';end if;
 if p_duty_type not in('regular','catering') or p_duty_type is null then raise exception 'Invalid duty type';end if;
 select * into a from public.attendance where staff_id=s.id and attendance_date=v_day for update;
 if a.id is not null then
  if a.session_close_at is null then
   -- Same-day manual entries can attach their first photo under the old correction rules.
   if a.manual_entry and a.punch_time is not null and a.status in('Present','HalfDay') and not exists(select 1 from storage.objects where bucket_id='attendance-photos' and name=a.photo_url) then
    update public.attendance set photo_url=p_photo_path,photo_checkin_at=v_now where id=a.id returning * into a;return a;
   end if;
   raise exception 'Attendance already recorded before session tracking; contact admin';
  end if;
  if a.completed_at is not null or v_now>=a.session_close_at then raise exception 'Shift already completed';end if;
  if exists(select 1 from private.attendance_sessions where attendance_id=a.id and checked_out_at is null) then raise exception 'Already on duty';end if;
  if p_duty_type<>'regular' then raise exception 'Duty type is selected only on first check-in';end if;
 else
  v_shift:=private.resolve_staff_shift(s.id,v_day);
  v_early:=v_now<((v_day+v_shift) at time zone coalesce(o.timezone,'Asia/Kolkata'))-interval '30 minutes';
  if p_duty_type='catering' and not v_early then raise exception 'Catering duty is available only more than 30 minutes before shift';end if;
  v_late:=greatest(0,floor(extract(epoch from(v_now-((v_day+v_shift) at time zone coalesce(o.timezone,'Asia/Kolkata'))))/60)::integer);
  insert into public.attendance(attendance_date,outlet_id,staff_id,shift_start,punch_time,late_mins,half_day,status,photo_url,photo_checkin_at,session_close_at,required_duty_minutes,compensate_duty,duty_type,arrival_late_mins)
  values(v_day,u.outlet_id,s.id,v_shift,(v_now at time zone coalesce(o.timezone,'Asia/Kolkata'))::time,
  case when o.attendance_compensate or v_late<=coalesce(o.attendance_grace_minutes,15) then 0 else v_late end,
  not o.attendance_compensate and v_late>=coalesce(o.half_day_late_minutes,240),
  case when not o.attendance_compensate and v_late>=coalesce(o.half_day_late_minutes,240) then 'HalfDay' else 'Present' end,
  p_photo_path,v_now,v_close,o.attendance_duty_minutes,o.attendance_compensate,p_duty_type,v_late) returning * into a;
 end if;
 insert into private.attendance_sessions(attendance_id,checked_in_at,photo_path) values(a.id,v_now,p_photo_path);
 return a;
end $$;
revoke all on function public.record_staff_photo_checkin(uuid,text,text) from public,anon,authenticated;
grant execute on function public.record_staff_photo_checkin(uuid,text,text) to service_role;
create or replace function public.record_staff_photo_checkin(p_user_id uuid,p_photo_path text) returns public.attendance
 language sql security definer set search_path='' as $$select public.record_staff_photo_checkin(p_user_id,p_photo_path,'regular')$$;
revoke all on function public.record_staff_photo_checkin(uuid,text) from public,anon,authenticated;
grant execute on function public.record_staff_photo_checkin(uuid,text) to service_role;

create or replace function public.attendance_checkout(p_action text) returns jsonb
 language plpgsql security definer set search_path='' as $$
declare u public.users;a public.attendance;v_now timestamptz:=clock_timestamp();v_day date;
begin
 select * into u from public.users where auth_user_id=auth.uid() and active and deleted_at is null and access_class<>'ADMIN' for update;
 if u.id is null or not exists(select 1 from public.staff s where s.id=u.staff_id and s.active and s.outlet_id=u.outlet_id) then raise exception 'Active employee required';end if;
 if p_action not in('break','end') or p_action is null then raise exception 'Invalid checkout action';end if;
 v_day:=public.get_effective_business_day(u.outlet_id,v_now);
 select * into a from public.attendance where staff_id=u.staff_id and attendance_date=v_day and outlet_id=u.outlet_id for update;
 if a.id is null or a.session_close_at is null then raise exception 'No active duty session';end if;
 if a.completed_at is not null then raise exception 'Shift already completed';end if;
 if v_now>=a.session_close_at then perform private.complete_attendance(a.id,a.session_close_at,true);
 elsif p_action='end' then perform private.complete_attendance(a.id,v_now,false);
 else
  update private.attendance_sessions set checked_out_at=v_now,checkout_type='break' where attendance_id=a.id and checked_out_at is null;
  if not found then raise exception 'Already on a break';end if;
 end if;
 return jsonb_build_object('ok',true);
end $$;
revoke all on function public.attendance_checkout(text) from public,anon;
grant execute on function public.attendance_checkout(text) to authenticated;

create or replace function public.get_photo_checkin_status() returns jsonb
 language plpgsql stable security definer set search_path='' as $$
declare u public.users;o public.outlets;a public.attendance;v_day date;v_shift time;v_close timestamptz;v_state text;
begin
 select * into u from public.users where auth_user_id=auth.uid() and active and deleted_at is null;
 if u.id is null then raise exception 'Authenticated account required' using errcode='42501';end if;
 if u.access_class='ADMIN' then return jsonb_build_object('required',false,'checked_in',true);end if;
 select * into o from public.outlets where id=u.outlet_id;
 v_day:=public.get_effective_business_day(u.outlet_id,now());v_shift:=private.resolve_staff_shift(u.staff_id,v_day);
 select * into a from public.attendance where staff_id=u.staff_id and attendance_date=v_day;
 v_close:=coalesce(a.session_close_at,private.attendance_close(u.outlet_id,v_day));
 v_state:=case when now()>=v_close or a.completed_at is not null then 'completed' when a.session_close_at is not null then
 case when exists(select 1 from private.attendance_sessions where attendance_id=a.id and checked_out_at is null) then 'on_duty' else 'break' end
 when private.has_photo_checkin(u.id) then 'legacy' else 'not_in' end;
 return jsonb_build_object('required',true,'checked_in',private.has_photo_checkin(u.id),'business_date',v_day,
 'shift_start',v_shift,'punch_time',a.punch_time,'state',v_state,'close_at',v_close,'early_option',v_state='not_in' and now()<((v_day+v_shift) at time zone coalesce(o.timezone,'Asia/Kolkata'))-interval '30 minutes');
end $$;

create or replace function public.get_attendance_sessions(p_outlet_id integer,p_staff_id integer,p_start date,p_end date) returns jsonb
 language plpgsql security definer set search_path='' as $$
declare u public.users;
begin
 select * into u from public.users where auth_user_id=auth.uid() and active and deleted_at is null;
 if u.id is null or not private.can_operate_outlet(p_outlet_id) or (u.access_class<>'ADMIN' and u.role not in('Manager','Ops Manager') and (p_staff_id is null or p_staff_id<>u.staff_id)) then raise exception 'Attendance access denied' using errcode='42501';end if;
 if p_start is null or p_end is null or p_end<p_start or p_end-p_start>62 then raise exception 'Invalid attendance range';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'staff_id',a.staff_id,'date',a.attendance_date,'duty_type',a.duty_type,
 'required_minutes',a.required_duty_minutes,'worked_minutes',a.duty_minutes,'break_minutes',a.break_minutes,'arrival_late_mins',a.arrival_late_mins,'penalty_minutes',a.late_mins,
 'completed_at',a.completed_at,'close_at',a.session_close_at,'auto_completed',a.auto_completed,'half_day',a.half_day,
 'eligible_minutes',case when a.completed_at is not null then greatest(0,a.duty_minutes-a.required_duty_minutes) else null end,
 'state',case when a.completed_at is not null then 'completed' when exists(select 1 from private.attendance_sessions x where x.attendance_id=a.id and x.checked_out_at is null) then 'on_duty' else 'break' end,
 'sessions',(select jsonb_agg(to_jsonb(x) order by checked_in_at) from private.attendance_sessions x where x.attendance_id=a.id),
 'overtime',case when u.access_class='ADMIN' or u.staff_id=a.staff_id then (select to_jsonb(ot) from private.attendance_overtime ot where ot.attendance_id=a.id) else null end)
 order by a.attendance_date,a.staff_id) from public.attendance a
 where a.outlet_id=p_outlet_id and a.attendance_date between p_start and p_end and (p_staff_id is null or a.staff_id=p_staff_id) and a.session_close_at is not null),'[]'::jsonb);
end $$;
revoke all on function public.get_attendance_sessions(integer,integer,date,date) from public,anon;
grant execute on function public.get_attendance_sessions(integer,integer,date,date) to authenticated;

create or replace function public.pay_attendance_overtime(p_attendance_id integer,p_minutes integer,p_hourly_rate numeric,p_mode text) returns jsonb
 language plpgsql security definer set search_path='' as $$
declare u public.users;a public.attendance;v_amount numeric;v_payment private.attendance_overtime;
begin
 select * into u from public.users where auth_user_id=auth.uid() and active and deleted_at is null and access_class='ADMIN';
 select * into a from public.attendance where id=p_attendance_id for update;
 if u.id is null or a.id is null or not private.can_operate_outlet(a.outlet_id) then raise exception 'Admin access required' using errcode='42501';end if;
 if a.completed_at is null then raise exception 'Complete checkout first';end if;
 if exists(select 1 from private.attendance_overtime where attendance_id=a.id) then raise exception 'Overtime already paid';end if;
 if p_minutes is null or p_minutes<=0 or p_minutes>greatest(0,a.duty_minutes-a.required_duty_minutes) then raise exception 'Approved minutes must not exceed eligible overtime';end if;
 if p_hourly_rate is null or p_hourly_rate<=0 or p_hourly_rate>100000 or p_hourly_rate<>round(p_hourly_rate,2) or p_mode not in('Cash','UPI') or p_mode is null then raise exception 'Enter a valid hourly rate and payment method';end if;
 if p_mode='Cash' and exists(select 1 from public.daily_summaries ds where ds.outlet_id=a.outlet_id and ds.business_date=a.attendance_date and ds.is_closed) then raise exception 'Reopen the daily summary before recording cash overtime';end if;
 v_amount:=round(p_minutes*p_hourly_rate/60,2);
 insert into private.attendance_overtime(attendance_id,approved_minutes,hourly_rate,amount,mode,paid_by)
 values(a.id,p_minutes,p_hourly_rate,v_amount,p_mode,u.id) returning * into v_payment;
 update public.daily_summaries ds set expected_cash=private.expected_cash(ds.id),short_excess=ds.physical_cash-private.expected_cash(ds.id)
 where ds.outlet_id=a.outlet_id and ds.business_date=a.attendance_date and not ds.is_closed;
 return to_jsonb(v_payment);
end $$;
revoke all on function public.pay_attendance_overtime(integer,integer,numeric,text) from public,anon;
grant execute on function public.pay_attendance_overtime(integer,integer,numeric,text) to authenticated;


-- New session photos are visible only to the employee, outlet managers, or scoped admins.
create or replace function private.admin_scope_attendance_photo(p_name text) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.users u join public.attendance a on
  (a.photo_url=p_name or exists(select 1 from private.attendance_sessions x where x.attendance_id=a.id and x.photo_path=p_name))
 where u.auth_user_id=auth.uid() and u.active and u.deleted_at is null and
 (u.staff_id=a.staff_id or (u.access_class='ADMIN' and private.admin_scope_allows(a.outlet_id)) or
 (u.role in('Manager','Ops Manager') and u.outlet_id=a.outlet_id)));
$$;

-- A separate daily payout record; never write it to salary records or payroll OT credit.
create or replace function public.get_summary_overtime(p_outlet_id integer,p_business_date date) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if not private.can_use_summary(p_outlet_id) or not private.outlet_module_enabled(p_outlet_id,'summary') then raise exception 'Summary access denied';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('staff_id',a.staff_id,'staff_name',s.name,'amount',t.amount,'mode',t.mode,'attendance_id',a.id))
 from private.attendance_overtime t join public.attendance a on a.id=t.attendance_id join public.staff s on s.id=a.staff_id
 where a.outlet_id=p_outlet_id and a.attendance_date=p_business_date),'[]'::jsonb);
end $$;
revoke all on function public.get_summary_overtime(integer,date) from public,anon;
grant execute on function public.get_summary_overtime(integer,date) to authenticated;

-- Keep outlet switches independent of per-person permissions. RLS protects direct API reads;
-- RPCs below also check the target outlet rather than only the caller's role.
create policy outlet_module_switch on public.purchases as restrictive for all to authenticated using (private.outlet_module_enabled(outlet_id,'purchase')) with check (private.outlet_module_enabled(outlet_id,'purchase'));
create policy outlet_module_switch on public.purchase_orders as restrictive for all to authenticated using (private.outlet_module_enabled(outlet_id,'orders')) with check (private.outlet_module_enabled(outlet_id,'orders'));
create policy outlet_module_switch on public.stocktakes as restrictive for all to authenticated using (private.outlet_module_enabled(outlet_id,'stock')) with check (private.outlet_module_enabled(outlet_id,'stock'));
create policy outlet_module_switch on public.stocktake_lines as restrictive for all to authenticated using ((stocktake_id in(select id from public.stocktakes s where private.outlet_module_enabled(s.outlet_id,'stock')))) with check ((stocktake_id in(select id from public.stocktakes s where private.outlet_module_enabled(s.outlet_id,'stock'))));
create policy outlet_module_switch on public.inventory_entries as restrictive for all to authenticated using ((private.outlet_module_enabled(outlet_id,'stock') or private.outlet_module_enabled(outlet_id,'delta'))) with check ((private.outlet_module_enabled(outlet_id,'stock') or private.outlet_module_enabled(outlet_id,'delta')));
create policy outlet_module_switch on public.stock_movements as restrictive for all to authenticated using (private.outlet_module_enabled(outlet_id,'stock')) with check (private.outlet_module_enabled(outlet_id,'stock'));
create policy outlet_module_switch on public.cigarette_days as restrictive for all to authenticated using (private.outlet_module_enabled(outlet_id,'cigarettes')) with check (private.outlet_module_enabled(outlet_id,'cigarettes'));
create policy outlet_module_switch on public.cigarette_adjustments as restrictive for all to authenticated using (private.outlet_module_enabled(outlet_id,'cigarettes')) with check (private.outlet_module_enabled(outlet_id,'cigarettes'));
create policy outlet_module_switch on public.cigarette_audit as restrictive for all to authenticated using (private.outlet_module_enabled(outlet_id,'cigarettes')) with check (private.outlet_module_enabled(outlet_id,'cigarettes'));
create policy outlet_module_switch on public.cigarette_losses as restrictive for all to authenticated using (private.outlet_module_enabled(outlet_id,'cigarettes')) with check (private.outlet_module_enabled(outlet_id,'cigarettes'));
create policy outlet_module_switch on public.cigarette_price_codes as restrictive for all to authenticated using (private.outlet_module_enabled(outlet_id,'cigarettes')) with check (private.outlet_module_enabled(outlet_id,'cigarettes'));
create policy outlet_module_switch on public.daily_summaries as restrictive for all to authenticated using (private.outlet_module_enabled(outlet_id,'summary')) with check (private.outlet_module_enabled(outlet_id,'summary'));
create policy outlet_module_switch on public.purchase_order_items as restrictive for all to authenticated using ((purchase_order_id in(select id from public.purchase_orders p where private.outlet_module_enabled(p.outlet_id,'orders')))) with check ((purchase_order_id in(select id from public.purchase_orders p where private.outlet_module_enabled(p.outlet_id,'orders'))));

create policy outlet_transfer_switch on public.extra_time_requests as restrictive for insert to authenticated
with check(private.outlet_module_enabled(request_outlet_id,'extra-time') and private.outlet_module_enabled(source_outlet_id,'extra-time'));
create policy outlet_transfer_update_switch on public.extra_time_requests as restrictive for update to authenticated
using(private.outlet_module_enabled(request_outlet_id,'extra-time') or private.outlet_module_enabled(source_outlet_id,'extra-time'))
with check(private.outlet_module_enabled(request_outlet_id,'extra-time') or private.outlet_module_enabled(source_outlet_id,'extra-time'));

CREATE OR REPLACE FUNCTION public.create_low_stock_purchase_order(p_outlet_id integer, p_vendor_id integer, p_user_id uuid)
 RETURNS character varying
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_date date;v_id varchar;v_count int;
begin
 if not (private.outlet_module_enabled(p_outlet_id::integer,'orders')) then raise exception 'Module disabled for this café' using errcode='42501';end if;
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
 if not (private.outlet_module_enabled(p_outlet_id::integer,'orders')) then raise exception 'Module disabled for this café' using errcode='42501';end if;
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
 if not (private.outlet_module_enabled(p_outlet_id::integer,'extra-time')) then raise exception 'Module disabled for this café' using errcode='42501';end if;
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
 if not (private.outlet_module_enabled(p_outlet_id::integer,'extra-time')) then raise exception 'Module disabled for this café' using errcode='42501';end if;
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

CREATE OR REPLACE FUNCTION public.save_monthly_stocktake(p_outlet_id bigint, p_business_date date, p_user_id uuid, p_entries jsonb)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_location bigint;v_take bigint;e jsonb;
begin
 if not (private.outlet_module_enabled(p_outlet_id::integer,'stock')) then raise exception 'Module disabled for this café' using errcode='42501';end if;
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
 if not (private.outlet_module_enabled(p_outlet_id::integer,'stock')) then raise exception 'Module disabled for this café' using errcode='42501';end if;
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
 if not (private.outlet_module_enabled(p_outlet_id::integer,'stock')) then raise exception 'Module disabled for this café' using errcode='42501';end if;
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

CREATE OR REPLACE FUNCTION public.close_stock_day(p_outlet_id integer, p_business_date date, p_user_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_admin boolean;
begin
 if not (private.outlet_module_enabled(p_outlet_id::integer,'stock')) then raise exception 'Module disabled for this café' using errcode='42501';end if;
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

CREATE OR REPLACE FUNCTION public.get_stock_purchase_quantities(p_outlet_id integer, p_business_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_rows jsonb;
begin
 if not (private.outlet_module_enabled(p_outlet_id::integer,'stock')) then raise exception 'Module disabled for this café' using errcode='42501';end if;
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

CREATE OR REPLACE FUNCTION private.cigarette_action(p_outlet_id integer, p_date date, p_action text, p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid:=private.actor_id();v public.cigarette_days;w jsonb;entries jsonb;e jsonb;r jsonb;report jsonb;
 item public.items;prof public.cigarette_profiles;vendor public.vendors;dest integer;n numeric;price numeric;qty numeric;pk numeric;pack_entries jsonb;
 tid uuid;loc bigint;take_id bigint;previous jsonb;requested uuid;cat integer;v_brand_name text;pack integer;
begin
 if not (private.outlet_module_enabled(p_outlet_id::integer,'cigarettes')) then raise exception 'Module disabled for this café' using errcode='42501';end if;
 perform private.require_module_access('cigarettes');
 if auth.uid() is null or a is null or not private.can_operate_outlet(p_outlet_id) then raise exception 'Outlet access denied' using errcode='42501';end if;
 if p_date is null or p_date>public.get_effective_business_day(p_outlet_id,now()) then raise exception 'Invalid business date';end if;
 perform pg_advisory_xact_lock(hashtextextended('cigarettes:'||p_outlet_id||':'||p_date,0));
 select * into v from public.cigarette_days where outlet_id=p_outlet_id and business_date=p_date;
 if p_action='reopen' then
 if not private.is_admin() or length(trim(coalesce(p_payload->>'reason','')))<3 then raise exception 'Owner access and correction reason required';end if;
 if exists(select 1 from public.cigarette_days where outlet_id=p_outlet_id and business_date>p_date and closed_at is not null) then raise exception 'Later days are closed; reopen them first, newest first';end if;
 previous:=to_jsonb(v);update public.cigarette_days set closed_at=null,closed_by=null where outlet_id=p_outlet_id and business_date=p_date;
 elsif p_action='settings' then
 if not private.is_admin() then raise exception 'Owner access required';end if;
 select * into prof from public.cigarette_profiles where item_id=p_payload->>'item_id';if not found then raise exception 'Brand not found';end if;
 if not exists(select 1 from public.outlet_items where outlet_id=p_outlet_id and item_id=prof.item_id and active) then raise exception 'Brand not found at this café';end if;
 price:=nullif(p_payload->>'pos_price','')::numeric;
 if p_payload ? 'pos_price' and (price is null or price<=0 or price>10000) then raise exception 'Enter SK price';end if;
 pk:=nullif(p_payload->>'pack_price','')::numeric;
 if p_payload ? 'pack_price' and (pk is null or pk not in(0,140,260,400,450)) then raise exception 'Set PK140, PK260, PK400 or PK450';end if;
 if not (p_payload ? 'pos_price' or p_payload ? 'pack_price') then raise exception 'Set an SK or PK category';end if;
 previous:=(select to_jsonb(oi) from public.outlet_items oi where outlet_id=p_outlet_id and item_id=prof.item_id);
 update public.outlet_items set cigarette_pos_price=case when p_payload ? 'pos_price' then price else cigarette_pos_price end,
 cigarette_pack_price=case when p_payload ? 'pack_price' then pk else cigarette_pack_price end where outlet_id=p_outlet_id and item_id=prof.item_id;
 else
 if v.closed_at is not null and p_action<>'order' then raise exception 'Day is closed. Owner must reopen it before corrections';end if;
 -- Past movements cannot invalidate a later confirmed opening balance.
 if p_action<>'order' and exists(select 1 from public.cigarette_days where outlet_id=p_outlet_id and business_date>p_date and closed_at is not null) then raise exception 'A later day is closed; owner must reopen later days before changing this day';end if;
 w:=private.cigarette_workspace(p_outlet_id,p_date);
 if p_action='sales' then
 entries:=p_payload->'entries';
 if entries is null or jsonb_typeof(entries)<>'array' or jsonb_array_length(entries)=0 then raise exception 'Enter POS sales for each SK group';end if;
 if (select count(*) from jsonb_array_elements(entries))<>(select count(distinct (value->>'price')::numeric) from jsonb_array_elements(entries)) then raise exception 'Duplicate SK group';end if;
 for e in select value from jsonb_array_elements(entries) loop
 price:=(e->>'price')::numeric;qty:=(e->>'pieces')::numeric;n:=(e->>'amount')::numeric;
 if price is null or price<=0 or price>10000 or qty is null or qty<0 or qty<>trunc(qty) or qty>1000000 or n is null or n<0 or n>1000000000 then raise exception 'Invalid POS sale';end if;
 end loop;
 if exists(select 1 from (select distinct (value->>'pos_price')::numeric price from jsonb_array_elements(w->'items') where value->>'pos_price' is not null union select unnest(array[10,15,20,25,28,30]::numeric[])) g where not exists(select 1 from jsonb_array_elements(entries)z where (z->>'price')::numeric=g.price)) then raise exception 'Record every SK group; enter zero if none sold';end if;
 pack_entries:=p_payload->'pack_entries';
 if pack_entries is null or jsonb_typeof(pack_entries)<>'array' or jsonb_array_length(pack_entries)<>4 then raise exception 'Record every PK group; enter zero if none sold';end if;
 if (select count(*) from jsonb_array_elements(pack_entries))<>(select count(distinct (value->>'price')::numeric) from jsonb_array_elements(pack_entries)) then raise exception 'Duplicate PK group';end if;
 for e in select value from jsonb_array_elements(pack_entries) loop
 pk:=(e->>'price')::numeric;if p_action in('order','purchase') and e ? 'pieces_per_pack' and (nullif(e->>'pieces_per_pack','') is null or (e->>'pieces_per_pack')::numeric not between 1 and 100 or (e->>'pieces_per_pack')::numeric<>trunc((e->>'pieces_per_pack')::numeric)) then raise exception 'Enter whole pieces per pack (1–100)';end if;
 qty:=(e->>'packs')::numeric;n:=(e->>'amount')::numeric;
 if pk is null or pk not in(140,260,400,450) or qty is null or qty<0 or qty<>trunc(qty) or qty>1000000 or n is null or n<0 or n>1000000000 then raise exception 'Invalid PK sale: enter whole packs';end if;
 end loop;
 previous:=jsonb_build_object('sales',v.sales,'pack_sales',v.pack_sales);
 insert into public.cigarette_days(outlet_id,business_date,sales,pack_sales) values(p_outlet_id,p_date,entries,pack_entries)
 on conflict(outlet_id,business_date) do update set sales=excluded.sales,pack_sales=excluded.pack_sales;
 elsif p_action='purchase' or p_action='order' then
 select * into vendor from public.vendors where id=(p_payload->>'vendor_id')::integer;
 if not found or not exists(select 1 from jsonb_array_elements(w->'vendors')x where (x->>'id')::integer=vendor.id) then raise exception 'Wrong cigarette vendor for this café';end if;
 entries:=p_payload->'entries';requested:=(p_payload->>'request_id')::uuid;
 if requested is null then raise exception 'Request identifier required';end if;
 if exists(select 1 from public.cigarette_audit where id=requested and (outlet_id<>p_outlet_id or action<>p_action or payload->'input'<>p_payload)) then raise exception 'Request identifier reused with different data';end if;
 if exists(select 1 from public.cigarette_audit where id=requested and outlet_id=p_outlet_id and action=p_action) then return jsonb_build_object('saved',true,'duplicate',true);end if;
 if entries is null or jsonb_typeof(entries)<>'array' or jsonb_array_length(entries) not between 1 and 100 then raise exception 'Choose brands and enter packs';end if;
 if (select count(*) from jsonb_array_elements(entries))<>(select count(distinct value->>'item_id') from jsonb_array_elements(entries)) then raise exception 'Duplicate brand';end if;
 for e in select value from jsonb_array_elements(entries) loop
 if p_action in('order','purchase') and e ? 'pieces_per_pack' and (nullif(e->>'pieces_per_pack','') is null or (e->>'pieces_per_pack')::numeric not between 1 and 100 or (e->>'pieces_per_pack')::numeric<>trunc((e->>'pieces_per_pack')::numeric)) then raise exception 'Enter whole pieces per pack (1–100)';end if;
 qty:=(e->>'packs')::numeric;n:=(e->>'amount')::numeric;
 if qty is null or qty<=0 or qty<>trunc(qty) or qty>1000000 or (p_action='purchase' and (n is null or n<=0 or n>1000000000)) then raise exception 'Enter whole packs and purchase amount';end if;
 if not exists(select 1 from jsonb_array_elements(w->'items')x where x->>'item_id'=e->>'item_id' and (x->>'vendor_id')::integer=vendor.id) then raise exception 'Brand does not belong to this vendor';end if;
 if p_action='purchase' then
 price:=(e->>'pos_price')::numeric;
 if price is null or price<=0 or price>10000 then raise exception 'Set the SK category for every purchased brand';end if;
 pk:=nullif(e->>'pack_price','')::numeric;
 if pk is null or pk not in(0,140,260,400,450) then raise exception 'Set the PK category for every purchased brand';end if;
 update public.outlet_items set cigarette_pos_price=price,cigarette_pack_price=pk where outlet_id=p_outlet_id and item_id=e->>'item_id';
 select * into prof from public.cigarette_profiles where item_id=e->>'item_id';
 insert into public.purchases(id,business_date,outlet_id,user_id,vendor_id,vendor_name,item_id,qty,unit,purchase_unit,base_qty,invoice_amount,entry_type,receipt_status)
 values('PUR-'||gen_random_uuid(),p_date,p_outlet_id,a,vendor.id,vendor.name,e->>'item_id',qty,'Pack','Pack',qty*coalesce((e->>'pieces_per_pack')::integer,(select (x->>'pieces_per_pack')::integer from jsonb_array_elements(w->'items')x where x->>'item_id'=e->>'item_id')),n,'item','RECEIVED');
 elsif e->>'pack_price' is not null then
 pk:=(e->>'pack_price')::numeric;
 if pk not in(0,140,260,400,450) then raise exception 'Set PK140, PK260, PK400 or PK450';end if;
 update public.outlet_items set cigarette_pack_price=pk where outlet_id=p_outlet_id and item_id=e->>'item_id';
 end if;end loop;
 elsif p_action='close' then
 if v.sales is null or v.pack_sales is null then raise exception 'Save SK and PK POS sales before closing stock';end if;
 entries:=p_payload->'entries';
 if entries is null or jsonb_typeof(entries)<>'array' or jsonb_array_length(entries)<>jsonb_array_length(w->'items') or jsonb_array_length(entries)=0 then raise exception 'Count every cigarette brand';end if;
 if (select count(*) from jsonb_array_elements(entries))<>(select count(distinct value->>'item_id') from jsonb_array_elements(entries)) then raise exception 'Duplicate brand';end if;
 for e in select value from jsonb_array_elements(entries) loop
 qty:=(e->>'pieces')::numeric;
 if qty is null or qty<0 or qty<>trunc(qty) or qty>10000000 or not exists(select 1 from jsonb_array_elements(w->'items') x where x->>'item_id'=e->>'item_id') then raise exception 'Invalid brand count';end if;end loop;
 -- Freeze mappings and inputs with the close. No brand-wise sales are invented.
 select jsonb_build_object('brands',coalesce(jsonb_agg(x),'[]'),'sales',v.sales,'pack_sales',v.pack_sales) into report from (
 select row||jsonb_build_object('closing',(select (z->>'pieces')::numeric from jsonb_array_elements(entries)z where z->>'item_id'=row->>'item_id')) x from jsonb_array_elements(w->'items')row)t;
 previous:=to_jsonb(v);
 insert into public.cigarette_days(outlet_id,business_date,closing,report,closed_at,closed_by) values(p_outlet_id,p_date,entries,report,now(),a)
 on conflict(outlet_id,business_date) do update set closing=excluded.closing,report=excluded.report,closed_at=excluded.closed_at,closed_by=excluded.closed_by;
 select id into loc from public.stock_locations where outlet_id=p_outlet_id and is_default limit 1;
 insert into public.stocktakes(outlet_id,location_id,business_date,stocktake_type,status,started_by,submitted_by,submitted_at)
 values(p_outlet_id,loc,p_date,'CONTROLLED','SUBMITTED',a,a,now()) returning id into take_id;
 for e in select value from jsonb_array_elements(entries) loop
 insert into public.stocktake_lines(stocktake_id,item_id,counted_quantity_base,display_quantity,display_unit,note) values(take_id,e->>'item_id',(e->>'pieces')::numeric,(e->>'pieces')::numeric,'Pc','Cigarettes daily close');end loop;
 elsif p_action='adjust' then
 if not private.is_admin() and not private.is_manager() then raise exception 'Manager or owner approval required';end if;
 qty:=(p_payload->>'pieces')::numeric;
 if qty is null or qty=0 or qty<>trunc(qty) or abs(qty)>1000000 or length(trim(coalesce(p_payload->>'reason','')))<3 then raise exception 'Enter signed pieces and reason';end if;
 if not exists(select 1 from jsonb_array_elements(w->'items') x where x->>'item_id'=p_payload->>'item_id') then raise exception 'Brand not found';end if;
 insert into public.cigarette_adjustments(outlet_id,business_date,item_id,pieces,reason,approved_by) values(p_outlet_id,p_date,p_payload->>'item_id',qty,p_payload->>'reason',a);
 elsif p_action='dispatch' then
 dest:=(p_payload->>'destination')::integer;qty:=(p_payload->>'pieces')::numeric;
 if dest is null or dest=p_outlet_id or qty is null or qty<=0 or qty<>trunc(qty) or qty>1000000 or not exists(select 1 from jsonb_array_elements(w->'outlets')x where (x->>'id')::integer=dest) then raise exception 'Check destination and pieces';end if;
 if not exists(select 1 from jsonb_array_elements(w->'items') x where x->>'item_id'=p_payload->>'item_id') or not exists(select 1 from public.outlet_items oi where outlet_id=dest and item_id=p_payload->>'item_id' and active) then raise exception 'Brand unavailable at destination';end if;
 insert into public.cigarette_transfers(source_outlet,destination_outlet,item_id,pieces,dispatch_date,dispatched_by) values(p_outlet_id,dest,p_payload->>'item_id',qty,p_date,a) returning id into tid;
 p_payload:=p_payload||jsonb_build_object('transfer_id',tid);
 elsif p_action='receive' then
 tid:=(p_payload->>'transfer_id')::uuid;
 perform 1 from public.cigarette_transfers where id=tid and destination_outlet=p_outlet_id and dispatch_date<=p_date and received_at is null for update;
 if not found then raise exception 'Transfer already received or unavailable';end if;
 update public.cigarette_transfers set received_date=p_date,received_at=now(),received_by=a where id=tid;
 elsif p_action='add' then
 v_brand_name:=regexp_replace(trim(p_payload->>'name'),'\s+',' ','g');pack:=(p_payload->>'pack')::integer;
 pk:=nullif(p_payload->>'pack_price','')::numeric;
 if (pk is null and coalesce(p_payload->>'source','')<>'orders') or (pk is not null and pk not in(0,140,260,400,450)) then raise exception 'Set the PK category for this brand';end if;
 select * into vendor from public.vendors where id=(p_payload->>'vendor_id')::integer;
 if v_brand_name is null or length(v_brand_name) not between 1 and 150 or pack is null or pack not between 1 and 100 or not exists(select 1 from jsonb_array_elements(w->'vendors')x where (x->>'id')::integer=vendor.id) then raise exception 'Enter brand, pack size and permitted vendor';end if;
 perform pg_advisory_xact_lock(hashtextextended('cigarette-brand:'||lower(v_brand_name),0));
 select i.* into item from public.items i join public.cigarette_profiles c on c.item_id=i.id where lower(regexp_replace(trim(i.name),'\s+',' ','g'))=lower(v_brand_name) limit 1;
 if found then
 select * into prof from public.cigarette_profiles where item_id=item.id;
 if not item.active or not prof.active or prof.pieces_per_pack<>pack then raise exception 'Existing brand is inactive or has a different pack size';end if;
 else
 select i.category_id into cat from public.items i join public.cigarette_profiles c on c.item_id=i.id limit 1;
 if cat is null then raise exception 'Cigarette category missing';end if;
 insert into public.items(id,name,category_id,vendor_id,unit,pack_size) values('CIG-'||gen_random_uuid(),v_brand_name,cat,vendor.id,'Pc',pack::text) returning * into item;
 insert into public.cigarette_profiles(item_id,pieces_per_pack,active) values(item.id,pack,true);
 end if;
 insert into public.outlet_items(outlet_id,item_id,active,stock_unit,count_cycle,order_strategy,preferred_vendor_id) values(p_outlet_id,item.id,true,'Pc','CONTROLLED','CONTROLLED',vendor.id) on conflict(outlet_id,item_id) do nothing;
 if not exists(select 1 from public.outlet_items where outlet_id=p_outlet_id and item_id=item.id and active and preferred_vendor_id=vendor.id) then raise exception 'Brand already assigned to another vendor at this café';end if;
 if pk is not null then update public.outlet_items set cigarette_pack_price=pk where outlet_id=p_outlet_id and item_id=item.id;end if;
 else raise exception 'Unknown cigarette action';end if;
 end if;
 insert into public.cigarette_audit(id,outlet_id,business_date,action,actor_id,payload)
 values(coalesce(requested,gen_random_uuid()),p_outlet_id,p_date,p_action,a,jsonb_build_object('input',p_payload,'previous',previous));
 return jsonb_build_object('saved',true);
end $function$;

CREATE OR REPLACE FUNCTION private.cigarette_workspace(p_outlet_id integer, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_rows jsonb;v_day public.cigarette_days;
begin
 if not (private.outlet_module_enabled(p_outlet_id::integer,'cigarettes')) then raise exception 'Module disabled for this café' using errcode='42501';end if;
 perform private.require_module_access('cigarettes');
 if auth.uid() is null or not private.can_operate_outlet(p_outlet_id) then raise exception 'Outlet access denied' using errcode='42501';end if;
 select * into v_day from public.cigarette_days where outlet_id=p_outlet_id and business_date=p_date;
 select coalesce(jsonb_agg(to_jsonb(r) order by r.vendor_name,r.item_name),'[]') into v_rows from (
 select i.id item_id,i.name item_name,coalesce((select (p.base_qty/p.qty)::integer from public.purchases p where p.outlet_id=p_outlet_id and p.item_id=i.id and p.business_date<=p_date and p.entry_type='item' and lower(p.unit)='pack' and p.qty>0 and p.base_qty>0 order by p.business_date desc,p.created_at desc,p.id desc limit 1),c.pieces_per_pack) pieces_per_pack,coalesce((select (entry->>'pieces_per_pack')::integer from public.cigarette_audit a cross join lateral jsonb_array_elements(a.payload->'input'->'entries') entry where a.outlet_id=p_outlet_id and a.business_date<=p_date and a.action='order' and entry->>'item_id'=i.id and entry->>'pieces_per_pack' is not null order by a.business_date desc,a.created_at desc limit 1),coalesce((select (p.base_qty/p.qty)::integer from public.purchases p where p.outlet_id=p_outlet_id and p.item_id=i.id and p.business_date<=p_date and p.entry_type='item' and lower(p.unit)='pack' and p.qty>0 and p.base_qty>0 order by p.business_date desc,p.created_at desc,p.id desc limit 1),c.pieces_per_pack)) order_pack_size,coalesce(oi.cigarette_pos_price,c.pos_price) pos_price,oi.cigarette_pack_price pack_price,
 coalesce(oi.preferred_vendor_id,i.vendor_id) vendor_id,v.name vendor_name,
 coalesce(oi.target_stock,i.reorder_qty,0) target_stock,
 prev.last_count opening,prev.last_count_date opening_date,
 cur.last_count last_count,cur.last_count_date last_count_date,
 coalesce((select sum(case when lower(p.unit)='pack' then coalesce(p.base_qty,p.qty*c.pieces_per_pack) when lower(p.unit) in('pc','piece','pieces') then p.qty else p.base_qty end)
 from public.purchases p where p.outlet_id=p_outlet_id and p.item_id=i.id and p.business_date=p_date and p.entry_type='item'),0) purchased,
 (select case when lower(p.unit)='pack' then p.invoice_amount/nullif(coalesce(p.base_qty,p.qty*c.pieces_per_pack),0) when lower(p.unit) in('pc','piece','pieces') then p.invoice_amount/p.qty else p.invoice_amount/nullif(p.base_qty,0) end
 from public.purchases p where p.outlet_id=p_outlet_id and p.item_id=i.id and p.entry_type='item' and p.qty>0 and p.invoice_amount>0 and p.business_date<=p_date order by p.business_date desc,p.created_at desc,p.id desc limit 1) cost_per_piece,
 coalesce((select sum(t.pieces) from public.cigarette_transfers t where t.destination_outlet=p_outlet_id and t.item_id=i.id and t.received_date=p_date),0) transfer_in,
 coalesce((select sum(t.pieces) from public.cigarette_transfers t where t.source_outlet=p_outlet_id and t.item_id=i.id and t.dispatch_date=p_date),0) transfer_out,
 coalesce((select sum(a.pieces) from public.cigarette_adjustments a where a.outlet_id=p_outlet_id and a.item_id=i.id and a.business_date=p_date),0) adjustment
 from public.outlet_items oi join public.items i on i.id=oi.item_id join public.cigarette_profiles c on c.item_id=i.id
 join public.vendors v on v.id=coalesce(oi.preferred_vendor_id,i.vendor_id)
 left join public.get_tonights_stock(p_outlet_id::bigint,p_date-1) prev on prev.item_id=i.id
 left join public.get_tonights_stock(p_outlet_id::bigint,p_date) cur on cur.item_id=i.id
 where oi.outlet_id=p_outlet_id and oi.active and i.active and c.active
 )r;
 return jsonb_build_object('items',v_rows,'day',case when v_day.outlet_id is null then null else to_jsonb(v_day) end,
 'vendors',(select coalesce(jsonb_agg(jsonb_build_object('id',v.id,'name',v.name) order by v.name),'[]') from public.vendors v where
 (lower(v.name)='kini' and exists(select 1 from public.outlets where id=p_outlet_id and lower(name)='teapot')) or
 (lower(v.name) in('itc','advance') and exists(select 1 from public.outlets where id=p_outlet_id and lower(regexp_replace(name,'[^a-zA-Z]','','g'))='chaicafe'))),
 'purchases',(select coalesce(jsonb_agg(to_jsonb(r)),'[]') from (select p.id,p.vendor_name,p.qty,p.unit,p.invoice_amount,case when lower(p.unit)='pack' then coalesce(p.base_qty/nullif(p.qty,0),c.pieces_per_pack) end pieces_per_pack,i.name item_name from public.purchases p join public.items i on i.id=p.item_id join public.cigarette_profiles c on c.item_id=i.id where p.outlet_id=p_outlet_id and p.business_date=p_date order by p.created_at desc limit 100)r),
 'history',(select coalesce(jsonb_agg(to_jsonb(r)),'[]') from (select business_date,closed_at,report from public.cigarette_days where outlet_id=p_outlet_id and business_date<=p_date and closed_at is not null order by business_date desc limit 30)r),
 'audit',(select coalesce(jsonb_agg(to_jsonb(r)),'[]') from (select a.action,a.payload,a.created_at,u.name actor_name from public.cigarette_audit a left join public.users u on u.id=a.actor_id where a.outlet_id=p_outlet_id and a.business_date=p_date order by a.created_at desc)r),
 'transfers',(select coalesce(jsonb_agg(to_jsonb(r)),'[]') from (select t.*,i.name item_name,o.name source_name,d.name destination_name from public.cigarette_transfers t join public.items i on i.id=t.item_id join public.outlets o on o.id=t.source_outlet join public.outlets d on d.id=t.destination_outlet where (source_outlet=p_outlet_id or destination_outlet=p_outlet_id) and (received_at is null or received_date=p_date or dispatch_date=p_date) order by dispatched_at desc limit 100)r),
 'outlets',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name)),'[]') from public.outlets where lower(regexp_replace(name,'[^a-zA-Z]','','g')) in('teapot','chaicafe')));
end $function$;

CREATE OR REPLACE FUNCTION private.save_vendor_purchase_entries(p_outlet_id integer, p_business_date date, p_user_id uuid, p_vendor_name character varying, p_entries jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_vendor_id integer;v_vendor_name text;v_count integer;
begin
 if not (private.outlet_module_enabled(p_outlet_id::integer,'purchase')) then raise exception 'Module disabled for this café' using errcode='42501';end if;
  perform private.require_module_access('purchase');
  select * into v_actor from public.users where id=p_user_id and active and auth_user_id=auth.uid();if not found then raise exception 'Authenticated CafeTracker user required';end if;
  if not private.can_operate_outlet(p_outlet_id) then raise exception 'Outlet access denied' using errcode='42501';end if;
  select id,name into v_vendor_id,v_vendor_name from public.vendors where name=trim(p_vendor_name) and purchase_enabled;if not found then raise exception 'Select a vendor';end if;
  if p_business_date is null then raise exception 'Business date required';end if;
  if p_entries is null or jsonb_typeof(p_entries)<>'array' or jsonb_array_length(p_entries) not between 1 and 500 then raise exception 'Add purchase entries';end if;
  if exists(select 1 from jsonb_to_recordset(p_entries) x(item_id varchar,qty numeric,unit varchar,invoice_amount numeric,entry_type varchar) where
    x.entry_type is null or x.entry_type not in('item','invoice') or x.invoice_amount is null or x.invoice_amount<0 or x.invoice_amount>1000000000 or x.invoice_amount::text in('NaN','Infinity','-Infinity') or
    (x.entry_type='invoice' and (x.invoice_amount<=0 or x.item_id is not null)) or
    (x.entry_type='item' and (x.qty is null or x.qty<=0 or x.qty>1000000 or x.qty::text in('NaN','Infinity','-Infinity') or not exists(
      select 1 from public.outlet_items oi join public.items i on i.id=oi.item_id
      where oi.outlet_id=p_outlet_id and oi.item_id=x.item_id and oi.active and i.active and i.purchase_enabled and private.purchase_name_allowed(v_vendor_name,i.name) and coalesce(oi.preferred_vendor_id,i.vendor_id)=v_vendor_id and lower(i.unit)=lower(x.unit))))) then raise exception 'Check item quantities, amounts, units and vendor';end if;
  insert into public.purchases(id,business_date,outlet_id,user_id,vendor_id,vendor_name,item_id,qty,unit,invoice_amount,entry_type)
    select 'PUR-'||gen_random_uuid(),p_business_date,p_outlet_id,v_actor.id,v_vendor_id,v_vendor_name,x.item_id,coalesce(x.qty,0),coalesce(x.unit,''),x.invoice_amount,x.entry_type
    from jsonb_to_recordset(p_entries) x(item_id varchar,qty numeric,unit varchar,invoice_amount numeric,entry_type varchar);
  get diagnostics v_count=row_count;return v_count;
end $function$;

CREATE OR REPLACE FUNCTION private.vendor_catalogue(p_outlet_id integer, p_module text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not (private.outlet_module_enabled(p_outlet_id,p_module)) then raise exception 'Module disabled for this café' using errcode='42501';end if;
  if auth.uid() is null or p_module is null or p_module not in ('purchase','orders') then raise exception 'Authenticated operational module required' using errcode='42501';end if;
  perform private.require_module_access(p_module);
  if not private.can_operate_outlet(p_outlet_id) then raise exception 'Outlet access denied' using errcode='42501';end if;
  return jsonb_build_object(
    'vendors',(select coalesce(jsonb_agg(to_jsonb(v) order by v.name),'[]') from (select id,name from public.vendors where lower(trim(name)) not in('itc','advance') and purchase_enabled and private.purchase_name_allowed(name,'Whole Chicken'))v),
    'cigarette_item_ids',(select coalesce(jsonb_agg(item_id),'[]') from public.cigarette_profiles),
    'categories',(select coalesce(jsonb_agg(to_jsonb(c) order by c.name),'[]') from (select id,name from public.categories where id not in(select i.category_id from public.items i join public.cigarette_profiles c on c.item_id=i.id))c),
    'items',(select coalesce(jsonb_agg(to_jsonb(x) order by x.vendor_name,x.category_name,x.item_name),'[]') from (
      select i.id item_id,i.name item_name,i.category_id,c.name category_name,coalesce(oi.preferred_vendor_id,i.vendor_id) vendor_id,v.name vendor_name,
        i.unit,coalesce(oi.stock_unit,i.unit) order_unit,oi.order_strategy,
        case when p_module='purchase' then (select p.invoice_amount/p.qty from public.purchases p where p.outlet_id=p_outlet_id and p.item_id=i.id and p.entry_type='item' and p.qty>0 and p.invoice_amount>0 and lower(p.unit)=lower(i.unit) order by p.business_date desc,p.created_at desc,p.id desc limit 1) end last_price
      from public.outlet_items oi join public.items i on i.id=oi.item_id left join public.categories c on c.id=i.category_id
        left join public.vendors v on v.id=coalesce(oi.preferred_vendor_id,i.vendor_id)
      where not exists(select 1 from public.cigarette_profiles cp where cp.item_id=i.id) and oi.outlet_id=p_outlet_id and oi.active and i.active and i.purchase_enabled and v.purchase_enabled and private.purchase_name_allowed(v.name,i.name)
    ) x));
end $function$;

CREATE OR REPLACE FUNCTION private.add_vendor_catalogue_item(p_outlet_id integer, p_module text, p_vendor_id integer, p_name text, p_category_id integer, p_category_name text, p_unit text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_name text:=regexp_replace(trim(p_name),'\s+',' ','g');
  v_category text:=regexp_replace(trim(p_category_name),'\s+',' ','g');
  v_unit text:=trim(p_unit);v_item public.items;v_category_id integer;v_vendor text;
begin
 if not (private.outlet_module_enabled(p_outlet_id,p_module)) then raise exception 'Module disabled for this café' using errcode='42501';end if;
  if auth.uid() is null or p_module is null or p_module not in ('purchase','orders') then raise exception 'Authenticated operational module required' using errcode='42501';end if;
  perform private.require_module_access(p_module);
  if p_category_id in(select i.category_id from public.items i join public.cigarette_profiles c on c.item_id=i.id) or lower(trim(coalesce(p_category_name,'')))='cigarettes' or exists(select 1 from public.vendors where id=p_vendor_id and lower(name) in('itc','advance')) then raise exception 'Use the Cigarettes module to add brands';end if;
  if not private.can_operate_outlet(p_outlet_id) then raise exception 'Outlet access denied' using errcode='42501';end if;
  if not exists(select 1 from public.outlets where id=p_outlet_id) then raise exception 'Café not found';end if;
  select name into v_vendor from public.vendors where id=p_vendor_id and purchase_enabled;if not found then raise exception 'Vendor not found';end if;
  if v_name is null or length(v_name) not between 1 and 150 or v_unit is null or length(v_unit) not between 1 and 30 then raise exception 'Enter an item name and unit';end if;
  if not private.purchase_name_allowed(v_vendor,v_name) then raise exception 'Use Transfers for prepared items. Provit supplies whole chicken, shawarma, wings and skin only.';end if;
  -- Serialize normalized names across cafés so simultaneous additions reuse one item.
  perform pg_advisory_xact_lock(hashtextextended('vendor-catalogue:'||p_vendor_id||':'||lower(v_name),0));
  select * into v_item from public.items i where i.vendor_id=p_vendor_id and lower(regexp_replace(trim(i.name),'\s+',' ','g'))=lower(v_name) order by i.active desc,i.created_at,i.id limit 1;
  if found then
    if exists(select 1 from public.cigarette_profiles c where c.item_id=v_item.id) then raise exception 'Use the Cigarettes module';end if;    if not coalesce(v_item.active,false) or not v_item.purchase_enabled then raise exception 'This item is inactive. Ask a manager to review it.';end if;
    if lower(v_item.unit)<>lower(v_unit) then raise exception 'Item already exists with unit %. Use the existing item.',v_item.unit;end if;
    v_category_id:=v_item.category_id;
  else
    if p_category_id is not null then
      select id into v_category_id from public.categories where id=p_category_id;if not found then raise exception 'Category not found';end if;
    else
      if v_category is null or length(v_category) not between 1 and 100 then raise exception 'Choose or enter a category';end if;
      perform pg_advisory_xact_lock(hashtextextended('vendor-category:'||lower(v_category),0));
      select id into v_category_id from public.categories where lower(regexp_replace(trim(name),'\s+',' ','g'))=lower(v_category) order by id limit 1;
      if not found then insert into public.categories(name) values(v_category) returning id into v_category_id;end if;
    end if;
    insert into public.items(id,name,category_id,vendor_id,unit) values('ITM-'||gen_random_uuid(),v_name,v_category_id,p_vendor_id,v_unit) returning * into v_item;
    insert into public.item_units(item_id,unit_name,base_multiplier,is_purchase_unit,is_count_unit,active) values(v_item.id,v_unit,1,true,true,true);
  end if;
  insert into public.outlet_items(outlet_id,item_id,active,stock_unit,count_cycle,order_strategy,preferred_vendor_id)
    values(p_outlet_id,v_item.id,true,v_item.unit,'MONTHLY','MANUAL',p_vendor_id)
    on conflict(outlet_id,item_id) do nothing;
  if not exists(select 1 from public.outlet_items where outlet_id=p_outlet_id and item_id=v_item.id and active and coalesce(preferred_vendor_id,v_item.vendor_id)=p_vendor_id) then raise exception 'Item is inactive or assigned to another vendor at this café. Ask a manager to review it.';end if;
  select name into v_category from public.categories where id=v_category_id;
  return jsonb_build_object('item_id',v_item.id,'item_name',v_item.name,'category_id',v_category_id,'category_name',v_category,'vendor_id',p_vendor_id,'vendor_name',v_vendor,'unit',v_item.unit,'order_unit',(select coalesce(stock_unit,v_item.unit) from public.outlet_items where outlet_id=p_outlet_id and item_id=v_item.id),'order_strategy','MANUAL','last_price',null);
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
 if not (private.outlet_module_enabled((p_payload->>'outlet_id')::integer,'credits')) then raise exception 'Module disabled for this café' using errcode='42501';end if;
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
 if not (private.outlet_module_enabled((p_payload->>'outlet_id')::integer,'credits')) then raise exception 'Module disabled for this café' using errcode='42501';end if;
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

CREATE OR REPLACE FUNCTION private.get_customer_credits(p_outlet_id integer DEFAULT NULL::integer, p_month date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare today date; selected date;
begin
 if p_outlet_id is not null and not private.outlet_module_enabled(p_outlet_id,'credits') then raise exception 'Module disabled for this café' using errcode='42501';end if;
  if private.admin_scope_restricted() and not coalesce((p_outlet_id is null or private.admin_scope_allows(p_outlet_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 if auth.uid() is null or not coalesce(private.is_admin(),false) then raise exception 'Admin access required'; end if;
 if p_outlet_id is not null and not exists(select 1 from public.outlets where id=p_outlet_id) then raise exception 'Outlet not found'; end if;
 select coalesce(max(public.get_effective_business_day(o.id,now())),current_date) into today from public.outlets o where private.admin_scope_allows(o.id) and private.outlet_module_enabled(o.id,'credits') and (p_outlet_id is null or o.id=p_outlet_id);
 selected:=coalesce(p_month,date_trunc('month',today)::date);
 if selected<>date_trunc('month',selected)::date or selected>date_trunc('month',today)::date then raise exception 'Invalid reporting month'; end if;
 return (with scoped as(select id,name,least(public.get_effective_business_day(id,now()),(selected+interval '1 month - 1 day')::date) as as_of from public.outlets where private.admin_scope_allows(id) and private.outlet_module_enabled(id,'credits') and (p_outlet_id is null or id=p_outlet_id)),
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
 if p_outlet_id is not null and not private.outlet_module_enabled(p_outlet_id,'credits') then raise exception 'Module disabled for this café' using errcode='42501';end if;
  if private.admin_scope_restricted() and not coalesce((p_outlet_id is null or private.admin_scope_allows(p_outlet_id)),false) then
    raise exception 'Café access denied' using errcode='42501';
  end if;
 if auth.uid() is null or not coalesce(private.is_admin(),false) then raise exception 'Admin access required'; end if;
 if p_outlet_id is not null and not exists(select 1 from public.outlets where id=p_outlet_id) then raise exception 'Outlet not found'; end if;
 select coalesce(max(public.get_effective_business_day(o.id,now())),current_date) into today from public.outlets o where private.admin_scope_allows(o.id) and private.outlet_module_enabled(o.id,'credits') and (p_outlet_id is null or o.id=p_outlet_id);
 selected:=coalesce(p_month,date_trunc('month',today)::date);
 if selected<>date_trunc('month',selected)::date or selected>date_trunc('month',today)::date then raise exception 'Invalid reporting month'; end if;
 return (with scoped as(select id,name,least(public.get_effective_business_day(id,now()),(selected+interval '1 month - 1 day')::date) as as_of from public.outlets where private.admin_scope_allows(id) and private.outlet_module_enabled(id,'credits') and (p_outlet_id is null or id=p_outlet_id)),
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

CREATE OR REPLACE FUNCTION private.business_dashboard(p_outlet_id integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_result jsonb;
begin
 if p_outlet_id is not null and not private.outlet_module_enabled(p_outlet_id,'dashboard') then raise exception 'Module disabled for this café' using errcode='42501';end if;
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
    from public.outlets o where private.admin_scope_allows(o.id) and private.outlet_module_enabled(o.id,'dashboard') and (p_outlet_id is null or o.id=p_outlet_id)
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
  ), paid_ot as (
    select a.outlet_id,a.attendance_date business_date,t.amount from private.attendance_overtime t join public.attendance a on a.id=t.attendance_id
    join scope o on o.id=a.outlet_id where a.attendance_date>=(select history_start from bounds) and a.attendance_date<o.business_day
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
    union all select t.outlet_id,t.business_date,false,false,0,0,0,0,0,0,0,0,0,t.amount,0,0,0,0,0 from paid_ot t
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
    union all select t.outlet_id,t.business_date,'Daily overtime','Staff',t.amount from paid_ot t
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

CREATE OR REPLACE FUNCTION public.get_tomorrows_order(p_outlet_id bigint, p_business_date date)
 RETURNS TABLE(item_id text, item_name text, category_name text, vendor_name text, order_strategy text, current_stock numeric, suggested_qty numeric, order_unit text, suggestion_basis text)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
with latest as (
 select distinct on (sl.item_id) sl.item_id,sl.counted_quantity_base qty from public.stocktakes st join public.stocktake_lines sl on sl.stocktake_id=st.id
 where st.outlet_id=p_outlet_id and st.business_date=p_business_date and st.status='SUBMITTED'
 order by sl.item_id,st.submitted_at desc nulls last,st.id desc
), hist as (
 select p.item_id,avg(p.qty) filter(where p.business_date>=p_business_date-14 and p.business_date<p_business_date) avg15,
 count(*) filter(where p.business_date>=p_business_date-14 and p.business_date<p_business_date) n15
 from public.purchases p where p.outlet_id=p_outlet_id and p.item_id is not null and p.entry_type='item' group by p.item_id
), base as (
 select oi.item_id,i.name item_name,c.name category_name,coalesce(v.name,'Unassigned') vendor_name,oi.order_strategy,coalesce(l.qty,0) current_stock,
 coalesce(oi.stock_unit,i.unit) order_unit,h.avg15,h.n15,coalesce(oi.target_stock,i.reorder_qty,oi.minimum_stock,i.minimum_stock,0) fallback_target,greatest(coalesce(oi.order_rounding,1),0.0001) rounding
 from public.outlet_items oi join public.items i on i.id=oi.item_id left join public.categories c on c.id=i.category_id left join public.vendors v on v.id=coalesce(oi.preferred_vendor_id,i.vendor_id)
 left join latest l on l.item_id=oi.item_id left join hist h on h.item_id=oi.item_id where oi.outlet_id=p_outlet_id and private.has_module_access('orders') and private.outlet_module_enabled(p_outlet_id::integer,'orders') and private.can_operate_outlet(p_outlet_id::integer) and oi.active=true and i.active=true and i.purchase_enabled and v.purchase_enabled and private.purchase_name_allowed(v.name,i.name)
)
select item_id::text,item_name,category_name,vendor_name,order_strategy,current_stock,
case when order_strategy in('VENDOR_MANAGED','CONTROLLED','MANUAL') then 0 when coalesce(n15,0)>=2 then ceil(greatest(0,avg15-current_stock)/rounding)*rounding else ceil(greatest(0,fallback_target-current_stock)/rounding)*rounding end,
order_unit,case when order_strategy='VENDOR_MANAGED' then 'Vendor managed' when order_strategy in('CONTROLLED','MANUAL') then 'Manual' when coalesce(n15,0)>=2 then 'Recent purchase average ('||n15||' entries)' else 'Configured target fallback' end
from base order by category_name,vendor_name,item_name
$function$;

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
where oi.outlet_id=p_outlet_id and private.has_module_access('stock') and private.outlet_module_enabled(p_outlet_id::integer,'stock') and private.can_operate_outlet(p_outlet_id::integer) and oi.active=true and i.active=true
order by c.name,i.name $function$;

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
where oi.outlet_id=p_outlet_id and private.has_module_access('stock') and private.outlet_module_enabled(p_outlet_id::integer,'stock') and private.can_operate_outlet(p_outlet_id::integer) and oi.active=true and i.active=true and
(oi.count_cycle in('DAILY','CONTROLLED') or (oi.count_cycle='WEEKLY' and extract(dow from p_business_date)::int=coalesce(oi.count_weekday,5)) or (oi.count_cycle='MONTHLY' and p_business_date=(date_trunc('month',p_business_date)+interval '1 month - 1 day')::date))
order by case oi.count_cycle when 'CONTROLLED' then 0 when 'DAILY' then 1 when 'WEEKLY' then 2 else 3 end,c.name,i.name
$function$;

CREATE OR REPLACE FUNCTION private.can_use_summary(p_outlet integer)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select private.has_module_access('summary') and private.can_operate_outlet(p_outlet) and private.outlet_module_enabled(p_outlet,'summary')
$function$;

CREATE OR REPLACE FUNCTION private.cigarette_summary(p_outlet_id integer, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or not private.can_operate_outlet(p_outlet_id) or not ((private.has_module_access('summary') and private.outlet_module_enabled(p_outlet_id,'summary')) or (private.has_module_access('cigarettes') and private.outlet_module_enabled(p_outlet_id,'cigarettes'))) then raise exception 'Outlet access denied' using errcode='42501';end if;
 return (select jsonb_build_object('sales',d.sales,'pack_sales',d.pack_sales,'closed',d.closed_at is not null) from public.cigarette_days d where d.outlet_id=p_outlet_id and d.business_date=p_date);
end $function$;

CREATE OR REPLACE FUNCTION private.expected_cash(p_summary_id character varying)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select coalesce(ds.opening_cash_actual,0)+coalesce(ds.cash_sale,0)
    -coalesce((select sum(amount) from public.summary_expenses where summary_id=ds.id and mode='Cash'),0)
    -coalesce((select sum(amount) from public.summary_vendor_payouts where summary_id=ds.id and mode='Cash'),0)
    -coalesce((select sum(amount) from public.summary_staff_payouts where summary_id=ds.id and mode='Cash'),0)
    -coalesce((select sum(amount) from public.staff_advance_requests where outlet_id=ds.outlet_id
      and business_date=ds.business_date and status='PAID' and mode='Cash'),0)
    -coalesce((select sum(t.amount) from private.attendance_overtime t join public.attendance a on a.id=t.attendance_id where a.outlet_id=ds.outlet_id and a.attendance_date=ds.business_date and t.mode='Cash'),0)
  from public.daily_summaries ds where ds.id=p_summary_id
$function$;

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
        and a.status not in('Absent','Leave') and (a.session_close_at is null or (a.completed_at is null and now()<a.session_close_at and exists(select 1 from private.attendance_sessions x where x.attendance_id=a.id and x.checked_out_at is null)))) checked_in
    from public.staff s
    left join lateral(select id from public.users where staff_id=s.id order by active desc,id limit 1) u on true
    left join public.employee_profiles ep on ep.user_id=u.id
    where private.admin_scope_allows(s.outlet_id) and (p_staff_ids is null or s.id=any(p_staff_ids))
      and (coalesce(v_actor.access_class,'STAFF')='ADMIN' or s.id=v_actor.staff_id
        or (v_actor.role in('Manager','Ops Manager') and s.outlet_id=v_actor.outlet_id))
  ) x;
  return v_result;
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
      when now()<private.attendance_close(c.outlet_id,c.d) then 'NOT_CHECKED_IN'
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

CREATE OR REPLACE FUNCTION public.get_salary_estimate_internal(p_staff_id integer, p_start date, p_end date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
 v_staff public.staff;v_start date;v_days integer;v_present numeric;v_half integer;
 v_absent integer;v_leave integer;v_recorded integer;v_unrecorded integer;v_conflicts integer;
 v_minutes integer;v_hours numeric;v_holiday_days numeric;v_daily numeric;v_hourly numeric;
 v_absence numeric;v_half_ded numeric;v_late_ded numeric;v_holiday numeric;v_advance numeric;v_loan numeric;
 v_entries jsonb;
begin
 if p_start is null or p_end is null or p_end<p_start or p_end-p_start>366 then raise exception 'Invalid salary period';end if;
 select * into v_staff from public.staff where id=p_staff_id;if not found then raise exception 'Staff not found';end if;
 v_start:=greatest(p_start,coalesce(v_staff.joining_date,p_start));v_days:=greatest(0,p_end-v_start+1);
 v_daily:=coalesce(v_staff.basic_salary,0)/30.0;v_hourly:=v_daily/coalesce((select attendance_duty_minutes/60.0 from public.outlets where id=v_staff.outlet_id),12.0);
 with dates as(select generate_series(v_start,p_end,interval '1 day')::date d),
 punches as(select distinct on(attendance_date) * from public.attendance where staff_id=p_staff_id
   and attendance_date between v_start and p_end order by attendance_date,created_at asc,id asc),
 resolved as(
  select d.d,a.id,a.status,a.half_day,coalesce(a.late_mins,0) minutes, (a.session_close_at is not null and a.completed_at is null) open_session,
   exists(select 1 from public.leave_requests l where l.staff_id=p_staff_id and l.status='APPROVED'
     and upper(l.leave_type)='HALF_DAY' and d.d between l.start_date and l.end_date) approved_half,
   exists(select 1 from public.leave_requests l where l.staff_id=p_staff_id and l.status='APPROVED'
     and upper(l.leave_type)<>'HALF_DAY' and d.d between l.start_date and l.end_date) approved_full,
   exists(select 1 from public.staff_weekly_offs w where w.staff_id=p_staff_id and w.day_of_week=extract(dow from d.d)::int
     and w.effective_from<=d.d and (w.effective_to is null or w.effective_to>=d.d))
     or coalesce((select h.is_closed from public.get_outlet_hours(v_staff.outlet_id,d.d) h),false)
     or exists(select 1 from public.staff_shifts ss where ss.staff_id=p_staff_id and ss.shift_date=d.d
       and (upper(coalesce(ss.shift_type,''))='OFF' or upper(coalesce(ss.status,''))='OFF')) scheduled_off
  from dates d left join punches a on a.attendance_date=d.d
 ),classified as(
  select *,approved_full and id is not null and status not in('Absent','Leave') conflict,
   case when open_session then 'MISSING' when approved_full and id is not null and status not in('Absent','Leave') then 'CONFLICT'
    when status='Absent' then 'ABSENT' when status='Leave' or approved_full then 'LEAVE'
    when id is not null and (coalesce(half_day,false) or status='HalfDay' or approved_half) then 'HALF'
    when id is not null then 'PRESENT' when scheduled_off and not approved_half then 'LEAVE' else 'MISSING' end kind
  from resolved
 ),chargeable as(select *,case when kind in('PRESENT','HALF') and not approved_half then greatest(0,minutes) else 0 end late from classified)
 select count(*) filter(where kind not in('MISSING','CONFLICT')),
  coalesce(sum(case when kind='PRESENT' then 1 when kind='HALF' then .5 else 0 end),0),
  count(*) filter(where kind='HALF'),count(*) filter(where kind='ABSENT'),count(*) filter(where kind='LEAVE'),
  count(*) filter(where kind='CONFLICT'),coalesce(sum(late),0),coalesce(sum(private.payroll_late_hours(late)),0),
  coalesce(jsonb_agg(jsonb_build_object('date',d,'minutes',late,'hours',private.payroll_late_hours(late)) order by d)
    filter(where late>0),'[]'::jsonb)
 into v_recorded,v_present,v_half,v_absent,v_leave,v_conflicts,v_minutes,v_hours,v_entries from chargeable;
 v_unrecorded:=greatest(0,v_days-v_recorded);
 v_holiday_days:=case when v_days>0 and v_unrecorded=0 then greatest(0,3-v_absent-v_leave) else 0 end;
 v_absence:=case when v_absent+v_leave<=3 then 0 else round(coalesce(v_staff.basic_salary,0)-
   least(coalesce(v_staff.basic_salary,0),v_daily*greatest(0,v_days-v_absent-v_leave)),0) end;
 v_half_ded:=round(v_half*v_daily/2.0,0);v_late_ded:=round(v_hours*v_hourly,0);v_holiday:=round(v_holiday_days*v_daily,0);
 select coalesce(sum(case when lower(payment_type) in('advance','petty advance','petty_advance') then amount else 0 end),0),
  coalesce(sum(case when lower(payment_type) in('loan','loan deduction','loan_deduction') then amount else 0 end),0)
 into v_advance,v_loan from public.staff_payments where staff_id=p_staff_id and business_date between v_start and p_end;
 return jsonb_build_object('period_days',v_days,'basic_salary',case when v_days>0 then coalesce(v_staff.basic_salary,0) else 0 end,
  'daily_rate',v_daily,'hourly_rate',v_hourly,'present_equivalent_days',v_present,'half_days',v_half,
  'absent_days',v_absent,'leave_days',v_leave,'paid_off_days',least(3,v_absent+v_leave),
  'unrecorded_days',v_unrecorded,'needs_review_days',v_conflicts,'data_complete',v_unrecorded=0,
  'holiday_duty_days',v_holiday_days,'holiday_duty_allowance',v_holiday,'late_mins',v_minutes,
  'deductible_late_hours',v_hours,'late_entries',v_entries,'late_deduction',v_late_ded,
  'absent_deduction',v_absence,'half_day_deduction',v_half_ded,'advance_deduction',v_advance,'loan_deduction',v_loan,
  'estimated_net',case when v_days>0 then coalesce(v_staff.basic_salary,0)+v_holiday-v_absence-v_half_ded-v_late_ded-v_advance-v_loan else 0 end);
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
  if p_action='FINALIZE' and exists(select 1 from public.attendance a where a.staff_id=p_staff_id and a.attendance_date between p_period_start and p_period_end and a.session_close_at is not null and a.completed_at is null) then raise exception 'Complete attendance sessions before finalizing payroll';end if;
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
    v_late_penalty:=round(v_late_hours*v_basic/(30.0*coalesce((select attendance_duty_minutes/60.0 from public.outlets where id=v_staff.outlet_id),12.0)),0);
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

create or replace function private.guard_tracked_attendance_edit() returns trigger
language plpgsql set search_path='' as $$
begin
 if old.session_close_at is not null and current_setting('cafetracker.correct_session',true) is distinct from 'yes' and (new.punch_time is distinct from old.punch_time or new.shift_start is distinct from old.shift_start or new.manual_half_day is distinct from old.manual_half_day or
 (new.completed_at is not distinct from old.completed_at and (new.status is distinct from old.status or new.late_mins is distinct from old.late_mins or new.half_day is distinct from old.half_day))) then
  raise exception 'Session-tracked attendance must be corrected using the session timeline';
 end if;
 return new;
end $$;
create trigger guard_tracked_attendance_edit before update on public.attendance for each row execute function private.guard_tracked_attendance_edit();

create or replace function public.correct_duty_session(p_attendance_id integer,p_session_id bigint,p_in timestamptz,p_out timestamptz,p_half boolean,p_reason text) returns void
language plpgsql security definer set search_path='' as $$
declare u public.users;a public.attendance;x private.attendance_sessions;v_before jsonb;v_end timestamptz;v_tz text;v_arrival integer;
begin
 select * into u from public.users where auth_user_id=auth.uid() and active and deleted_at is null and access_class='ADMIN';
 select * into a from public.attendance where id=p_attendance_id for update;
 if u.id is null or a.id is null or not private.can_operate_outlet(a.outlet_id) then raise exception 'Admin access required';end if;
 if a.completed_at is null or a.session_close_at is null or exists(select 1 from private.attendance_overtime where attendance_id=a.id) or exists(select 1 from public.salary_records r where r.staff_id=a.staff_id and a.attendance_date between r.period_start and r.period_end and r.payroll_status in('FINALIZED','PAID')) then raise exception 'Only completed, unpaid attendance outside finalized payroll can be corrected';end if;
 if length(trim(coalesce(p_reason,'')))<3 then raise exception 'Correction reason required';end if;
 select * into x from private.attendance_sessions where id=p_session_id and attendance_id=a.id for update;
 if not found then raise exception 'Session not found';end if;
 if p_in is null or p_out is null or p_out<=p_in or p_out>a.session_close_at or public.get_effective_business_day(a.outlet_id,p_in)<>a.attendance_date or exists(select 1 from private.attendance_sessions z where z.attendance_id=a.id and z.id<>x.id and z.checked_in_at<p_out and z.checked_out_at>p_in) then raise exception 'Session times must be within the café day and must not overlap';end if;
 v_before:=jsonb_build_object('attendance',to_jsonb(a),'session',to_jsonb(x));
 update private.attendance_sessions set checked_in_at=p_in,checked_out_at=p_out where id=x.id;
 select coalesce(timezone,'Asia/Kolkata') into v_tz from public.outlets where id=a.outlet_id;
 select min(checked_in_at),max(checked_out_at) into p_in,v_end from private.attendance_sessions where attendance_id=a.id;
 v_arrival:=greatest(0,floor(extract(epoch from(p_in-((a.attendance_date+a.shift_start) at time zone v_tz)))/60)::integer);
 -- A tracked correction reopens only within this transaction; the row lock prevents concurrent use.
 perform set_config('cafetracker.correct_session','yes',true);
 update public.attendance set completed_at=null,manual_half_day=p_half,punch_time=(p_in at time zone v_tz)::time,arrival_late_mins=v_arrival where id=a.id;
 perform private.complete_attendance(a.id,v_end,false);
 perform set_config('cafetracker.correct_session','no',true);
 insert into public.audit_events(actor_user_id,outlet_id,event_type,entity_type,entity_id,description,before_data,after_data)
 values(u.id,a.outlet_id,'CORRECT','attendance',a.id::text,trim(p_reason),v_before,jsonb_build_object('attendance',(select to_jsonb(t) from public.attendance t where id=a.id),'session',(select to_jsonb(t) from private.attendance_sessions t where id=x.id)));
end $$;
revoke all on function public.correct_duty_session(integer,bigint,timestamptz,timestamptz,boolean,text) from public,anon;
grant execute on function public.correct_duty_session(integer,bigint,timestamptz,timestamptz,boolean,text) to authenticated;

-- Cron closes sessions even when no phone is online. The stored timestamp is the actual cutoff.
create extension if not exists pg_cron;
select cron.schedule('cafetracker-attendance-close','* * * * *','select private.close_due_attendance()');

CREATE OR REPLACE FUNCTION public.get_app_release() RETURNS jsonb LANGUAGE sql STABLE SET search_path TO '' AS $function$ select jsonb_build_object('schema_build',156) $function$;
