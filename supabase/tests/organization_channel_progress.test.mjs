import assert from 'node:assert/strict';
import test from 'node:test';
import { createSupabaseTestDb } from './pglite_supabase_harness.mjs';

const owner = 'd0000000-0000-4000-8000-000000000001';
const viewer = 'd0000000-0000-4000-8000-000000000002';
const outsider = 'd0000000-0000-4000-8000-000000000003';

test('channel progress applies the same RLS and filters to counts and tasks', async (t) => {
  const ctx=await createSupabaseTestDb();
  t.after(()=>ctx.db.close());
  for (const [id,name] of [[owner,'owner'],[viewer,'viewer'],[outsider,'outsider']]) {
    await ctx.createAuthUser({id,name,email:name+'@example.com'});
  }
  const call=(uid,sql,args=[])=>ctx.asUser(uid,tx=>tx.query(sql,args));
  const value=async (uid,sql,args=[]) => (await call(uid,sql,args)).rows[0].value;
  const org=await value(owner,"select public.create_organization('Studio','') as value");
  const channel=await value(owner,"select public.manage_organization_scope($1,null,null,'channel','save','Design') as value",[org]);
  const makeRoom=name=>value(owner,"select public.manage_organization_scope($1,$2,null,'room','save',$3) as value",[org,channel,name]);
  const room=await makeRoom('Visible'), hidden=await makeRoom('Restricted');
  await ctx.db.query("insert into public.organization_members(organization_id,user_id,role) values ($1,$2,'viewer')",[org,viewer]);
  await call(owner,"select public.set_organization_scope_member($1,$2,$3,$4,'viewer')",[org,channel,room,viewer]);
  const progress=(uid,scope=null,assignee=null,status=null)=>value(uid,
    'select public.organization_channel_progress($1,$2,$3,$4) as value',[channel,scope,assignee,status]);
  const list=async (uid,scope=null,assignee=null,status=null)=>(await call(uid,
    'select id from public.list_organization_channel_tasks($1,$2,$3,$4) order by id',[channel,scope,assignee,status])).rows;
  const task=(target,title,assignee=null)=>value(owner,
    'select public.save_organization_task($1,null,$2::jsonb) as value',[target,JSON.stringify({title,assignee_id:assignee})]);

  const empty={total:0,todo:0,in_progress:0,completed:0,completion_percent:0};
  assert.deepEqual(await progress(viewer),empty);
  const first=await task(room,'Research',owner);
  await task(room,'Outline');
  await task(hidden,'Secret');
  const removed=await task(room,'Discard');
  await call(owner,'select public.archive_organization_task($1)',[removed]);
  await call(owner,"select public.set_organization_task_status($1,'completed')",[first]);
  assert.deepEqual(await progress(viewer),{total:2,todo:1,in_progress:0,completed:1,completion_percent:50});
  assert.equal((await progress(owner)).total,3);
  assert.equal((await progress(viewer,room,owner,'completed')).completion_percent,100);
  assert.deepEqual(await list(viewer,room,owner,'completed'),[{id:first}]);

  // Dashboard includes RLS-scoped overdue and per-room breakdown.
  await call(owner,"select public.save_organization_task($1,null,$2::jsonb)",[
    room, JSON.stringify({ title: 'Overdue item', due_on: '2020-01-01' }),
  ]);
  await call(owner,"select public.save_organization_task($1,null,$2::jsonb)",[
    hidden, JSON.stringify({ title: 'Hidden overdue', due_on: '2020-01-01' }),
  ]);
  const viewerDash = await value(viewer,
    'select public.organization_channel_dashboard($1,null,null,null,0,50) as value',[channel]);
  assert.equal(viewerDash.progress.total, 3);
  assert.equal(viewerDash.overdue, 1);
  assert.deepEqual(viewerDash.room_summary, [
    { room_id: room, total: 3, completed: 1, overdue: 1 },
  ]);
  const ownerDash = await value(owner,
    'select public.organization_channel_dashboard($1,null,null,null,0,50) as value',[channel]);
  assert.equal(ownerDash.overdue, 2);
  assert.equal(ownerDash.room_summary.length, 2);

  assert.deepEqual(await progress(viewer,hidden),empty);
  assert.deepEqual(await progress(outsider),empty);
  assert.deepEqual(await list(outsider),[]);
  await call(owner,"select public.manage_organization_scope($1,$2,$3,'room','archive',null)",[org,channel,room]);
  assert.deepEqual(await progress(viewer),empty);
});
