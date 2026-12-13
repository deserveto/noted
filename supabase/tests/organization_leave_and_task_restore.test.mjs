import assert from 'node:assert/strict';
import test from 'node:test';
import { createSupabaseTestDb } from './pglite_supabase_harness.mjs';

const owner = 'd0000000-0000-4000-8000-000000000001';
const member = 'd0000000-0000-4000-8000-000000000002';
const viewer = 'd0000000-0000-4000-8000-000000000003';
const outsider = 'd0000000-0000-4000-8000-000000000004';

test('a member can leave an organization but an owner must transfer or delete instead', async (t) => {
  const ctx = await createSupabaseTestDb();
  t.after(() => ctx.db.close());
  for (const [id, name] of [[owner, 'owner'], [member, 'member'], [viewer, 'viewer'], [outsider, 'outsider']]) {
    await ctx.createAuthUser({ id, name, email: name + '@example.com' });
  }
  const call = (uid, sql, params = []) => ctx.asUser(uid, (tx) => tx.query(sql, params));
  const org = (await call(owner, "select public.create_organization('Studio', '') as id")).rows[0].id;
  await ctx.db.query(
    "insert into public.organization_members(organization_id,user_id,role) values ($1,$2,'member'),($1,$3,'viewer')",
    [org, member, viewer],
  );
  const channel = (await call(owner,
    "select public.manage_organization_scope($1,null,null,'channel','save','Design') as id", [org])).rows[0].id;
  const room = (await call(owner,
    "select public.manage_organization_scope($1,$2,null,'room','save','Workshop') as id", [org, channel])).rows[0].id;
  await call(owner, 'select public.set_organization_scope_member($1,$2,$3,$4,$5)', [org, channel, room, member, 'member']);

  const leave = (uid) => call(uid, 'select public.leave_organization($1)', [org]);
  const role = (uid) => call(uid, 'select public.organization_role($1) as role', [org]);

  await assert.rejects(leave(owner), { code: '42501' });
  await assert.rejects(leave(outsider), { code: '42501' });
  assert.equal((await role(member)).rows[0].role, 'member');
  await leave(member);
  assert.equal((await role(member)).rows[0].role, null);
  await assert.rejects(leave(member), { code: '42501' });
  // The cleanup trigger removes room/channel grants once the membership row is gone.
  const grants = await ctx.db.query(
    'select 1 from public.organization_room_members where room_id = $1 and user_id = $2', [room, member]);
  assert.equal(grants.rows.length, 0);

  assert.equal((await role(viewer)).rows[0].role, 'viewer');
  await leave(viewer);
  assert.equal((await role(viewer)).rows[0].role, null);
});

test('archived tasks are listed and restored only by a room manager or the task creator', async (t) => {
  const ctx = await createSupabaseTestDb();
  t.after(() => ctx.db.close());
  for (const [id, name] of [[owner, 'owner'], [member, 'member'], [viewer, 'viewer'], [outsider, 'outsider']]) {
    await ctx.createAuthUser({ id, name, email: name + '@example.com' });
  }
  const call = (uid, sql, params = []) => ctx.asUser(uid, (tx) => tx.query(sql, params));
  const value = async (uid, sql, params = []) => (await call(uid, sql, params)).rows[0].value;
  const org = await value(owner, "select public.create_organization('Studio', '') as value");
  const channel = await value(owner,
    "select public.manage_organization_scope($1,null,null,'channel','save','Design') as value", [org]);
  const room = await value(owner,
    "select public.manage_organization_scope($1,$2,null,'room','save','Workshop') as value", [org, channel]);
  await ctx.db.query(
    "insert into public.organization_members(organization_id,user_id,role) values ($1,$2,'member'),($1,$3,'viewer')",
    [org, member, viewer],
  );
  await call(owner, 'select public.set_organization_scope_member($1,$2,$3,$4,$5)', [org, channel, room, member, 'member']);
  await call(owner, 'select public.set_organization_scope_member($1,$2,$3,$4,$5)', [org, channel, room, viewer, 'viewer']);

  const save = (uid, fields) => value(uid, "select public.save_organization_task($1,null,$2::jsonb) as value",
    [room, JSON.stringify(fields)]);
  const ownerTask = await save(owner, { title: 'Ship', description: '' });
  const memberTask = await save(member, { title: 'Draft', description: '' });
  await call(owner, 'select public.archive_organization_task($1)', [ownerTask]);
  await call(member, 'select public.archive_organization_task($1)', [memberTask]);

  const archived = (uid) => call(uid, 'select id from public.list_archived_organization_tasks($1)', [room]);
  assert.equal((await archived(owner)).rows.length, 2);
  assert.equal((await archived(member)).rows.length, 1);
  assert.equal((await archived(viewer)).rows.length, 0);
  assert.equal((await archived(outsider)).rows.length, 0);

  const restore = (uid, task) => call(uid, 'select public.restore_organization_task($1)', [task]);
  // A member who did not create the task, and is not a manager, cannot restore it.
  await assert.rejects(restore(member, ownerTask), { code: '42501' });
  await assert.rejects(restore(viewer, memberTask), { code: '42501' });
  await assert.rejects(restore(outsider, ownerTask), { code: '42501' });
  // The creating member can restore their own task even without manager access.
  await restore(member, memberTask);
  assert.equal((await call(owner, 'select archived_at from public.organization_tasks where id = $1', [memberTask])).rows[0].archived_at, null);
  // The room manager can restore anyone's task.
  await restore(owner, ownerTask);
  assert.equal((await call(owner, 'select archived_at from public.organization_tasks where id = $1', [ownerTask])).rows[0].archived_at, null);
  assert.equal((await archived(owner)).rows.length, 0);
});
