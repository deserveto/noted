import assert from 'node:assert/strict';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import test from 'node:test';

import { createSupabaseTestDb } from './pglite_supabase_harness.mjs';

const inboxMigration = '20261231000012_organization_invitation_inbox.sql';

async function setup(t, options) {
  const ctx = await createSupabaseTestDb(options);
  t.after(() => ctx.db.close());
  const user = async (name, { verified = true, email = name + '@example.com' } = {}) => {
    const id = randomUUID();
    await ctx.createAuthUser({ id, name, email });
    if (verified) await ctx.db.query('update auth.users set email_confirmed_at = now() where id = $1', [id]);
    return id;
  };
  const rows = async (uid, sql, params = []) =>
    (await ctx.asUser(uid, tx => tx.query(sql, params))).rows;
  const call = async (uid, sql, params = []) =>
    (await rows(uid, 'select public.' + sql + ' as value', params))[0].value;
  const owner = await user('owner');
  const org = await call(owner, "create_organization('Studio', '')");
  const scope = (kind, name, channel = null) => call(owner,
    "manage_organization_scope($1,$2,null,$3,'save',$4)", [org, channel, kind, name]);
  const channel = await scope('channel', 'Design');
  const room = await scope('room', 'Print', channel);
  const secondRoom = await scope('room', 'Web', channel);
  const archive = (action, room = null) => call(owner,
    'manage_organization_scope($1,$2,$3,$4,$5,null)', [org, channel, room, room ? 'room' : 'channel', action]);

  async function invite(email, role, { area = [], inviter = owner } = {}) {
    const token = randomBytes(32).toString('hex');
    const digest = createHash('sha256').update(token).digest('hex');
    const args = [org, inviter, email, role, digest];
    const result = await ctx.asService(tx => area.length
      ? tx.query('select public.prepare_organization_scoped_invitation($1,$2,$3,$4,$5,$6,$7) as invite',
        [...args, area[0], area[1] ?? null])
      : tx.query('select public.prepare_organization_invitation($1,$2,$3,$4,$5) as invite', args));
    return { id: result.rows[0].invite.id, token };
  }
  return {
    ...ctx, user, rows, call, owner, org, channel, room, secondRoom, scope, archive, invite,
    join: (uid, role = 'member') => ctx.db.query(
      'insert into public.organization_members(organization_id,user_id,role) values ($1,$2,$3)', [org, uid, role]),
    grant: (uid, role, [channelId, roomId = null], actor = owner) => call(actor,
      'set_organization_scope_member($1,$2,$3,$4,$5)', [org, channelId, roomId, uid, role]),
    preview: (uid, id) => call(uid, 'preview_organization_invitation_by_id($1)', [id]),
    respond: (uid, id, accept = true) => call(uid, 'respond_to_organization_invitation_by_id($1,$2)', [id, accept]),
    respondToken: (uid, token, accept = true) => call(uid, 'respond_to_organization_invitation($1,$2)', [token, accept]),
    orgRole: uid => call(uid, 'organization_role($1)', [org]),
    roomRole: (uid, id) => call(uid, 'organization_scope_role($1,$2)', [channel, id]),
    status: async id => (await ctx.db.query(
      'select status from public.organization_invitations where id = $1', [id])).rows[0].status,
    inbox: uid => rows(uid,
      "select id, entity_id, body from public.notifications where organization_event = 'invitation'"),
  };
}

test('an invitation can be reviewed and answered from Activity without its code', async t => {
  const f = await setup(t);
  const guest = await f.user('guest');
  const invitation = await f.invite('guest@example.com', 'member', { area: [f.channel, f.room] });
  const [activity] = await f.inbox(guest);
  assert.equal(activity.entity_id, invitation.id);
  assert.match(activity.body, /^Open to review and respond, or use your invitation code\. Studio \/ Design \/ Print$/);

  const byId = await f.preview(guest, invitation.id);
  const byToken = await f.call(guest, 'preview_organization_invitation($1)', [invitation.token]);
  assert.deepEqual(byId, byToken);
  assert.equal(byId.room_name, 'Print');
  assert.equal(await f.status(invitation.id), 'pending');

  assert.equal(await f.respond(guest, invitation.id), 'accepted');
  assert.equal(await f.roomRole(guest, f.room), 'member');
  assert.equal(await f.roomRole(guest, f.secondRoom), null);
  await assert.rejects(f.respond(guest, invitation.id), { code: '42501' });
  await assert.rejects(f.respondToken(guest, invitation.token), { code: '42501' });
});

