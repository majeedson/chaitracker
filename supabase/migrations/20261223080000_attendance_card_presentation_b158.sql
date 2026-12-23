-- Build 158: present duty state and existing policy metadata without changing payroll or attendance calculations.
CREATE OR REPLACE FUNCTION public.get_attendance_sessions(p_outlet_id integer, p_staff_id integer, p_start date, p_end date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u public.users;
begin
 select * into u from public.users where auth_user_id=auth.uid() and active and deleted_at is null;
 if u.id is null or not private.can_operate_outlet(p_outlet_id) or (u.access_class<>'ADMIN' and u.role not in('Manager','Ops Manager') and (p_staff_id is null or p_staff_id<>u.staff_id)) then raise exception 'Attendance access denied' using errcode='42501';end if;
 if p_start is null or p_end is null or p_end<p_start or p_end-p_start>62 then raise exception 'Invalid attendance range';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'staff_id',a.staff_id,'date',a.attendance_date,'duty_type',a.duty_type,
 'compensate_duty',a.compensate_duty,'grace_minutes',coalesce((select o.attendance_grace_minutes from public.outlets o where o.id=a.outlet_id),15),
 'resumable_checkout',coalesce(a.completed_at is not null and not a.auto_completed and now()<a.session_close_at
   and not exists(select 1 from private.attendance_overtime ot where ot.attendance_id=a.id)
   and not exists(select 1 from public.salary_records r where r.staff_id=a.staff_id and a.attendance_date between r.period_start and r.period_end and r.payroll_status in('FINALIZED','PAID')),false),
 'required_minutes',a.required_duty_minutes,'worked_minutes',a.duty_minutes,'break_minutes',a.break_minutes,'arrival_late_mins',a.arrival_late_mins,'penalty_minutes',a.late_mins,
 'completed_at',a.completed_at,'close_at',a.session_close_at,'auto_completed',a.auto_completed,'half_day',a.half_day,
 'eligible_minutes',case when a.completed_at is not null then greatest(0,a.duty_minutes-a.required_duty_minutes) else null end,
 'state',case when a.completed_at is not null then 'completed' when exists(select 1 from private.attendance_sessions x where x.attendance_id=a.id and x.checked_out_at is null) then 'on_duty' else 'break' end,
 'sessions',(select jsonb_agg(to_jsonb(x) order by checked_in_at) from private.attendance_sessions x where x.attendance_id=a.id),
 'overtime',case when u.access_class='ADMIN' or u.staff_id=a.staff_id then (select to_jsonb(ot) from private.attendance_overtime ot where ot.attendance_id=a.id) else null end)
 order by a.attendance_date,a.staff_id) from public.attendance a
 where a.outlet_id=p_outlet_id and a.attendance_date between p_start and p_end and (p_staff_id is null or a.staff_id=p_staff_id) and a.session_close_at is not null),'[]'::jsonb);
end $function$;
 
CREATE OR REPLACE FUNCTION public.get_app_release() RETURNS jsonb LANGUAGE sql STABLE SET search_path TO '' AS $function$ select jsonb_build_object('schema_build',158) $function$;

