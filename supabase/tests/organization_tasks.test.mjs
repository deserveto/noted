import assert from 'node:assert/strict';
import test from 'node:test';
import { createSupabaseTestDb } from './pglite_supabase_harness.mjs';

export const actors = {
  owner: 'c0000000-0000-4000-8000-000000000001',
  member: 'c0000000-0000-4000-8000-000000000002',
  viewer: 'c0000000-0000-4000-8000-000000000003',
  outsider: 'c0000000-0000-4000-8000-000000000004',
};

test('room tasks enforce assignment, checklist, archive and room boundaries', async (t) => {
  const ctx = await createSupabaseTestDb();
  t.after(() => ctx.db.close());
  const {owner,member,viewer,outsider} = actors;
  for(const [name,id] of Object.entries(actors)) {
    await ctx.createAuthUser({id,name,email:name+'@example.com'});
  }
  const call = (uid,sql,args=[]) => ctx.asUser(uid, tx=>tx.query(sql,args));
  const value = async (uid,sql,args=[]) => (await call(uid,sql,args)).rows[0].value;
  const org=await value(owner,"select public.create_organization('Studio','') as value");
  const channel=await value(owner,"select public.manage_organization_scope($1,null,null,'channel','save','Design') as value",[org]);
  const room=await value(owner,"select public.manage_organization_scope($1,$2,null,'room','save','Workshop') as value",[org,channel]);
  const sibling=await value(owner,"select public.manage_organization_scope($1,$2,null,'room','save','Restricted') as value",[org,channel]);
  await ctx.db.query("insert into public.organization_members(organization_id,user_id,role) values ($1,$2,'member'),($1,$3,'viewer')",[org,member,viewer]);
  await call(owner,"select public.set_organization_scope_member($1,$2,$3,$4,'member')",[org,channel,room,member]);
  await call(owner,"select public.set_organization_scope_member($1,$2,$3,$4,'viewer')",[org,channel,room,viewer]);

  const noteId='c0000000-0000-4000-8000-000000000005';
  await call(owner,"select public.commit_organization_room_note($1,$2,null,'{\"title\":\"Plan\",\"category\":\"Docs\",\"content\":\"\",\"color\":\"mint\"}')",[room,noteId]);
  const save = (uid,task,fields,target=room) => value(uid,
    "select public.save_organization_task($1,$2,$3::jsonb) as value",[target,task,JSON.stringify(fields)]);
  const status = (uid,task,state) => call(uid,"select public.set_organization_task_status($1,$2)",[task,state]);
  const checklist = (uid, task, item, action, text=null, checked=null) => value(uid,
    "select public.manage_organization_task_checklist($1,$2,$3,$4,$5) as value",[task,item,action,text,checked]);
  const fields = {title:'Ship',description:'Release notes',due_on:'2026-12-20',note_id:noteId};
  const task=await save(owner,null,{...fields,assignee_id:member});
  const memberFields={title:'Draft',description:'',due_on:'2026-12-20'};
  await assert.rejects(save(member,task,{...memberFields,assignee_id:member}),{code:'42501'});
  const memberTask=await save(member,null,{...memberFields,assignee_id:member});
  await assert.rejects(save(member,memberTask,{...memberFields,assignee_id:owner}),{code:'42501'});
  await call(member,'select public.archive_organization_task($1)',[memberTask]);
  await assert.rejects(save(viewer,null,fields),{code:'42501'});
  await assert.rejects(save(owner,task,{...fields,assignee_id:viewer}),{code:'42501'});
  await assert.rejects(save(owner,null,fields,sibling),{code:'42501'});
  await assert.rejects(save(owner,task,{...fields,assignee_id:outsider}),{code:'42501'});
  assert.equal((await call(outsider,'select id from public.organization_tasks')).rows.length,0);
  assert.equal((await call(viewer,'select note_id from public.organization_tasks')).rows[0].note_id,noteId);
  await assert.rejects(status(viewer,task,'completed'),{code:'42501'});
  await status(member,task,'in_progress');
  const item = await checklist(owner,task,null,'save','Publish summary');
  await assert.rejects(checklist(member,task,item,'save','Change title'),{code:'42501'});
  await checklist(member,task,item,'toggle',null,true);
  await assert.rejects(checklist(viewer,task,item,'toggle',null,false),{code:'42501'});
  assert.equal((await call(viewer,'select completed from public.organization_task_checklist')).rows[0].completed,true);
  await status(member,task,'completed');
  assert.equal((await call(owner,'select status from public.organization_tasks')).rows[0].status,'completed');
  await call(owner,'select public.set_organization_scope_member($1,$2,$3,$4,null)',[org,channel,room,member]);
  assert.equal((await call(owner,'select assignee_id from public.organization_tasks')).rows[0].assignee_id,null);
  await assert.rejects(status(member,task,'todo'),{code:'42501'});
  await call(owner,'select public.set_organization_room_note_archived($1,$2,true)',[room,noteId]);
  await save(owner,task,{...fields,title:'Edited task'});
  assert.equal((await call(owner,'select note_id from public.organization_tasks')).rows[0].note_id,noteId);
  await call(owner,'select public.archive_organization_task($1)',[task]);
  assert.equal((await call(owner,'select id from public.organization_tasks')).rows.length,0);
  assert.equal((await call(owner,'select id from public.organization_task_checklist')).rows.length,0);
});