test('answering by invitation ID keeps every check of the code path', async t => {
  const f = await setup(t);
  const guest = await f.user('guest');
  const outsider = await f.user('outsider');
  const admin = await f.user('admin');
  const viewer = await f.user('viewer');
  await f.join(admin, 'admin');
  await f.join(viewer, 'viewer');
  const refused = async (uid, id) => {
    await assert.rejects(f.preview(uid, id), { code: '42501' });
    await assert.rejects(f.respond(uid, id), { code: '42501' });
    await assert.rejects(f.respond(uid, id, false), { code: '42501' });
  };

  const live = await f.invite('guest@example.com', 'member', { inviter: admin });
  for (const uid of [outsider, viewer, admin, f.owner]) await refused(uid, live.id);
  await refused(guest, randomUUID());
  await refused(guest, null);
  await assert.rejects(f.respond(guest, live.id, null), { code: '42501' });
  await assert.rejects(f.asAnon(tx => tx.query('select public.preview_organization_invitation_by_id($1)', [live.id])));
  await assert.rejects(f.asAnon(tx => tx.query('select public.respond_to_organization_invitation_by_id($1, true)', [live.id])));

  await f.db.query('update auth.users set email_confirmed_at = null where id = $1', [guest]);
  await refused(guest, live.id);
  await f.db.query('update auth.users set email_confirmed_at = now() where id = $1', [guest]);

  await f.db.query('update public.organization_invitations set recipient_id = $2 where id = $1', [live.id, outsider]);
  await refused(guest, live.id);
  await refused(outsider, live.id);
  await f.db.query('update public.organization_invitations set recipient_id = $2 where id = $1', [live.id, guest]);

  await f.call(f.owner, 'set_organization_archived($1, true)', [f.org]);
  await refused(guest, live.id);
  await f.call(f.owner, 'set_organization_archived($1, false)', [f.org]);

  await f.db.query("update public.organization_invitations set expires_at = now() - interval '1 second' where id = $1", [live.id]);
  await refused(guest, live.id);
  await f.db.query("update public.organization_invitations set expires_at = now() + interval '1 day' where id = $1", [live.id]);

  assert.equal((await f.preview(guest, live.id)).role, 'member');
  await f.call(f.owner, 'set_organization_member_role($1,$2,null)', [f.org, admin]);
  await refused(guest, live.id);

  await f.join(guest, 'member');
  await f.grant(guest, 'member', [f.channel, f.room]);
  const conflict = await f.invite('guest@example.com', 'viewer', { area: [f.channel, f.room] });
  assert.equal((await f.preview(guest, conflict.id)).role_conflict, true);
  await assert.rejects(f.respond(guest, conflict.id), { code: 'P8701' });
  assert.equal(await f.status(conflict.id), 'pending');
  assert.equal(await f.respond(guest, conflict.id, false), 'declined');
  assert.equal(await f.roomRole(guest, f.room), 'member');
});

test('verifying an invited address later adds one Activity entry', async t => {
  const f = await setup(t);
  await f.invite('later@example.com', 'member');
  await f.invite('later@example.com', 'viewer', { area: [f.channel, f.room] });
  const later = await f.user('later', { verified: false });
  assert.deepEqual(await f.inbox(later), []);
  const verify = () => f.db.query('update auth.users set email_confirmed_at = now() where id = $1', [later]);
  await verify();
  assert.equal((await f.inbox(later)).length, 2);
  await verify();
  await f.db.query('update auth.users set email_confirmed_at = null where id = $1', [later]);
  await verify();
  assert.equal((await f.inbox(later)).length, 2);

  await f.invite('moved@example.com', 'member');
  const mover = await f.user('mover');
  assert.deepEqual(await f.inbox(mover), []);
  await f.db.query("update auth.users set email = 'moved@example.com' where id = $1", [mover]);
  assert.equal((await f.inbox(mover)).length, 1);

  await f.invite('instant@example.com', 'member');
  const instant = randomUUID();
  await f.db.query(
    "insert into auth.users(id, email, email_confirmed_at) values ($1, 'instant@example.com', now())", [instant]);
  assert.equal((await f.inbox(instant)).length, 1);
});

