-- Phase 2: central scope enforcement for direct database access.
-- The activation flag is deliberately unavailable to clients; never enable until RPC,
-- storage/edge and UI verification is complete. Existing administrators are unchanged.
alter table private.admin_outlet_drafts add column enforced boolean not null default false;

create function private.admin_scope_restricted() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.users u join private.admin_outlet_drafts d on d.admin_id=u.id
    where u.auth_user_id=(select auth.uid()) and u.active and u.deleted_at is null
      and u.access_class='ADMIN' and not coalesce(u.is_super_user,false)
      and d.enforced and not d.all_cafes
  )
$$;
create function private.admin_scope_allows(p_outlet integer) returns boolean
language sql stable security definer set search_path = '' as $$
  select not private.admin_scope_restricted() or exists (
    select 1 from public.users u join private.admin_outlet_drafts d on d.admin_id=u.id
      join private.admin_outlet_draft_cafes c on c.admin_id=d.admin_id
    where u.auth_user_id=(select auth.uid()) and u.active and u.deleted_at is null
      and u.access_class='ADMIN' and d.enforced and not d.all_cafes
      and c.outlet_id=p_outlet
  )
$$;
-- Fail closed for missing resources when the caller has an active selected scope.
create function private.admin_scope_staff(p_staff_id integer) returns boolean
language sql stable security definer set search_path = '' as $$
  select not private.admin_scope_restricted() or exists (
    select 1 from public.staff s where s.id=p_staff_id and private.admin_scope_allows(s.outlet_id)
  )
