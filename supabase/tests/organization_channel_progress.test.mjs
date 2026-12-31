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
  // Room and member filters narrow the figures; status never does, or choosing
  // "Completed" would always read as 100%.
  assert.deepEqual(await progress(viewer,room,null,'completed'),
    {total:2,todo:1,in_progress:0,completed:1,completion_percent:50});
  assert.equal((await progress(viewer,room,owner,'todo')).completion_percent,100);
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

  // Status filters the task list and its own total, not the figures.
  const dash = (uid, scope, assignee, status, start = 0, limit = 50) => value(uid,
    'select public.organization_channel_dashboard($1,$2,$3,$4,$5,$6) as value',
    [channel, scope, assignee, status, start, limit]);
  for (const status of ['todo', 'completed', 'in_progress']) {
    const filtered = await dash(viewer, null, null, status);
    assert.deepEqual(filtered.progress, viewerDash.progress);
    assert.equal(filtered.overdue, 1);
    assert.deepEqual(filtered.room_summary, viewerDash.room_summary);
    assert.equal(filtered.task_count, { todo: 2, completed: 1, in_progress: 0 }[status]);
    assert.equal(filtered.tasks.length, filtered.task_count);
    assert.ok(filtered.tasks.every(item => item.status === status));
  }
  const page = await dash(viewer, null, null, 'todo', 1, 1);
  assert.equal(page.tasks.length, 1);
  assert.equal(page.task_count, 2);
  const mine = await dash(viewer, room, owner, null);
  assert.equal(mine.progress.total, 1);
  assert.equal(mine.task_count, 1);

  // The caller's calendar date decides what is overdue; without one the
  // database date still applies, so installed clients keep working.
  await call(owner,"select public.save_organization_task($1,null,$2::jsonb)",[
    room, JSON.stringify({ title: 'Due soon', due_on: '2030-05-10' }),
  ]);
  const overdueOn = async today => {
    const data = await value(viewer,
      'select public.organization_channel_dashboard(p_channel_id=>$1,p_room_id=>null,p_assignee_id=>null,p_status=>null,p_start=>0,p_limit=>50,p_today=>$2) as value',
      [channel, today]);
    assert.equal(data.room_summary[0].overdue, data.overdue);
    return data.overdue;
  };
  assert.equal(await overdueOn('2030-05-10'), 1);
  assert.equal(await overdueOn('2030-05-11'), 2);
  assert.equal(await overdueOn(null), 1);
  const named = await value(viewer,
    'select public.organization_channel_dashboard(p_channel_id=>$1,p_room_id=>null,p_assignee_id=>null,p_status=>null,p_start=>0,p_limit=>50) as value',
    [channel]);
  assert.equal(named.overdue, 1);
  assert.equal((await ctx.db.query(
    "select count(*)::int as n from pg_proc where proname = 'organization_channel_dashboard'")).rows[0].n, 1);
  await assert.rejects(ctx.asAnon(tx => tx.query(
    'select public.organization_channel_dashboard($1,null,null,null,0,50,null)', [channel])), { code: '42501' });

  assert.deepEqual(await progress(viewer,hidden),empty);
  assert.deepEqual(await progress(outsider),empty);
  assert.deepEqual(await list(outsider),[]);
  await call(owner,"select public.manage_organization_scope($1,$2,$3,'room','archive',null)",[org,channel,room]);
  assert.deepEqual(await progress(viewer),empty);
});