test('the migration rewrites pending Activity entries and adds missing ones', async t => {
  const owner = randomUUID();
  const known = randomUUID();
  const late = randomUUID();
  const f = await setup(t, {
    async beforeMigration(db, file) {
      if (file !== inboxMigration) return;
      for (const [id, email, verified] of [[owner, 'first@example.com', true], [known, 'known@example.com', true], [late, 'late@example.com', false]]) {
        await db.query('insert into auth.users(id, email, email_confirmed_at) values ($1, $2, $3)',
          [id, email, verified ? new Date() : null]);
      }
      const org = (await db.query("insert into public.organizations(owner_id, name) values ($1, 'Early') returning id", [owner])).rows[0].id;
      for (const email of ['known@example.com', 'late@example.com']) {
        await db.query("insert into public.organization_invitations(organization_id, inviter_id, email, role, token_hash) values ($1, $2, $3, 'member', $4)",
          [org, owner, email, randomBytes(32).toString('hex')]);
      }
      await db.query('update auth.users set email_confirmed_at = now() where id = $1', [late]);
      const before = (await db.query('select user_id, body from public.notifications')).rows;
      assert.deepEqual(before.map(row => row.user_id), [known]);
      assert.match(before[0].body, /code from your invitation email/);
    },
  });
  for (const uid of [known, late]) {
    const entries = await f.inbox(uid);
    assert.equal(entries.length, 1);
    assert.equal(entries[0].body, 'Open to review and respond, or use your invitation code. Early');
  }
});

test('one person can hold a pending invitation in each area', async t => {
  const f = await setup(t);
  const guest = await f.user('guest');
  const areas = [[], [f.channel], [f.channel, f.room], [f.channel, f.secondRoom]];
  for (const area of areas) {
    await f.invite('guest@example.com', 'member', { area });
    await assert.rejects(f.invite('guest@example.com', 'viewer', { area }), { code: '23505' });
  }
  await f.db.exec("update public.organization_invitations set expires_at = now() - interval '1 day'");
  const fresh = [];
  for (const area of areas) fresh.push(await f.invite('guest@example.com', 'member', { area }));
  for (const { id } of fresh) assert.equal(await f.respond(guest, id), 'accepted');
  assert.equal(await f.orgRole(guest), 'member');
});

test('accepting several invitations never lowers a role, in either order', async t => {
  const f = await setup(t);
  for (const viewerFirst of [true, false]) {
    const name = viewerFirst ? 'first' : 'second';
    const guest = await f.user(name);
    const email = name + '@example.com';
    const viewer = await f.invite(email, 'viewer', { area: [f.channel, f.room] });
    const member = await f.invite(email, 'member', { area: [f.channel, f.secondRoom] });
    for (const { id } of viewerFirst ? [viewer, member] : [member, viewer]) {
      assert.equal(await f.respond(guest, id), 'accepted');
    }
    assert.equal(await f.orgRole(guest), 'member');
    assert.equal(await f.roomRole(guest, f.room), 'viewer');
    assert.equal(await f.roomRole(guest, f.secondRoom), 'member');
  }

  const alone = await f.user('alone');
  await f.respond(alone, (await f.invite('alone@example.com', 'viewer', { area: [f.channel, f.room] })).id);
  assert.equal(await f.orgRole(alone), 'viewer');

  // An explicit organization-level Viewer offer outranks a scoped writable one.
  const readOnly = await f.user('readonly');
  await f.invite('readonly@example.com', 'viewer');
  await f.invite('readonly@example.com', 'member', { area: [f.channel, f.secondRoom] });
  await f.respond(readOnly, (await f.invite('readonly@example.com', 'viewer', { area: [f.channel, f.room] })).id);
  assert.equal(await f.orgRole(readOnly), 'viewer');

  // An offer whose inviter lost access must not influence the role.
  const lapsed = await f.user('lapsed');
  const manager = await f.user('manager');
  await f.join(manager);
  await f.grant(manager, 'manager', [f.channel, f.secondRoom]);
  await f.invite('lapsed@example.com', 'member', { area: [f.channel, f.secondRoom], inviter: manager });
  await f.archive('archive', f.secondRoom);
  await f.respond(lapsed, (await f.invite('lapsed@example.com', 'viewer', { area: [f.channel, f.room] })).id);
  assert.equal(await f.orgRole(lapsed), 'viewer');
});

