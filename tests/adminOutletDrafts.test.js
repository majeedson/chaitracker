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