$$;
create function private.admin_scope_user(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select not private.admin_scope_restricted() or exists (
    select 1 from public.users u where u.id=p_user_id and
      (u.auth_user_id=(select auth.uid()) or
       (u.access_class='STAFF' and private.admin_scope_staff(u.staff_id)))
  )
$$;
create function private.admin_scope_summary(p_id text) returns boolean
language sql stable security definer set search_path = '' as $$
  select not private.admin_scope_restricted() or exists (
    select 1 from public.daily_summaries d where d.id=p_id and private.admin_scope_allows(d.outlet_id)
  )
$$;
create function private.admin_scope_name(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select not private.admin_scope_restricted() or exists (
    select 1 from public.outlets o where o.name=p_name and private.admin_scope_allows(o.id)
  )
$$;
revoke all on function private.admin_scope_restricted(),private.admin_scope_allows(integer),
  private.admin_scope_staff(integer),private.admin_scope_user(uuid),
  private.admin_scope_summary(text),private.admin_scope_name(text) from public,anon;
grant execute on function private.admin_scope_restricted(),private.admin_scope_allows(integer),
  private.admin_scope_staff(integer),private.admin_scope_user(uuid),
  private.admin_scope_summary(text),private.admin_scope_name(text) to authenticated;

create or replace function private.can_operate_outlet(p_outlet integer) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists(select 1 from public.users where auth_user_id=(select auth.uid())
    and active=true and (access_class='ADMIN' or outlet_id=p_outlet))
    and private.admin_scope_allows(p_outlet)
$$;
create or replace function private.can_manage_outlet(p_outlet integer) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists(select 1 from public.users where auth_user_id=(select auth.uid())
    and active=true and (access_class='ADMIN' or (outlet_id=p_outlet and role in ('Manager','Ops Manager'))))
    and private.admin_scope_allows(p_outlet)
$$;

-- Restrictive policies are ANDed with pre-existing permissive policies.
-- Do not remove the existing staff/manager policy checks.
create function private.admin_scope_salary(p_id text) returns boolean
language sql stable security definer set search_path = '' as $$
  select not private.admin_scope_restricted() or exists (
    select 1 from public.salary_records r where r.id=p_id and private.admin_scope_allows(r.outlet_id)
  )
$$;
revoke all on function private.admin_scope_salary(text) from public,anon;
grant execute on function private.admin_scope_salary(text) to authenticated;
create policy admin_cafe_scope on public.attendance_corrections as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.audit_events as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.business_days as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.cigarette_adjustments as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.cigarette_audit as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.cigarette_days as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.cigarette_losses as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.cigarette_price_codes as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.cigarette_transfers as restrictive for all to authenticated using (private.admin_scope_allows(source_outlet) or private.admin_scope_allows(destination_outlet)) with check (private.admin_scope_allows(source_outlet) or private.admin_scope_allows(destination_outlet));
create policy admin_cafe_scope on public.daily_summaries as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.extra_time_requests as restrictive for all to authenticated using (private.admin_scope_allows(request_outlet_id) or private.admin_scope_allows(source_outlet_id)) with check (private.admin_scope_allows(request_outlet_id) or private.admin_scope_allows(source_outlet_id));
create policy admin_cafe_scope on public.extra_time_dispatches as restrictive for all to authenticated using (not private.admin_scope_restricted() or exists(select 1 from public.extra_time_requests r where r.id=extra_time_dispatches.request_id and (private.admin_scope_allows(r.source_outlet_id) or private.admin_scope_allows(r.request_outlet_id)))) with check (not private.admin_scope_restricted() or exists(select 1 from public.extra_time_requests r where r.id=extra_time_dispatches.request_id and (private.admin_scope_allows(r.source_outlet_id) or private.admin_scope_allows(r.request_outlet_id))));
create policy admin_cafe_scope on public.extra_time_payments as restrictive for all to authenticated using (not private.admin_scope_restricted() or exists(select 1 from public.extra_time_dispatches d join public.extra_time_requests r on r.id=d.request_id where d.id=extra_time_payments.dispatch_id and private.admin_scope_allows(r.source_outlet_id))) with check (not private.admin_scope_restricted() or exists(select 1 from public.extra_time_dispatches d join public.extra_time_requests r on r.id=d.request_id where d.id=extra_time_payments.dispatch_id and private.admin_scope_allows(r.source_outlet_id)));
create policy admin_cafe_scope on public.historical_attendance as restrictive for all to authenticated using (private.admin_scope_name(outlet_name)) with check (private.admin_scope_name(outlet_name));
create policy admin_cafe_scope on public.historical_purchases as restrictive for all to authenticated using (private.admin_scope_name(outlet_name)) with check (private.admin_scope_name(outlet_name));
create policy admin_cafe_scope on public.historical_salary as restrictive for all to authenticated using (private.admin_scope_name(outlet_name)) with check (private.admin_scope_name(outlet_name));
create policy admin_cafe_scope on public.historical_staff_payments as restrictive for all to authenticated using (private.admin_scope_name(outlet_name)) with check (private.admin_scope_name(outlet_name));
create policy admin_cafe_scope on public.import_audit as restrictive for all to authenticated using (not private.admin_scope_restricted()) with check (not private.admin_scope_restricted());
create policy admin_cafe_scope on public.inventory_entries as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.legacy_sheet_rows as restrictive for all to authenticated using (not private.admin_scope_restricted()) with check (not private.admin_scope_restricted());
create policy admin_cafe_scope on public.notifications as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.outlet_hours as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.outlet_items as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.outlet_vendors as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.purchase_orders as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.purchase_order_items as restrictive for all to authenticated using (not private.admin_scope_restricted() or exists(select 1 from public.purchase_orders p where p.id=purchase_order_items.purchase_order_id and private.admin_scope_allows(p.outlet_id))) with check (not private.admin_scope_restricted() or exists(select 1 from public.purchase_orders p where p.id=purchase_order_items.purchase_order_id and private.admin_scope_allows(p.outlet_id)));
create policy admin_cafe_scope on public.purchases as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.salary_payroll_audit as restrictive for all to authenticated using (not private.admin_scope_restricted() or private.admin_scope_salary(salary_record_id::text)) with check (not private.admin_scope_restricted() or private.admin_scope_salary(salary_record_id::text));
create policy admin_cafe_scope on public.staff as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.staff_advance_requests as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.staff_advance_deductions as restrictive for all to authenticated using (not private.admin_scope_restricted() or exists(select 1 from public.staff_advance_requests a where a.id=staff_advance_deductions.advance_id and private.admin_scope_allows(a.outlet_id))) with check (not private.admin_scope_restricted() or exists(select 1 from public.staff_advance_requests a where a.id=staff_advance_deductions.advance_id and private.admin_scope_allows(a.outlet_id)));
create policy admin_cafe_scope on public.staff_shift_settings as restrictive for all to authenticated using (private.admin_scope_staff(staff_id)) with check (private.admin_scope_staff(staff_id));
create policy admin_cafe_scope on public.staff_shifts as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.stock_locations as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.stock_movements as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.stocktake_lines as restrictive for all to authenticated using (not private.admin_scope_restricted() or exists(select 1 from public.stocktakes s where s.id=stocktake_lines.stocktake_id and private.admin_scope_allows(s.outlet_id))) with check (not private.admin_scope_restricted() or exists(select 1 from public.stocktakes s where s.id=stocktake_lines.stocktake_id and private.admin_scope_allows(s.outlet_id)));
create policy admin_cafe_scope on public.stocktakes as restrictive for all to authenticated using (private.admin_scope_allows(outlet_id)) with check (private.admin_scope_allows(outlet_id));
create policy admin_cafe_scope on public.summary_expenses as restrictive for all to authenticated using (private.admin_scope_summary(summary_id::text)) with check (private.admin_scope_summary(summary_id::text));
create policy admin_cafe_scope on public.summary_staff_payouts as restrictive for all to authenticated using (private.admin_scope_summary(summary_id::text)) with check (private.admin_scope_summary(summary_id::text));
create policy admin_cafe_scope on public.summary_vendor_payouts as restrictive for all to authenticated using (private.admin_scope_summary(summary_id::text)) with check (private.admin_scope_summary(summary_id::text));
create policy admin_cafe_scope on public.user_permissions as restrictive for all to authenticated using (private.admin_scope_user(user_id)) with check (private.admin_scope_user(user_id));
create policy admin_cafe_scope on public.users as restrictive for all to authenticated using (private.admin_scope_user(id)) with check (private.admin_scope_user(id));

-- Public login and shared cafe names remain discoverable as before. Scoped admins
-- must not use the outlet directory as their list of permitted operational contexts.
-- current_stock is already security_invoker=true; its inventory_entries RLS applies.