test('ownership transfer keeps assigned tasks and pending invitations', async t => {
  const f = await setup(t);
  const next = await f.user('next');
  const guest = await f.user('guest');
  await f.join(next, 'admin');
  const task = (room, assignee) => f.call(f.owner, 'save_organization_task($1,null,$2::jsonb)',
    [room, JSON.stringify({ title: 'Review', assignee_id: assignee })]);
  const tasks = {
    [await task(f.room, next)]: next,
    [await task(f.secondRoom, next)]: next,
    [await task(f.room, f.owner)]: f.owner,
  };
  await f.archive('archive', f.secondRoom);
  const sent = await f.invite('guest@example.com', 'member', { inviter: next });
  const received = await f.invite('next@example.com', 'manager', { area: [f.channel, f.room] });
  const fromFormerOwner = await f.invite('guest@example.com', 'viewer', { area: [f.channel, f.room] });
  const adminOffer = await f.invite('future@example.com', 'admin');

  await f.call(f.owner, 'transfer_organization_ownership($1,$2)', [f.org, next]);

  assert.equal(await f.orgRole(next), 'owner');
  assert.equal(await f.orgRole(f.owner), 'admin');
  const assigned = (await f.db.query('select id, assignee_id from public.organization_tasks')).rows;
  assert.deepEqual(Object.fromEntries(assigned.map(row => [row.id, row.assignee_id])), tasks);
  for (const { id } of [sent, received, fromFormerOwner]) assert.equal(await f.status(id), 'pending');
  // The former owner is now an admin and may no longer offer the Admin role.
  assert.equal(await f.status(adminOffer.id), 'revoked');
  await f.invite('future@example.com', 'admin', { inviter: next });
  assert.equal(await f.respond(guest, sent.id), 'accepted');

  // Losing membership without becoming the owner still clears both.
  await f.call(next, 'set_organization_member_role($1,$2,null)', [f.org, f.owner]);
  assert.equal(await f.status(fromFormerOwner.id), 'revoked');
  assert.equal((await f.db.query('select count(*)::int as n from public.organization_tasks where assignee_id = $1', [f.owner])).rows[0].n, 0);
});

test('removing a direct room grant leaves a separate channel invitation alone', async t => {
  const f = await setup(t);
  const member = await f.user('member');
  await f.join(member);
  await f.grant(member, 'member', [f.channel, f.room]);
  const roomInvite = await f.invite('member@example.com', 'viewer', { area: [f.channel, f.room] });
  const channelInvite = await f.invite('member@example.com', 'member', { area: [f.channel] });
  await f.grant(member, null, [f.channel, f.room]);
  assert.equal(await f.status(roomInvite.id), 'revoked');
  assert.equal(await f.status(channelInvite.id), 'pending');
});

test('owners and admins see and revoke channel and room invitations, including archived areas', async t => {
  const f = await setup(t);
  const [admin, member, viewer, manager, outsider] = await Promise.all(
    ['admin', 'member', 'viewer', 'manager', 'outsider'].map(name => f.user(name)));
  await f.join(admin, 'admin');
  await f.join(member);
  await f.join(viewer, 'viewer');
  await f.join(manager);
  await f.grant(manager, 'manager', [f.channel]);
  await f.invite('organization@example.com', 'member');
  const channelInvite = await f.invite('channel@example.com', 'manager', { area: [f.channel] });
  const roomInvite = await f.invite('room@example.com', 'viewer', { area: [f.channel, f.room] });
  const list = (uid, org = f.org) => f.rows(uid,
    'select * from public.list_organization_area_invitations($1) order by email', [org]);

  for (const uid of [f.owner, admin]) {
    const items = await list(uid);
    assert.deepEqual(items.map(i => [i.id, i.scope_role, i.status, i.channel_name, i.room_name, i.area_archived]), [
      [channelInvite.id, 'manager', 'pending', 'Design', null, false],
      [roomInvite.id, 'viewer', 'pending', 'Design', 'Print', false],
    ]);
  }
  for (const uid of [member, viewer, manager, outsider]) assert.deepEqual(await list(uid), []);
  const otherOrg = await f.call(outsider, "create_organization('Other', '')");
  assert.deepEqual(await list(outsider, otherOrg), []);
  assert.deepEqual(await list(outsider), []);
  await assert.rejects(f.asAnon(tx => tx.query('select * from public.list_organization_area_invitations($1)', [f.org])));

  await f.archive('archive');
  assert.deepEqual((await list(admin)).map(i => i.area_archived), [true, true]);
  await f.call(admin, 'revoke_organization_invitation($1,$2)', [f.org, roomInvite.id]);
  assert.equal(await f.status(roomInvite.id), 'revoked');

  await f.call(f.owner, 'set_organization_member_role($1,$2,null)', [f.org, admin]);
  assert.deepEqual(await list(admin), []);
});

