import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import test from 'node:test';
import { createSupabaseTestDb } from './pglite_supabase_harness.mjs';

const id = n => `d100000${n}-0000-4000-8000-000000000000`;
const [owner, admin, manager, member, viewer, outsider] = [1, 2, 3, 4, 5, 6].map(id);

async function setup(t) {
  const ctx = await createSupabaseTestDb();
  t.after(() => ctx.db.close());
  for (const [uid, name] of [[owner, 'owner'], [admin, 'admin'], [manager, 'manager'], [member, 'member'], [viewer, 'viewer'], [outsider, 'outsider']]) {
    await ctx.createAuthUser({ id: uid, name, email: name + '@example.com' });
    await ctx.db.query('update auth.users set email_confirmed_at = now() where id = $1', [uid]);
  }
  const rows = async (uid, sql, args = []) => (await ctx.asUser(uid, tx => tx.query(sql, args))).rows;
  const value = async (uid, sql, args) => (await rows(uid, sql, args))[0].v;
  const org = await value(owner, "select create_organization('PTI','') v");
  await ctx.db.query("insert into organization_members(organization_id,user_id,role) values($1,$2,'admin'),($1,$3,'member'),($1,$4,'member'),($1,$5,'viewer')", [org, admin, manager, member, viewer]);
  const room = (uid, name, channel = null, target = org) => value(uid, 'select create_organization_room($1,$2,$3) v', [target, channel, name]);
  const channel = (uid, action, channelId, name = null) =>
    value(uid, "select manage_organization_scope($1,$2,null,'channel',$3,$4) v", [org, channelId, action, name]);
  const count = async table => (await ctx.db.query(`select count(*)::int c from ${table}`)).rows[0].c;
  return { ctx, rows, value, org, room, channel, count };
}

test('the first room brings its channel along and later rooms reuse it', async t => {
  const { ctx, room, count } = await setup(t);
  const it = await room(owner, ' IT ');
  const support = await room(admin, 'Support');
  assert.equal(it.channel_id, support.channel_id);
  assert.equal(await count('organization_channels'), 1);
  const stored = await ctx.db.query('select r.name, c.name as channel from organization_rooms r join organization_channels c on c.id=r.channel_id order by r.name');
  assert.deepEqual(stored.rows, [{ name: 'IT', channel: 'General' }, { name: 'Support', channel: 'General' }]);
  const managers = await ctx.db.query('select user_id, role from organization_room_members where room_id=$1', [support.room_id]);
  assert.deepEqual(managers.rows, [{ user_id: admin, role: 'manager' }]);
});

test('a failed room does not leave an empty channel behind', async t => {
  const { room, count } = await setup(t);
  await assert.rejects(room(owner, '   '), /name of up to 100/);
  assert.equal(await count('organization_channels'), 0);
});

test('only people who manage the area can create a room', async t => {
  const { ctx, org, room, channel } = await setup(t);
  for (const uid of [manager, member, viewer, outsider]) {
    await assert.rejects(room(uid, 'No'), { code: '42501' });
  }
  const first = await room(owner, 'IT');
  await ctx.db.query("insert into organization_channel_members(organization_id,channel_id,user_id,role) values($1,$2,$3,'manager'),($1,$2,$4,'member')", [org, first.channel_id, manager, member]);
  assert.equal((await room(manager, 'Helpdesk', first.channel_id)).channel_id, first.channel_id);
  await assert.rejects(room(manager, 'No channel given'), { code: '42501' });
  await assert.rejects(room(member, 'No', first.channel_id), { code: '42501' });
  await assert.rejects(room(outsider, 'No', first.channel_id), { code: '42501' });

  const second = await channel(owner, 'save', null, 'Sales');
  await assert.rejects(room(owner, 'Where?'), { code: '22023' });
  await assert.rejects(room(manager, 'Not mine', second), { code: '42501' });
  assert.equal((await room(owner, 'Partners', second)).channel_id, second);

  const other = (await ctx.asUser(outsider, tx => tx.query("select create_organization('Other','') v"))).rows[0].v;
  await assert.rejects(room(outsider, 'Cross', second, other), { code: '42501' });
});

