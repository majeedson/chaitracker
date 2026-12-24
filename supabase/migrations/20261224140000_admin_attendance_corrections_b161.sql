-- Server-side version includes the attendance row and timeline. No editable values are trusted.
create or replace function private.attendance_edit_version(p_id integer) returns text
language sql stable set search_path='' as $$
 select md5(jsonb_build_object('attendance',to_jsonb(a),'sessions',
 (select jsonb_agg(to_jsonb(s) order by s.checked_in_at,s.id) from private.attendance_sessions s where s.attendance_id=a.id))::text)
 from public.attendance a where a.id=p_id
$$;
revoke all on function private.attendance_edit_version(integer) from public,anon,authenticated;

create or replace function public.correct_attendance_timeline(p_attendance_id integer,p_sessions jsonb,p_state text,p_shift_start time,p_half boolean,p_reason text,p_expected_version text)
returns void language plpgsql security definer set search_path='' as $$
declare u public.users;a public.attendance;o public.outlets;x record;v_before jsonb;v_first timestamptz;v_last timestamptz;v_prior_end timestamptz;v_old_last timestamptz;v_finish timestamptz;v_now timestamptz;v_arrival integer;v_count integer;v_i integer:=0;v_half boolean;v_penalty integer;
begin
 select * into u from public.users where auth_user_id=auth.uid() and active and deleted_at is null and access_class='ADMIN';
 if u.id is null then raise exception 'Admin access required' using errcode='42501';end if;
 select * into a from public.attendance where id=p_attendance_id for update;
 if a.id is null or not private.can_operate_outlet(a.outlet_id) then raise exception 'Café access denied' using errcode='42501';end if;
 perform private.require_module_access('attendance');
 if a.session_close_at is null then raise exception 'No tracked attendance timeline';end if;
 if exists(select 1 from private.attendance_overtime where attendance_id=a.id) or exists(select 1 from public.salary_records r where r.staff_id=a.staff_id and a.attendance_date between r.period_start and r.period_end and r.payroll_status in('FINALIZED','PAID')) then raise exception 'Overtime paid or payroll finalized; attendance is locked';end if;
 if p_expected_version is null or p_expected_version is distinct from private.attendance_edit_version(a.id) then raise exception 'Attendance changed. Refresh and reopen the correction.' using errcode='40001';end if;
 if p_state is null or p_state not in('on_duty','break','completed') or p_shift_start is null or p_half is null or length(trim(coalesce(p_reason,'')))<3 then raise exception 'State, shift, half-day selection and correction reason required';end if;
 v_now:=clock_timestamp();
 if p_state<>'completed' and (v_now>=a.session_close_at or public.get_effective_business_day(a.outlet_id,v_now)<>a.attendance_date) then raise exception 'The café day has closed; only completed corrections are allowed';end if;
 select * into o from public.outlets where id=a.outlet_id;
 if jsonb_typeof(p_sessions) is distinct from 'array' then raise exception 'A complete session timeline is required';end if;
 select count(*)::int,max(checked_out_at) into v_count,v_old_last from private.attendance_sessions where attendance_id=a.id;
 if v_count=0 or jsonb_array_length(p_sessions)<>v_count or (select count(distinct j.id) from jsonb_to_recordset(p_sessions) j(id bigint))<>v_count then raise exception 'Each existing selfie session must appear exactly once';end if;
 v_before:=jsonb_build_object('attendance',to_jsonb(a),'sessions',(select jsonb_agg(to_jsonb(s) order by s.checked_in_at,s.id) from private.attendance_sessions s where s.attendance_id=a.id));
 -- Validate against existing session order; no session or photo can be added, removed or swapped.
 for x in select s.id,s.checkout_type,j.id as input_id,j.checked_in_at,j.checked_out_at
 from private.attendance_sessions s left join jsonb_to_recordset(p_sessions) j(id bigint,checked_in_at timestamptz,checked_out_at timestamptz) on j.id=s.id
 where s.attendance_id=a.id order by s.checked_in_at,s.id loop
  v_i:=v_i+1;
  if x.input_id is null or x.checked_in_at is null or x.checked_in_at>least(v_now,a.session_close_at)
    or public.get_effective_business_day(a.outlet_id,x.checked_in_at)<>a.attendance_date
    or (v_i>1 and (v_prior_end is null or x.checked_in_at<v_prior_end))
    or (x.checked_out_at is not null and (x.checked_out_at<x.checked_in_at or x.checked_out_at>least(v_now,a.session_close_at)))
    or ((x.checked_out_at is null) is distinct from (v_i=v_count and p_state='on_duty')) then raise exception 'Session times must be ordered, non-overlapping and within the actual café day';end if;
  if v_i=1 then v_first:=x.checked_in_at;end if;
  v_prior_end:=x.checked_out_at;v_last:=x.checked_out_at;
 end loop;
 v_arrival:=greatest(0,floor(extract(epoch from(v_first-((a.attendance_date+p_shift_start) at time zone coalesce(o.timezone,'Asia/Kolkata'))))/60)::integer);
 v_half:=p_half or exists(select 1 from public.leave_requests l where l.staff_id=a.staff_id and a.attendance_date between l.start_date and l.end_date and l.status='APPROVED' and upper(l.leave_type)='HALF_DAY') or (not a.compensate_duty and v_arrival>=coalesce(o.half_day_late_minutes,240));
 v_penalty:=case when a.compensate_duty or v_arrival<=coalesce(o.attendance_grace_minutes,15) then 0 else v_arrival end;
 -- Reopen or close the existing last session; keep every original selfie.
 v_i:=0;
 for x in select s.id,s.checkout_type,j.checked_in_at,j.checked_out_at
 from private.attendance_sessions s join jsonb_to_recordset(p_sessions) j(id bigint,checked_in_at timestamptz,checked_out_at timestamptz) on j.id=s.id
 where s.attendance_id=a.id order by s.checked_in_at,s.id loop
  v_i:=v_i+1;
  update private.attendance_sessions set checked_in_at=x.checked_in_at,checked_out_at=x.checked_out_at,
   checkout_type=case when x.checked_out_at is null then null when v_i<v_count then coalesce(x.checkout_type,'break')
    when p_state='break' then 'break' when a.completed_at is not null and v_last is not distinct from v_old_last then coalesce(x.checkout_type,'end') else 'end' end where id=x.id;
 end loop;
 perform set_config('cafetracker.correct_session','yes',true);
 update public.attendance set shift_start=p_shift_start,shift_override=case when p_shift_start is distinct from a.shift_start then p_shift_start is distinct from private.resolve_staff_shift(a.staff_id,a.attendance_date) else a.shift_override end,
  punch_time=(v_first at time zone coalesce(o.timezone,'Asia/Kolkata'))::time,arrival_late_mins=v_arrival,manual_half_day=p_half,
  completed_at=null,auto_completed=false,duty_minutes=null,break_minutes=null,half_day=v_half,late_mins=v_penalty,status=case when v_half then 'HalfDay' else 'Present' end where id=a.id;
 if p_state='completed' then
  v_finish:=case when a.completed_at is not null and v_last is not distinct from v_old_last then greatest(v_last,a.completed_at) else v_last end;
  perform private.complete_attendance(a.id,v_finish,a.auto_completed and v_finish=a.session_close_at);
 end if;
 perform set_config('cafetracker.correct_session','no',true);
 insert into public.audit_events(actor_user_id,outlet_id,event_type,entity_type,entity_id,description,before_data,after_data)
 values(u.id,a.outlet_id,'CORRECT','attendance',a.id::text,trim(p_reason),v_before,jsonb_build_object('attendance',(select to_jsonb(t) from public.attendance t where id=a.id),'sessions',(select jsonb_agg(to_jsonb(s) order by s.checked_in_at,s.id) from private.attendance_sessions s where s.attendance_id=a.id)));