test('a removed checklist item can be restored with its state and position', async (t) => {
  const ctx = await createSupabaseTestDb();
  t.after(() => ctx.db.close());
  const {owner,member,viewer,outsider} = actors;
  for (const [name,id] of Object.entries(actors)) {
    await ctx.createAuthUser({id,name,email:name+'@example.com'});
  }
  const call = (uid,sql,args=[]) => ctx.asUser(uid, tx=>tx.query(sql,args));
  const value = async (uid,sql,args=[]) => (await call(uid,sql,args)).rows[0].value;
  const org=await value(owner,"select public.create_organization('Studio','') as value");
  const channel=await value(owner,"select public.manage_organization_scope($1,null,null,'channel','save','Design') as value",[org]);
  const room=await value(owner,"select public.manage_organization_scope($1,$2,null,'room','save','Workshop') as value",[org,channel]);
  await ctx.db.query("insert into public.organization_members(organization_id,user_id,role) values ($1,$2,'member'),($1,$3,'viewer')",[org,member,viewer]);
  await call(owner,"select public.set_organization_scope_member($1,$2,$3,$4,'member')",[org,channel,room,member]);
  await call(owner,"select public.set_organization_scope_member($1,$2,$3,$4,'viewer')",[org,channel,room,viewer]);
  const task=await value(owner,"select public.save_organization_task($1,null,$2::jsonb) as value",
    [room,JSON.stringify({title:'Ship',assignee_id:member})]);
  const other=await value(owner,"select public.save_organization_task($1,null,$2::jsonb) as value",
    [room,JSON.stringify({title:'Other'})]);
  const checklist = (uid, item, action, text=null, checked=null, target=task) => value(uid,
    "select public.manage_organization_task_checklist($1,$2,$3,$4,$5) as value",[target,item,action,text,checked]);
  const items = async uid => (await call(uid,
    'select title, completed from public.organization_task_checklist where task_id=$1 order by created_at,id',[task]
  )).rows.map(row => `${row.title}:${row.completed}`);

  const ids = {};
  for (const title of ['One','Two','Three']) ids[title] = await checklist(owner,null,'save',title);
  await checklist(member,ids.Two,'toggle',null,true);
  assert.deepEqual(await items(viewer),['One:false','Two:true','Three:false']);

  await checklist(owner,ids.Two,'delete');
  assert.deepEqual(await items(viewer),['One:false','Three:false']);
  assert.deepEqual(await items(owner),['One:false','Three:false']);
  // A removed item is gone for every other action.
  for (const args of [['toggle',null,false],['save','Renamed'],['delete']]) {
    await assert.rejects(checklist(owner,ids.Two,...args),{code:'42501'});
  }
  // Only the people who may remove an item may bring it back.
  for (const uid of [member,viewer,outsider]) {
    await assert.rejects(checklist(uid,ids.Two,'restore'),{code:'42501'});
  }
  await assert.rejects(checklist(owner,ids.Two,'restore',null,null,other),{code:'42501'});
  assert.equal(await checklist(owner,ids.Two,'restore'),ids.Two);
  assert.deepEqual(await items(viewer),['One:false','Two:true','Three:false']);
  await assert.rejects(checklist(owner,ids.Two,'restore'),{code:'42501'});

  // Removed rows do not pile up: the next removal drops the expired ones.
  await checklist(owner,ids.One,'delete');
  await ctx.db.query("update public.organization_task_checklist set deleted_at = now() - interval '2 days' where id=$1",[ids.One]);
  await checklist(owner,ids.Three,'delete');
  assert.deepEqual((await ctx.db.query('select title from public.organization_task_checklist order by created_at')).rows,
    [{title:'Two'},{title:'Three'}]);
});
