import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import {PGlite} from '@electric-sql/pglite';
const load=path=>fs.readFile(new URL(path,import.meta.url),'utf8');
const owner='00000000-0000-0000-0000-000000000001',admin='00000000-0000-0000-0000-000000000002',staff1='00000000-0000-0000-0000-000000000003',staff2='00000000-0000-0000-0000-000000000004';
test('scope migration chain compiles and rejects unassigned cafe RPCs, media and direct reads',async()=>{
 const db=new PGlite();
 try{
  await db.exec(await load('fixtures/admin-scope-schema.sql'));
  await db.exec(`insert into outlets(id,name) values(1,'One'),(2,'Two'),(3,'Three');
   insert into staff(id,name,outlet_id,active) values(10,'Person One',1,true),(20,'Person Two',2,true);
   insert into users(id,name,auth_user_id,active,access_class,is_super_user,staff_id,outlet_id,role) values
    ('${owner}','Owner','${owner}',true,'ADMIN',true,null,1,'Owner'),
    ('${admin}','Admin','${admin}',true,'ADMIN',false,null,1,'Owner'),
    ('${staff1}','Person One','${staff1}',true,'STAFF',false,10,1,'Staff'),
    ('${staff2}','Person Two','${staff2}',true,'STAFF',false,20,2,'Staff');
   insert into daily_summaries(id,outlet_id,business_date) values('A',1,'2026-12-01'),('B',2,'2026-12-01');
   insert into attendance(id,staff_id,outlet_id,attendance_date,photo_url) values(1,10,1,'2026-12-01','one.jpg'),(2,20,2,'2026-12-01','two.jpg');
   insert into inventory_entries(id,outlet_id) values('one',1),('two',2);
   insert into salary_records(id,staff_id,outlet_id,period_start,period_end,pay_date,payroll_status,basic_salary,payroll_details) values
    ('PAID-NOV',10,1,'2026-11-01','2026-11-30','2026-12-10','PAID',18500,'{}'),
    ('SUPERSEDED',10,1,'2026-12-01','2026-12-10','2026-12-11','PAID',99999,'{"salary_sheet_import":{"superseded":true}}'),
    ('DRAFT-DEC',10,1,'2026-12-01','2026-12-31','2027-01-10','DRAFT',19000,'{}'),
    ('OTHER',20,2,'2026-11-01','2026-11-30','2026-12-10','PAID',25000,'{}');
   insert into storage.objects(id,bucket_id,name) values('${staff1}','attendance-photos','one.jpg'),('${staff2}','attendance-photos','two.jpg');
   alter table public.inventory_entries enable row level security; grant select on public.inventory_entries to authenticated;
   create policy fixture_all on public.inventory_entries for select to authenticated using(true);
   alter table storage.objects enable row level security; grant usage on schema storage to authenticated; grant select on storage.objects to authenticated;
   create policy fixture_all on storage.objects for select to authenticated using(true);
   grant usage on schema private to authenticated;
   `);
  for(const p of [
   '20261221180000_admin_outlet_scope_drafts.sql','20261221190000_admin_outlet_rls_foundation.sql',
   '20261221200000_admin_outlet_rpc_guards.sql','20261221210000_admin_outlet_storage_scope.sql',
   '20261221220000_admin_outlet_scope_activation.sql','20261221235900_payroll_last_paid_defaults_b153.sql'
  ])await db.exec(await load('../supabase/migrations/'+p));
  await db.exec('set role authenticated');
  const actor=id=>db.query("select set_config('request.jwt.claim.sub',$1,false)",[id]);
  await actor(owner);await db.query('select public.superuser_set_admin_outlet_scope($1,false,array[1])',[admin]);
  await actor(admin);
  assert.deepEqual((await db.query('select public.get_my_admin_outlet_scope() scope')).rows[0].scope,{restricted:true,outlet_ids:[1]});
  assert.deepEqual((await db.query('select id from inventory_entries order by id')).rows,[{id:'one'}]);
  assert.deepEqual((await db.query('select name from storage.objects order by name')).rows,[{name:'one.jpg'}]);
  const context=(await db.query("select private.salary_payroll_context(10,'2026-12-01') context")).rows[0].context;
  assert.equal(context.current.id,'DRAFT-DEC');
  assert.equal(context.last_paid.id,'PAID-NOV');
  assert.equal(context.paid_before.basic_salary,18500);
  await assert.rejects(db.query("select private.salary_payroll_context(20,'2026-12-01')"),/Café access denied/);
  const forbidden=[
   "select private.business_dashboard(2)",
   "select private.get_customer_credits(2,null)",
   "select private.get_vendor_credits(2,null)",
   "select private.manage_customer_credits('MOVEMENT','{\"outlet_id\":2}'::jsonb)",
   "select public.get_salary_record(20,'2026-12-01')",
   "select public.get_attendance_calendar(2,null,'2026-12-01','2026-12-01')",
   "select public.get_attendance_correction_context(20,'2026-12-01')",
   "select public.get_employee_profile_data(20)",
   "select public.get_staff_shift_settings(20)",
   "select public.get_expected_cash('B')",
   "select public.owner_save_staff_profile(10,'{}','{\"outlet_id\":2}')",
   "select public.dispatch_transfer(2,null,'[]',null,null)",
   "select public.receive_transfer(2,'[]',null)",
   "select public.create_manual_purchase_order(2,1,null,'[]')",
   "select public.save_stock_counts(2,'2026-12-01',null,'[]')"
  ];
  for(const sql of forbidden)await assert.rejects(db.query(sql),/Café access denied/,sql);
  await assert.rejects(db.query('select public.superuser_set_admin_outlet_scope($1,true,array[]::integer[])',[admin]),/Super User access required/);
  await actor(owner);await db.query('select public.superuser_set_admin_outlet_scope($1,true,array[]::integer[])',[admin]);
  await actor(admin);assert.deepEqual((await db.query('select public.get_my_admin_outlet_scope() scope')).rows[0].scope,{restricted:false,outlet_ids:[1,2,3]});
  assert.equal((await db.query('select id from inventory_entries')).rows.length,2);
 }finally{await db.close();}
});