test('a room manager sees inherited access for that room only', async t => {
  const f = await setup(t);
  const [manager, inherited, reader, viewer, outsider] = await Promise.all(
    ['manager', 'inherited', 'reader', 'viewer', 'outsider'].map(name => f.user(name)));
  await f.join(manager);
  await f.join(inherited);
  await f.join(reader, 'viewer');
  await f.join(viewer);
  await f.grant(manager, 'manager', [f.channel, f.room]);
  await f.grant(viewer, 'viewer', [f.channel, f.room]);
  await f.grant(inherited, 'member', [f.channel]);
  await f.grant(reader, 'viewer', [f.channel]);
  const list = (uid, room = f.room) => f.rows(uid,
    'select user_id, role from public.list_organization_room_inherited_access($1)', [room]);
  const expected = [[inherited, 'member'], [reader, 'viewer']].sort();
  const seen = async uid => (await list(uid)).map(row => [row.user_id, row.role]).sort();

  assert.deepEqual(await seen(manager), expected);
  assert.deepEqual(await seen(f.owner), expected);
  assert.deepEqual(await f.rows(manager, 'select * from public.organization_channel_members'), []);
  assert.deepEqual(await list(manager, f.secondRoom), []);
  for (const uid of [inherited, viewer, reader, outsider]) assert.deepEqual(await list(uid), []);
  await f.call(outsider, "create_organization('Other', '')");
  assert.deepEqual(await list(outsider), []);
  await assert.rejects(f.asAnon(tx => tx.query('select * from public.list_organization_room_inherited_access($1)', [f.room])));

  await f.grant(manager, null, [f.channel, f.room]);
  assert.deepEqual(await list(manager), []);
});

test('managers learn whether an area still holds content before deleting it', async t => {
  const f = await setup(t);
  const [manager, viewer, outsider] = await Promise.all(['manager', 'viewer', 'outsider'].map(name => f.user(name)));
  await f.join(manager);
  await f.join(viewer, 'viewer');
  await f.grant(manager, 'manager', [f.channel, f.room]);
  await f.grant(viewer, 'viewer', [f.channel]);
  const filled = (uid, room = null, channel = f.channel) =>
    f.call(uid, 'organization_area_has_content($1,$2)', [channel, room]);

  assert.equal(await filled(f.owner), true);
  assert.equal(await filled(f.owner, f.room), false);
  const task = await f.call(f.owner, "save_organization_task($1,null,'{\"title\":\"Plan\"}'::jsonb)", [f.room]);
  await f.call(f.owner, 'archive_organization_task($1)', [task]);
  await f.archive('archive', f.room);
  assert.equal(await filled(manager, f.room), true);
  await assert.rejects(f.archive('delete', f.room), { code: '23503' });
  assert.equal(await filled(f.owner, f.secondRoom), false);

  await f.call(outsider, "create_organization('Other', '')");
  for (const uid of [viewer, outsider]) {
    assert.equal(await filled(uid), null);
    assert.equal(await filled(uid, f.room), null);
  }
  assert.equal(await filled(manager), null);
  assert.equal(await filled(manager, f.secondRoom), null);
  await assert.rejects(f.asAnon(tx => tx.query('select public.organization_area_has_content($1, null)', [f.channel])));

  const empty = await f.scope('channel', 'Empty');
  assert.equal(await filled(f.owner, null, empty), false);
});