test('archived channels do not count, and archived organizations take no rooms', async t => {
  const { ctx, org, room, channel } = await setup(t);
  const first = await room(owner, 'IT');
  await channel(owner, 'archive', first.channel_id);
  const next = await room(owner, 'New start');
  assert.notEqual(next.channel_id, first.channel_id);
  await assert.rejects(room(owner, 'Closed', first.channel_id), { code: '42501' });
  await ctx.db.query('update organizations set archived_at = now() where id = $1', [org]);
  await assert.rejects(room(owner, 'Late'), { code: '42501' });
});

test('notifications, emails and invitations name a channel only when there are several', async t => {
  const { ctx, rows, value, org, room, channel } = await setup(t);
  const it = await room(owner, 'IT');
  const latest = async uid => (await rows(uid, "select title, body from notifications where type='organization' order by created_at desc, id limit 1"))[0];
  const grant = (channelId, roomId, uid, role) =>
    value(owner, 'select set_organization_scope_member($1,$2,$3,$4,$5) v', [org, channelId, roomId, uid, role]);

  await grant(it.channel_id, it.room_id, member, 'member');
  assert.match((await latest(member)).body, / PTI \/ IT$/);
  await grant(it.channel_id, null, manager, 'member');
  assert.deepEqual(await latest(manager), { title: 'Room access updated', body: 'You received access to all rooms. PTI' });
  const location = async uid => {
    const n = (await ctx.db.query("select id from notifications where user_id=$1 and organization_event is not null order by created_at desc limit 1", [uid])).rows[0].id;
    return (await ctx.asService(tx => tx.query('select organization_activity_location($1) v', [n]))).rows[0].v;
  };
  assert.deepEqual([(await location(member)).channel, (await location(member)).room], [null, 'IT']);

  const invite = async (code, channelId, roomId) => (await ctx.asService(tx => tx.query(
    "select prepare_organization_scoped_invitation(p_organization_id=>$1,p_inviter_id=>$2,p_email=>'outsider@example.com',p_role=>'member',p_token_hash=>$3,p_channel_id=>$4,p_room_id=>$5) v",
    [org, owner, createHash('sha256').update(code).digest('hex'), channelId, roomId]))).rows[0].v;
  const roomInvite = await invite('a'.repeat(64), it.channel_id, it.room_id);
  assert.equal(roomInvite.scopeName, 'IT');
  assert.equal((await invite('b'.repeat(64), it.channel_id, null)).scopeName, null);
  const invitation = roomInvite.id;
  const preview = () => value(outsider, 'select preview_organization_invitation_by_id($1) v', [invitation]);
  assert.equal((await preview()).shows_channels, false);
  assert.equal((await preview()).room_name, 'IT');
  assert.equal((await value(outsider, 'select preview_organization_invitation($1) v', ['a'.repeat(64)])).shows_channels, false);

  await channel(owner, 'save', null, 'Sales');
  assert.equal((await preview()).shows_channels, true);
  await ctx.db.query("update organization_invitations set status='revoked' where scope_room_id is null");
  assert.equal((await invite('c'.repeat(64), it.channel_id, null)).scopeName, 'General');
  await grant(it.channel_id, it.room_id, viewer, 'viewer');
  assert.match((await latest(viewer)).body, / PTI \/ General \/ IT$/);

  await assert.rejects(rows(member, 'select preview_organization_invitation_by_id($1) v', [invitation]), { code: '42501' });
  await assert.rejects(rows(outsider, 'select organization_invitation_preview($1) v', [invitation]), { code: '42501' });
  await assert.rejects(rows(outsider, 'select organization_shows_channels($1) v', [org]), { code: '42501' });
  await assert.rejects(rows(outsider, 'select organization_area_path($1,null,null) v', [org]), { code: '42501' });
});
