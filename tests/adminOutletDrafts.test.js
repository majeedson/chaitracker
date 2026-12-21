import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import {PGlite} from '@electric-sql/pglite';

const superuser='00000000-0000-0000-0000-000000000001';
const admin='00000000-0000-0000-0000-000000000002';
const staff='00000000-0000-0000-0000-000000000003';
const inactive='00000000-0000-0000-0000-000000000004';
const migration=await fs.readFile(new URL('../supabase/migrations/20261221180000_admin_outlet_scope_drafts.sql',import.meta.url),'utf8');

test('draft assignments are superuser-only, validated and do not alter account records',async()=>{
 const db=new PGlite();
 try {
  await db.exec(`create role anon; create role authenticated; create schema private; create schema auth;
    create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
    create table users(id uuid primary key,auth_user_id uuid,active boolean,access_class text,is_super_user boolean,deleted_at timestamptz);
    create table outlets(id integer primary key);
    insert into outlets values(1),(2),(3);
    insert into users values
      ('${superuser}','${superuser}',true,'ADMIN',true,null),
      ('${admin}','${admin}',true,'ADMIN',false,null),
      ('${staff}','${staff}',true,'STAFF',false,null),
      ('${inactive}','${inactive}',false,'ADMIN',true,null);`);
  await db.exec(migration);
  const actor=async id=>db.query("select set_config('request.jwt.claim.sub',$1,false)",[id]);
  const get=async()=>(await db.query('select * from public.superuser_get_admin_outlet_drafts() where admin_id=$1',[admin])).rows[0];
  const set=(id,all,ids)=>db.query('select public.superuser_set_admin_outlet_draft($1,$2,$3::integer[])',[id,all,ids]);
  const accounts=(await db.query('select * from users order by id')).rows;
  await actor(superuser);await db.exec('set role authenticated');
  assert.deepEqual(await get(),{admin_id:admin,all_cafes:true,outlet_ids:[]});
  await set(admin,false,[2,1,2]);
  assert.deepEqual(await get(),{admin_id:admin,all_cafes:false,outlet_ids:[1,2]});
  await assert.rejects(set(admin,false,[]),/Select at least one/);
  await assert.rejects(set(admin,false,[99]),/Unknown cafe/);
  await assert.rejects(set(admin,true,[1]),/All cafes must not/);
  await assert.rejects(set(superuser,false,[1]),/Editable administrator not found/);
  await assert.rejects(set(staff,false,[1]),/Editable administrator not found/);
  assert.deepEqual(await get(),{admin_id:admin,all_cafes:false,outlet_ids:[1,2]});
  await set(admin,true,[]);assert.deepEqual(await get(),{admin_id:admin,all_cafes:true,outlet_ids:[]});
  for(const id of [admin,staff,inactive,'']){
   await actor(id);
   await assert.rejects(get(),/Super User access required/);
   await assert.rejects(set(admin,false,[1]),/Super User access required/);
  }
  await db.exec('reset role;set role anon');
  await assert.rejects(get(),/permission denied/);
  await db.exec('reset role');
  assert.deepEqual((await db.query('select * from users order by id')).rows,accounts);
 } finally {await db.close();}
});