end $$;
revoke all on function public.correct_attendance_timeline(integer,jsonb,text,time,boolean,text,text) from public,anon;
grant execute on function public.correct_attendance_timeline(integer,jsonb,text,time,boolean,text,text) to authenticated;

-- Build 161: scoped, audited attendance timeline corrections for every duty state.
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
 'manual_half_day',a.manual_half_day,'shift_start',a.shift_start,
 'correction_version',case when u.access_class='ADMIN' then private.attendance_edit_version(a.id) else null end,
 'correction_lock',case when u.access_class='ADMIN' then case
   when exists(select 1 from private.attendance_overtime ot where ot.attendance_id=a.id) then 'Overtime already paid'
   when exists(select 1 from public.salary_records r where r.staff_id=a.staff_id and a.attendance_date between r.period_start and r.period_end and r.payroll_status in('FINALIZED','PAID')) then 'Payroll finalized or paid'
   else null end else null end,
 'required_minutes',a.required_duty_minutes,'worked_minutes',a.duty_minutes,'break_minutes',a.break_minutes,'arrival_late_mins',a.arrival_late_mins,'penalty_minutes',a.late_mins,
 'completed_at',a.completed_at,'close_at',a.session_close_at,'auto_completed',a.auto_completed,'half_day',a.half_day,
 'eligible_minutes',case when a.completed_at is not null then greatest(0,a.duty_minutes-a.required_duty_minutes) else null end,
 'state',case when a.completed_at is not null then 'completed' when exists(select 1 from private.attendance_sessions x where x.attendance_id=a.id and x.checked_out_at is null) then 'on_duty' else 'break' end,
 'sessions',(select jsonb_agg(to_jsonb(x) order by checked_in_at) from private.attendance_sessions x where x.attendance_id=a.id),
 'overtime',case when u.access_class='ADMIN' or u.staff_id=a.staff_id then (select to_jsonb(ot) from private.attendance_overtime ot where ot.attendance_id=a.id) else null end)
 order by a.attendance_date,a.staff_id) from public.attendance a
 where a.outlet_id=p_outlet_id and a.attendance_date between p_start and p_end and (p_staff_id is null or a.staff_id=p_staff_id) and a.session_close_at is not null),'[]'::jsonb);
end $function$;
 
CREATE OR REPLACE FUNCTION public.get_app_release() RETURNS jsonb LANGUAGE sql STABLE SET search_path TO '' AS $function$ select jsonb_build_object('schema_build',161) $function$;

