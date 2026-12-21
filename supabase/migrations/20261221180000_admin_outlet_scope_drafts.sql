-- Staging foundation only: saving a draft DOES NOT grant or revoke live access.
-- Do not enable production assignment until the enforcement checklist is complete.
create table private.admin_outlet_drafts (
  admin_id uuid primary key references public.users(id) on delete cascade,
  all_cafes boolean not null,
  updated_by uuid references public.users(id) on delete set null,
  updated_at timestamptz not null default now()
);
create table private.admin_outlet_draft_cafes (
  admin_id uuid not null references private.admin_outlet_drafts(admin_id) on delete cascade,
  outlet_id integer not null references public.outlets(id) on delete restrict,
  primary key (admin_id, outlet_id)
);
alter table private.admin_outlet_drafts enable row level security;
alter table private.admin_outlet_draft_cafes enable row level security;
revoke all on private.admin_outlet_drafts, private.admin_outlet_draft_cafes from public, anon, authenticated;

create function private.require_outlet_scope_superuser() returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare v_id uuid;
begin
  select u.id into v_id from public.users u
  where u.auth_user_id = (select auth.uid()) and u.active
    and u.deleted_at is null and u.access_class = 'ADMIN' and u.is_super_user;
  if v_id is null then raise exception 'Super User access required' using errcode = '42501'; end if;
  return v_id;
end;
$$;
revoke all on function private.require_outlet_scope_superuser() from public, anon, authenticated;

create function public.superuser_get_admin_outlet_drafts()
returns table(admin_id uuid, all_cafes boolean, outlet_ids integer[])
language plpgsql stable security definer set search_path = '' as $$
begin
  perform private.require_outlet_scope_superuser();
  return query select u.id, coalesce(d.all_cafes, true),
    coalesce(array(select c.outlet_id from private.admin_outlet_draft_cafes c
                   where c.admin_id = u.id order by c.outlet_id), '{}'::integer[])
    from public.users u left join private.admin_outlet_drafts d on d.admin_id = u.id
    where u.access_class = 'ADMIN' and u.deleted_at is null;
end;
$$;
revoke all on function public.superuser_get_admin_outlet_drafts() from public, anon;
grant execute on function public.superuser_get_admin_outlet_drafts() to authenticated;

create function public.superuser_set_admin_outlet_draft(
  p_admin_id uuid, p_all_cafes boolean, p_outlet_ids integer[]
) returns void language plpgsql security definer set search_path = '' as $$
declare v_actor uuid; v_ids integer[];
begin
  v_actor := private.require_outlet_scope_superuser();
  perform 1 from public.users u where u.id = p_admin_id
    and u.access_class = 'ADMIN' and u.deleted_at is null and not coalesce(u.is_super_user,false)
    for update;
  if not found then raise exception 'Editable administrator not found' using errcode = '22023'; end if;
  if p_all_cafes is null or p_outlet_ids is null or array_position(p_outlet_ids,null) is not null
    then raise exception 'Invalid cafe scope' using errcode = '22023'; end if;
  select coalesce(array_agg(distinct x order by x), '{}'::integer[]) into v_ids
    from unnest(p_outlet_ids) x;
  if p_all_cafes and cardinality(v_ids) <> 0 then
    raise exception 'All cafes must not include selected cafe IDs' using errcode = '22023';
  elsif not p_all_cafes and cardinality(v_ids) = 0 then
    raise exception 'Select at least one cafe' using errcode = '22023';
  end if;
  if exists(select 1 from unnest(v_ids) x where not exists
    (select 1 from public.outlets o where o.id = x)) then
    raise exception 'Unknown cafe' using errcode = '22023';
  end if;
  insert into private.admin_outlet_drafts(admin_id,all_cafes,updated_by,updated_at)
    values(p_admin_id,p_all_cafes,v_actor,now())
    on conflict(admin_id) do update set all_cafes=excluded.all_cafes,
    updated_by=excluded.updated_by,updated_at=excluded.updated_at;
  delete from private.admin_outlet_draft_cafes where admin_id=p_admin_id;
  insert into private.admin_outlet_draft_cafes(admin_id,outlet_id)
    select p_admin_id,x from unnest(v_ids) x;
end;
$$;
revoke all on function public.superuser_set_admin_outlet_draft(uuid,boolean,integer[]) from public, anon;
grant execute on function public.superuser_set_admin_outlet_draft(uuid,boolean,integer[]) to authenticated;
