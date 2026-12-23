-- Build 157: protect fresh check-ins and allow a new selfie after manual checkout before closing if unpaid.
CREATE OR REPLACE FUNCTION public.record_staff_photo_checkin(p_user_id uuid, p_photo_path text, p_duty_type text)
 RETURNS attendance
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u public.users;s public.staff;o public.outlets;a public.attendance;v_now timestamptz:=clock_timestamp();v_day date;v_shift time;v_close timestamptz;v_late integer;v_early boolean;v_before jsonb;v_half boolean;v_penalty integer;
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
  if v_now>=a.session_close_at then raise exception 'Shift already completed';end if;
  if a.completed_at is not null then
   if a.auto_completed or exists(select 1 from private.attendance_overtime where attendance_id=a.id)
    or exists(select 1 from public.salary_records r where r.staff_id=a.staff_id and a.attendance_date between r.period_start and r.period_end and r.payroll_status in('FINALIZED','PAID'))
    then raise exception 'Shift is closed or already settled; contact admin';end if;
   v_before:=to_jsonb(a);
   v_half:=coalesce(a.manual_half_day,false) or exists(select 1 from public.leave_requests l where l.staff_id=a.staff_id and a.attendance_date between l.start_date and l.end_date and l.status='APPROVED' and upper(l.leave_type)='HALF_DAY')
     or (not a.compensate_duty and coalesce(a.arrival_late_mins,0)>=coalesce(o.half_day_late_minutes,240));
   v_penalty:=case when a.compensate_duty or coalesce(a.arrival_late_mins,0)<=coalesce(o.attendance_grace_minutes,15) then 0 else a.arrival_late_mins end;
   update public.attendance set completed_at=null,auto_completed=false,duty_minutes=null,break_minutes=null,
     half_day=v_half,late_mins=v_penalty,status=case when v_half then 'HalfDay' else 'Present' end where id=a.id returning * into a;
   insert into public.audit_events(actor_user_id,outlet_id,event_type,entity_type,entity_id,description,before_data,after_data)
    values(u.id,a.outlet_id,'RECHECK_IN','attendance',a.id::text,'Returned after manual checkout with a new selfie before café closing',v_before,to_jsonb(a));
  end if;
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
end $function$;

CREATE OR REPLACE FUNCTION public.get_photo_checkin_status()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u public.users;o public.outlets;a public.attendance;v_day date;v_shift time;v_close timestamptz;v_state text;v_resume boolean:=false;
begin
 select * into u from public.users where auth_user_id=auth.uid() and active and deleted_at is null;
 if u.id is null then raise exception 'Authenticated account required' using errcode='42501';end if;
 if u.access_class='ADMIN' then return jsonb_build_object('required',false,'checked_in',true);end if;
 select * into o from public.outlets where id=u.outlet_id;
 v_day:=public.get_effective_business_day(u.outlet_id,now());v_shift:=private.resolve_staff_shift(u.staff_id,v_day);
 select * into a from public.attendance where staff_id=u.staff_id and attendance_date=v_day;
 v_close:=coalesce(a.session_close_at,private.attendance_close(u.outlet_id,v_day));
 v_resume:=coalesce(a.completed_at is not null and not a.auto_completed and now()<v_close
   and not exists(select 1 from private.attendance_overtime where attendance_id=a.id)
   and not exists(select 1 from public.salary_records r where r.staff_id=a.staff_id and a.attendance_date between r.period_start and r.period_end and r.payroll_status in('FINALIZED','PAID')),false);
 v_state:=case when v_resume then 'break' when now()>=v_close or a.completed_at is not null then 'completed' when a.session_close_at is not null then
 case when exists(select 1 from private.attendance_sessions where attendance_id=a.id and checked_out_at is null) then 'on_duty' else 'break' end
 when private.has_photo_checkin(u.id) then 'legacy' else 'not_in' end;
 return jsonb_build_object('required',true,'checked_in',private.has_photo_checkin(u.id),'business_date',v_day,
 'shift_start',v_shift,'punch_time',a.punch_time,'state',v_state,'resumable_checkout',v_resume,'close_at',v_close,'early_option',v_state='not_in' and now()<((v_day+v_shift) at time zone coalesce(o.timezone,'Asia/Kolkata'))-interval '30 minutes');
end $function$;

CREATE OR REPLACE FUNCTION public.attendance_checkout(p_action text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 elsif p_action='end' then
  if v_now<coalesce(a.photo_checkin_at,(select min(checked_in_at) from private.attendance_sessions where attendance_id=a.id))+interval '2 minutes' then
   raise exception 'You just checked in. To leave temporarily, use Take a break. Final checkout is available after two minutes.';
  end if;
  perform private.complete_attendance(a.id,v_now,false);
 else
  update private.attendance_sessions set checked_out_at=v_now,checkout_type='break' where attendance_id=a.id and checked_out_at is null;
  if not found then raise exception 'Already on a break';end if;
 end if;
 return jsonb_build_object('ok',true);
end $function$;

CREATE OR REPLACE FUNCTION public.get_app_release() RETURNS jsonb LANGUAGE sql STABLE SET search_path TO '' AS $function$ select jsonb_build_object('schema_build',157) $function$;

