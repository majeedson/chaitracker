-- Phase 4: object access and server-authoritative scope for the app context.
create or replace function private.employee_identity_access(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
 select exists(select 1 from public.users a join public.users t on t.id::text=split_part(p_name,'/',1)
 where a.auth_user_id=auth.uid() and a.active=true and a.deleted_at is null and t.deleted_at is null
 and (a.access_class='ADMIN' or a.id=t.id) and private.admin_scope_user(t.id))
$$;
create or replace function private.employee_photo_access(p_name text,p_edit boolean default false) returns boolean
language sql stable security definer set search_path = '' as $$
 select exists(select 1 from public.users actor join public.users target on target.id::text=split_part(p_name,'/',1)
 where actor.auth_user_id=auth.uid() and actor.active
 and (coalesce(actor.access_class,'STAFF')='ADMIN' or actor.id=target.id
 or (not p_edit and actor.role in('Manager','Ops Manager') and actor.outlet_id=target.outlet_id))
 and private.admin_scope_user(target.id))
$$;
create function private.admin_scope_attendance_photo(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
 select not private.admin_scope_restricted() or exists(
 select 1 from public.attendance a where a.photo_url=p_name and private.admin_scope_allows(a.outlet_id))
$$;
revoke all on function private.admin_scope_attendance_photo(text) from public,anon;
grant execute on function private.admin_scope_attendance_photo(text) to authenticated;
create policy admin_cafe_attendance_photo_scope on storage.objects as restrictive for select to authenticated
using (bucket_id <> 'attendance-photos' or private.admin_scope_attendance_photo(name));

create function public.get_my_admin_outlet_scope() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not exists(select 1 from public.users u where u.auth_user_id=(select auth.uid())
      and u.active and u.deleted_at is null and u.access_class='ADMIN') then
    raise exception 'Admin access required' using errcode='42501';
  end if;
  return jsonb_build_object('restricted',private.admin_scope_restricted(),
    'outlet_ids',coalesce((select jsonb_agg(o.id order by o.id) from public.outlets o
    where private.admin_scope_allows(o.id)),'[]'::jsonb));
end;
$$;
revoke all on function public.get_my_admin_outlet_scope() from public,anon;
grant execute on function public.get_my_admin_outlet_scope() to authenticated;
