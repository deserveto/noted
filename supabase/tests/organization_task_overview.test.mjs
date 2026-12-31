import assert from 'node:assert/strict';
import test from 'node:test';
import { createSupabaseTestDb } from './pglite_supabase_harness.mjs';

const owner = 'd1000000-0000-4000-8000-000000000001';
const viewer = 'd1000000-0000-4000-8000-000000000002';
const member = 'd1000000-0000-4000-8000-000000000003';
const outsider = 'd1000000-0000-4000-8000-000000000004';

test('organization task overview counts only rooms the caller can open', async (t) => {
  const ctx = await createSupabaseTestDb();
  t.after(() => ctx.db.close());
  for (const [id, name] of [[owner, 'owner'], [viewer, 'viewer'], [member, 'member'], [outsider, 'outsider']]) {
    await ctx.createAuthUser({ id, name, email: name + '@example.com' });
  }
  const call = (uid, sql, args = []) => ctx.asUser(uid, tx => tx.query(sql, args));
  const value = async (uid, sql, args = []) => (await call(uid, sql, args)).rows[0].value;
  const overview = (uid, org, today = null) => value(uid,
    'select public.organization_task_overview($1,$2) as value', [org, today]);
  const scope = (org, channel, kind, name) => value(owner,
    "select public.manage_organization_scope($1,$2,null,$3,'save',$4) as value", [org, channel, kind, name]);
  const task = async (room, title, status = 'todo', due = null) => {
    const id = await value(owner, 'select public.save_organization_task($1,null,$2::jsonb) as value',
      [room, JSON.stringify({ title, due_on: due })]);
    if (status !== 'todo') await call(owner, 'select public.set_organization_task_status($1,$2)', [id, status]);
    return id;
  };

  const org = await value(owner, "select public.create_organization('PTI','') as value");
  const design = await scope(org, null, 'channel', 'Design');
  const ops = await scope(org, null, 'channel', 'Operations');
  const it = await scope(org, design, 'room', 'IT');
  const marketing = await scope(org, design, 'room', 'Marketing');
  const support = await scope(org, ops, 'room', 'Support');
  await scope(org, ops, 'room', 'Quiet');
  const otherOrg = await value(owner, "select public.create_organization('Other','') as value");
  const otherRoom = await scope(otherOrg, await scope(otherOrg, null, 'channel', 'Elsewhere'), 'room', 'Elsewhere');
  await task(otherRoom, 'Not counted');

  await task(it, 'Done', 'completed', '2020-01-01');
  await task(it, 'Doing', 'in_progress', '2020-01-01');
  await task(marketing, 'Later', 'todo', '2030-05-10');
  await task(support, 'Secret', 'todo', '2020-01-01');
  await call(owner, 'select public.archive_organization_task($1)', [await task(it, 'Archived')]);

  await ctx.db.query("insert into public.organization_members(organization_id,user_id,role) values ($1,$2,'viewer'),($1,$3,'member')", [org, viewer, member]);
  await call(owner, "select public.set_organization_scope_member($1,$2,$3,$4,'viewer')", [org, design, it, viewer]);
  await call(owner, "select public.set_organization_scope_member($1,$2,null,$3,'member')", [org, design, member]);

  const all = await overview(owner, org);
  assert.deepEqual(all.progress, { total: 4, todo: 2, in_progress: 1, completed: 1, completion_percent: 25 });
  assert.equal(all.overdue, 2);
  assert.equal(all.room_count, 4);
  assert.deepEqual(all.rooms, [
    { room_id: it, name: 'IT', channel_name: 'Design', total: 2, completed: 1, overdue: 1 },
    { room_id: support, name: 'Support', channel_name: 'Operations', total: 1, completed: 0, overdue: 1 },
    { room_id: marketing, name: 'Marketing', channel_name: 'Design', total: 1, completed: 0, overdue: 0 },
  ]);
  assert.equal((await overview(owner, org, '2030-05-11')).overdue, 3);
  assert.equal((await overview(owner, org, '2030-05-10')).overdue, 2);

  const seen = await overview(viewer, org);
  assert.deepEqual(seen.progress, { total: 2, todo: 0, in_progress: 1, completed: 1, completion_percent: 50 });
  assert.equal(seen.room_count, 1);
  assert.deepEqual(seen.rooms.map(row => row.name), ['IT']);

  // Same formula and access as the channel overview.
  const channel = await value(member, 'select public.organization_channel_dashboard($1,null,null,null,0,50) as value', [design]);
  const mine = await overview(member, org);
  assert.deepEqual(mine.progress, channel.progress);
  assert.equal(mine.overdue, channel.overdue);
  assert.equal(mine.room_count, 2);

  const nothing = {
    progress: { total: 0, todo: 0, in_progress: 0, completed: 0, completion_percent: 0 },
    overdue: 0, room_count: 0, rooms: [],
  };
  assert.deepEqual(await overview(outsider, org), nothing);
  assert.deepEqual(await overview(viewer, otherOrg), nothing);
  assert.deepEqual(await overview(owner, null), nothing);
  await assert.rejects(ctx.asAnon(tx => tx.query('select public.organization_task_overview($1)', [org])), { code: '42501' });

  // Archived rooms and revoked members drop out at once.
  await call(owner, "select public.manage_organization_scope($1,$2,$3,'room','archive',null)", [org, ops, support]);
  assert.equal((await overview(owner, org)).progress.total, 3);
  await call(owner, "select public.manage_organization_scope($1,$2,null,'channel','archive',null)", [org, ops]);
  assert.equal((await overview(owner, org)).room_count, 2);
  await call(owner, 'select public.set_organization_scope_member($1,$2,$3,$4,null)', [org, design, it, viewer]);
  assert.deepEqual(await overview(viewer, org), nothing);
  await call(owner, 'select public.set_organization_member_role($1,$2,null)', [org, member]);
  assert.deepEqual(await overview(member, org), nothing);
  await call(owner, 'select public.set_organization_archived($1,true)', [org]);
  assert.deepEqual(await overview(owner, org), nothing);
});