test('active selected scope limits direct data and ignores changes in client context',async()=>{
 const db=new PGlite();
 try {
  await db.exec(`create role anon; create role authenticated; create schema private; create schema auth;
    create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
    create table users(id uuid primary key,auth_user_id uuid,active boolean,access_class text,is_super_user boolean,deleted_at timestamptz,staff_id integer,outlet_id integer,role text);
    create table outlets(id integer primary key,name text);
    create table staff(id integer primary key,outlet_id integer);
    create table daily_summaries(id text primary key,outlet_id integer);
    create table salary_records(id text primary key,outlet_id integer);
    create table purchase_orders(id text primary key,outlet_id integer);
    create table purchase_order_items(id integer,purchase_order_id text);
    create table salary_payroll_audit(id integer,salary_record_id text);
    create table extra_time_requests(id bigint primary key,request_outlet_id integer,source_outlet_id integer);
    create table extra_time_dispatches(id bigint primary key,request_id bigint);
    create table extra_time_payments(id bigint primary key,dispatch_id bigint);
    create table cigarette_transfers(id bigint,source_outlet integer,destination_outlet integer);
    create table staff_advance_requests(id uuid,outlet_id integer);
    create table staff_advance_deductions(advance_id uuid);
    create table staff_shift_settings(staff_id integer);
    create table stocktakes(id bigint,outlet_id integer);
    create table stocktake_lines(stocktake_id bigint);
    create table summary_expenses(summary_id text);
    create table summary_staff_payouts(summary_id text);
    create table summary_vendor_payouts(summary_id text);
    create table user_permissions(user_id uuid);
    create table import_audit(id integer);
    create table legacy_sheet_rows(id integer);
    insert into outlets values(1,'One'),(2,'Two'),(3,'Three');
    insert into staff values(10,1),(20,2);
    insert into users values
     ('${superuser}','${superuser}',true,'ADMIN',true,null,null,1,'Owner'),
     ('${admin}','${admin}',true,'ADMIN',false,null,null,1,'Owner'),
     ('${staff}','${staff}',true,'STAFF',false,null,10,1,'Staff');`);
  for(const table of ['attendance_corrections','audit_events','business_days','cigarette_adjustments','cigarette_audit','cigarette_days','cigarette_losses','cigarette_price_codes','inventory_entries','notifications','outlet_hours','outlet_items','outlet_vendors','purchases','staff_shifts','stock_locations','stock_movements']) await db.exec(`create table ${table}(id integer,outlet_id integer)`);
  for(const table of ['historical_attendance','historical_purchases','historical_salary','historical_staff_payments']) await db.exec(`create table ${table}(id integer,outlet_name text)`);
  const names=(await db.query("select tablename from pg_tables where schemaname='public' and tablename not in ('outlets','salary_records')")).rows;
  for(const {tablename} of names)await db.exec(`alter table public.${tablename} enable row level security; grant select on public.${tablename} to authenticated; create policy fixture_all on public.${tablename} for select to authenticated using(true)`);
  await db.exec(migration);
  await db.exec(await fs.readFile(new URL('../supabase/migrations/20261221190000_admin_outlet_rls_foundation.sql',import.meta.url),'utf8'));
  await db.exec("insert into inventory_entries values(1,1),(2,2),(3,3);insert into purchase_orders values('a',1),('b',2);insert into purchase_order_items values(1,'a'),(2,'b');insert into daily_summaries values('a',1),('b',2);insert into summary_expenses values('a'),('b');");
  await db.query('insert into private.admin_outlet_drafts(admin_id,all_cafes,enforced) values($1,false,true)',[admin]);
  await db.query('insert into private.admin_outlet_draft_cafes values($1,1)',[admin]);
  await db.exec('grant usage on schema private to authenticated; set role authenticated');
  await db.query("select set_config('request.jwt.claim.sub',$1,false)",[admin]);
  assert.deepEqual((await db.query('select id from inventory_entries order by id')).rows,[{id:1}]);
  assert.deepEqual((await db.query('select id from purchase_order_items order by id')).rows,[{id:1}]);
  assert.deepEqual((await db.query('select summary_id from summary_expenses order by summary_id')).rows,[{summary_id:'a'}]);
  assert.deepEqual((await db.query('select id from staff order by id')).rows,[{id:10}]);
  assert.equal((await db.query('select private.admin_scope_allows(2) ok')).rows[0].ok,false);
  assert.equal((await db.query('select private.admin_scope_allows(null) ok')).rows[0].ok,false);
  await db.query("select set_config('request.jwt.claim.sub',$1,false)",[superuser]);
  assert.equal((await db.query('select id from inventory_entries')).rows.length,3);
  await db.exec('reset role');
  await db.query('update private.admin_outlet_drafts set all_cafes=true where admin_id=$1',[admin]);
  await db.exec('set role authenticated');
  await db.query("select set_config('request.jwt.claim.sub',$1,false)",[admin]);
  assert.equal((await db.query('select id from inventory_entries')).rows.length,3);
 } finally {await db.close();}
});
