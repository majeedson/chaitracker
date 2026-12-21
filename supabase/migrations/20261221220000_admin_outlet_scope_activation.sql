-- Final activation API. MERGE ONLY AFTER negative cross-cafe tests and full release verification.
-- The migrations above contain the enforcement; existing admins remain all-cafe until assigned.
create function public.superuser_set_admin_outlet_scope(
  p_admin_id uuid,p_all_cafes boolean,p_outlet_ids integer[]
) returns void language plpgsql security definer set search_path = '' as $$
declare v_actor uuid; v_name text;
begin
  v_actor:=private.require_outlet_scope_superuser();
  perform public.superuser_set_admin_outlet_draft(p_admin_id,p_all_cafes,p_outlet_ids);
  update private.admin_outlet_drafts set enforced=not p_all_cafes where admin_id=p_admin_id;
  select name into v_name from public.users where id=p_admin_id;
  insert into public.admin_access_audit(action,target_user_id,target_name,performed_by,details)
    values('SET_ADMIN_OUTLET_SCOPE',p_admin_id,v_name,v_actor,
    jsonb_build_object('all_cafes',p_all_cafes,'outlet_ids',(select coalesce(jsonb_agg(outlet_id order by outlet_id),'[]'::jsonb)
      from private.admin_outlet_draft_cafes where admin_id=p_admin_id)));
end;
$$;
revoke all on function public.superuser_set_admin_outlet_scope(uuid,boolean,integer[]) from public,anon;
grant execute on function public.superuser_set_admin_outlet_scope(uuid,boolean,integer[]) to authenticated;
revoke execute on function public.superuser_set_admin_outlet_draft(uuid,boolean,integer[]) from authenticated;
create function public.superuser_get_admin_outlet_scopes()
returns table(admin_id uuid,all_cafes boolean,outlet_ids integer[])
language plpgsql stable security definer set search_path = '' as $$
begin
 perform private.require_outlet_scope_superuser();
 return query select u.id,coalesce(u.is_super_user,false) or not coalesce(d.enforced,false) or coalesce(d.all_cafes,true),
 case when d.enforced and not d.all_cafes and not coalesce(u.is_super_user,false)
 then coalesce(array(select c.outlet_id from private.admin_outlet_draft_cafes c where c.admin_id=u.id order by c.outlet_id),'{}'::integer[])
 else '{}'::integer[] end
 from public.users u left join private.admin_outlet_drafts d on d.admin_id=u.id
 where u.access_class='ADMIN' and u.deleted_at is null;
end;
$$;
revoke all on function public.superuser_get_admin_outlet_scopes() from public,anon;
grant execute on function public.superuser_get_admin_outlet_scopes() to authenticated;
revoke execute on function public.superuser_get_admin_outlet_drafts() from authenticated;

-- New administrators default to their explicitly chosen home cafe, not all cafes.
-- Older accounts without enforced scope retain their current access.
create or replace function public.superuser_create_admin(p_name text,p_outlet_id integer default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_actor uuid; v_id uuid; v_outlet integer;
begin
 v_actor:=private.require_outlet_scope_superuser();
 if nullif(trim(p_name),'') is null then raise exception 'Admin name is required';end if;
 if exists(select 1 from public.users where lower(trim(name))=lower(trim(p_name)) and active=true) then raise exception 'An active user with this name already exists';end if;
 v_outlet:=p_outlet_id;
 if not exists(select 1 from public.outlets where id=v_outlet) then raise exception 'Choose a valid home cafe';end if;
 insert into public.users(name,role,outlet_id,can_switch_outlet,active,permissions,access_class,is_super_user)
 values(trim(p_name),'Owner',v_outlet,true,true,'{"attendance":true,"stock":true,"summary":true,"purchase":true,"salary":true}'::jsonb,'ADMIN',false)
 returning id into v_id;
 insert into public.admin_access_audit(action,target_user_id,target_name,performed_by,details)
 values('CREATE_ADMIN',v_id,trim(p_name),v_actor,jsonb_build_object('outlet_id',v_outlet));
 perform public.superuser_set_admin_outlet_scope(v_id,false,array[v_outlet]);
 return v_id;
end;
$$;
