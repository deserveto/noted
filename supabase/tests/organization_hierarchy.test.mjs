import assert from 'node:assert/strict';
import test from 'node:test';
import { createHash, randomBytes } from 'node:crypto';
import { createSupabaseTestDb } from './pglite_supabase_harness.mjs';

const owner = 'a0000000-0000-4000-8000-000000000001';
const manager = 'a0000000-0000-4000-8000-000000000002';
const roomManager = 'a0000000-0000-4000-8000-000000000003';
const viewer = 'a0000000-0000-4000-8000-000000000004';
const outsider = 'a0000000-0000-4000-8000-000000000005';

test('channel and room scopes enforce parent tenant, manager limits and revocation', async (t) => {
  const ctx = await createSupabaseTestDb();
  t.after(() => ctx.db.close());
  for (const [id, name] of [[owner, 'owner'], [manager, 'manager'], [roomManager, 'roommanager'], [viewer, 'viewer'], [outsider, 'outsider']]) {
    await ctx.createAuthUser({ id, name, email: name + '@example.com' });
  }
  const call = (uid, sql, params = []) => ctx.asUser(uid, (tx) => tx.query(sql, params));
  const id = async (promise) => (await promise).rows[0].id;
  const org = await id(call(owner, "select public.create_organization('Studio', '') as id"));
  const other = await id(call(outsider, "select public.create_organization('Other', '') as id"));
  await ctx.db.query(
    "insert into public.organization_members(organization_id, user_id, role) values ($1, $2, 'member'), ($1, $3, 'member'), ($1, $4, 'viewer')",
    [org, manager, roomManager, viewer]);

  const save = (uid, organization, channel, room, kind, action, name) => call(uid,
    'select public.manage_organization_scope($1, $2, $3, $4, $5, $6) as id',
    [organization, channel, room, kind, action, name ?? null]);
  const grant = (uid, organization, channel, room, target, role) => call(uid,
    'select public.set_organization_scope_member($1, $2, $3, $4, $5)',
    [organization, channel, room, target, role]);
  const list = async (uid, type) => (await call(uid,
    type === 'channel' ? 'select id from public.organization_channels order by name' : 'select id from public.organization_rooms order by name',
  )).rows.map((row) => row.id);

  const channel = await id(save(owner, org, null, null, 'channel', 'save', 'Design'));
  const secondChannel = await id(save(owner, org, null, null, 'channel', 'save', 'Marketing'));
  const otherChannel = await id(save(outsider, other, null, null, 'channel', 'save', 'Private'));
  await assert.rejects(save(owner, org, otherChannel, null, 'room', 'save', 'Forged'), { code: '42501' });

  await grant(owner, org, channel, null, manager, 'manager');
  await assert.rejects(grant(owner, org, channel, null, viewer, 'manager'), { code: '42501' });
  await assert.rejects(save(manager, org, secondChannel, null, 'channel', 'save', 'Forged'), { code: '42501' });
  await assert.rejects(save(roomManager, org, channel, null, 'room', 'save', 'Forged'), { code: '42501' });

  const firstRoom = await id(save(manager, org, channel, null, 'room', 'save', 'Assets'));
  const secondRoom = await id(save(owner, org, channel, null, 'room', 'save', 'Review'));
  assert.equal((await ctx.db.query(
    'select role from public.organization_room_members where room_id = $1 and user_id = $2', [firstRoom, manager],
  )).rows[0].role, 'manager');

  await grant(manager, org, channel, firstRoom, roomManager, 'manager');
  await grant(roomManager, org, channel, firstRoom, viewer, 'viewer');
  assert.deepEqual(await list(viewer, 'room'), [firstRoom]);
  assert.deepEqual(await list(viewer, 'channel'), [channel]);
  assert.deepEqual(await list(manager, 'room'), [firstRoom, secondRoom]);
  assert.deepEqual(await list(outsider, 'room'), []);
  await assert.rejects(grant(roomManager, org, channel, secondRoom, viewer, 'viewer'), { code: '42501' });
  await assert.rejects(grant(roomManager, org, channel, null, viewer, 'viewer'), { code: '42501' });
  await assert.rejects(save(viewer, org, channel, firstRoom, 'room', 'save', 'Forged'), { code: '42501' });

  await save(owner, org, channel, null, 'channel', 'archive');
  assert.deepEqual(await list(viewer, 'channel'), []);
  assert.deepEqual(await list(manager, 'room'), []);
  await save(owner, org, channel, null, 'channel', 'restore');
  assert.deepEqual(await list(viewer, 'room'), [firstRoom]);

  await call(owner, 'select public.set_organization_member_role($1, $2, null)', [org, roomManager]);
  assert.deepEqual(await list(roomManager, 'room'), []);
  assert.equal((await ctx.db.query(
    'select count(*)::int as count from public.organization_room_members where user_id = $1', [roomManager],
  )).rows[0].count, 0);
});

test('scoped invitation grants only the intended room and stops working if the inviter loses it', async (t) => {
  const ctx = await createSupabaseTestDb();
  t.after(() => ctx.db.close());
  for (const [id, name] of [[owner, 'owner'], [manager, 'manager'], [viewer, 'viewer'], [outsider, 'outsider']]) {
    await ctx.createAuthUser({ id, name, email: name + '@example.com' });
  }
  await ctx.db.exec('update auth.users set email_confirmed_at = now()');
  const call = (uid, sql, params = []) => ctx.asUser(uid, (tx) => tx.query(sql, params));
  const org = (await call(owner, "select public.create_organization('Studio', '') as id")).rows[0].id;
  await ctx.db.query("insert into public.organization_members values ($1, $2, 'member', now())", [org, manager]);
  const scope = async (channel, kind, name) => (await call(owner,
    "select public.manage_organization_scope($1, $2, null, $3, 'save', $4) as id", [org, channel, kind, name],
  )).rows[0].id;
  const channel = await scope(null, 'channel', 'Design');
  const room = await scope(channel, 'room', 'Research');
  await scope(channel, 'room', 'Siblings');
  await call(owner, "select public.set_organization_scope_member($1, $2, $3, $4, 'manager')", [org, channel, room, manager]);

  const invite = async (email, role = 'viewer') => {
    const token = randomBytes(32).toString('hex');
    const digest = createHash('sha256').update(token).digest('hex');
    await ctx.asService((tx) => tx.query(
      'select public.prepare_organization_scoped_invitation($1, $2, $3, $4, $5, $6, $7)',
      [org, manager, email, role, digest, channel, room],
    ));
    return token;
  };
  await assert.rejects(invite('viewer@example.com', 'manager'), { code: '42501' });
  const code = await invite('viewer@example.com');
  await call(viewer, 'select public.respond_to_organization_invitation($1, true)', [code]);
  const result = await call(viewer, 'select id from public.organization_rooms');
  assert.deepEqual(result.rows, [{ id: room }]);

  const revokedCode = await invite('outsider@example.com');
  await call(owner, 'select public.set_organization_scope_member($1, $2, $3, $4, null)',
    [org, channel, room, manager]);
  await assert.rejects(call(outsider, 'select public.respond_to_organization_invitation($1, true)', [revokedCode]),
    { code: '42501' });
});
