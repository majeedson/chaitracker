CREATE OR REPLACE FUNCTION private.salary_payroll_context(p_staff_id integer, p_month_start date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor public.users;v_current public.salary_records;v_prior public.salary_records;v_last_paid public.salary_records;v_paid_before public.salary_records;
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
  select * into v_last_paid from public.salary_records r where r.staff_id=p_staff_id and r.payroll_status='PAID'
    and coalesce(r.payroll_details->'salary_sheet_import'->'superseded','false'::jsonb)<>'true'::jsonb
    order by r.period_end desc,r.period_start desc,r.created_at desc limit 1;
  select * into v_paid_before from public.salary_records r where r.staff_id=p_staff_id and r.payroll_status='PAID'
    and r.period_start<date_trunc('month',p_month_start)::date
    and coalesce(r.payroll_details->'salary_sheet_import'->'superseded','false'::jsonb)<>'true'::jsonb
    order by r.period_end desc,r.period_start desc,r.created_at desc limit 1;
  return jsonb_build_object('current',case when v_current.id is null then null else to_jsonb(v_current) end,
    'prior',case when v_prior.id is null then null else to_jsonb(v_prior) end,
    'last_paid',case when v_last_paid.id is null then null else to_jsonb(v_last_paid) end,
    'paid_before',case when v_paid_before.id is null then null else to_jsonb(v_paid_before) end);
end $function$;
create or replace function public.get_app_release() returns jsonb language sql stable set search_path='' as $f$ select jsonb_build_object('schema_build',153) $f$;
