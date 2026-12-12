import assert from 'node:assert/strict';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import test from 'node:test';

import { createSupabaseTestDb } from './pglite_supabase_harness.mjs';

async function setup(t) {
  const ctx = await createSupabaseTestDb();
  t.after(() => ctx.db.close());
  async function user(email) {
    const id = randomUUID();
    await ctx.createAuthUser({ id, name: email.split('@')[0], email });
    await ctx.db.query('update auth.users set email_confirmed_at = now() where id = $1', [id]);
    return id;
  }
  const owner = await user('owner@example.com');
  const member = await user('member@example.com');
  const call = async (uid, sql, params) =>
    (await ctx.asUser(uid, tx => tx.query('select public.' + sql + ' as value', params))).rows[0].value;
  const createOrg = () => call(owner, "create_organization('Design', '')", []);
  const org = await createOrg();
  const channel = await call(owner, "manage_organization_scope($1,null,null,'channel','save','Art')", [org]);
  const room = await call(owner, "manage_organization_scope($1,$2,null,'room','save','Print')", [org, channel]);
  const scopes = { organization: [], channel: [channel, null], room: [channel, room] };

  async function invite(scope, role = 'member', organization = org, email = 'member@example.com') {
    const token = randomBytes(32).toString('hex');
    const digest = createHash('sha256').update(token).digest('hex');
    const params = [organization, owner, email, role, digest, ...scopes[scope]];
    const sql = scope === 'organization'
      ? 'select public.prepare_organization_invitation($1,$2,$3,$4,$5) as invite'
      : 'select public.prepare_organization_scoped_invitation($1,$2,$3,$4,$5,$6,$7) as invite';
    const result = await ctx.asService(tx => tx.query(sql, params));
    return { token, id: result.rows[0].invite.id };
  }
  return {
    db: ctx.db, user, owner, member, org, channel, room, createOrg, invite,
    join: (role = 'member') => ctx.db.query(
      'insert into public.organization_members(organization_id,user_id,role) values ($1,$2,$3)', [org, member, role]),
    remove: () => call(owner, 'set_organization_member_role($1,$2,null)', [org, member]),
    role: () => call(member, 'organization_role($1)', [org]),
    grant: (scope, role) => call(owner, 'set_organization_scope_member($1,$2,$3,$4,$5)',
      [org, ...scopes[scope], member, role]),
    effective: scope => call(member, 'organization_scope_role($1,$2)', scopes[scope]),
    respond: ({ token }, accept = true, uid = member) =>
      call(uid, 'respond_to_organization_invitation($1,$2)', [token, accept]),
    status: async ({ id }) => (await ctx.db.query(
      'select status from public.organization_invitations where id = $1', [id])).rows[0].status,
  };
}

test('membership removal closes pending codes in all three scopes and preserves unrelated recipients and tenants', async t => {
  const f = await setup(t);
  const otherTenant = await f.invite('organization', 'viewer', await f.createOrg());
  const otherRecipient = await f.invite('room', 'viewer', f.org, 'another@example.com');
  for (const scope of ['organization', 'channel', 'room']) {
    const code = await f.invite(scope);
    await f.join();
    await f.remove();
    assert.equal(await f.status(code), 'revoked');
    await assert.rejects(f.respond(code), { code: '42501' });
    assert.equal(await f.role(), null);
  }
  assert.equal(await f.status(otherTenant), 'pending');
  assert.equal(await f.status(otherRecipient), 'pending');
  assert.equal(await f.respond(await f.invite('room')), 'accepted');
  assert.equal(await f.effective('room'), 'member');
});

test('both serialization orders of redemption and removal leave the former member without access', async t => {
  const f = await setup(t);
  for (const removeFirst of [false, true]) {
    await f.join();
    const code = await f.invite('room');
    if (removeFirst) {
      await f.remove();
      await assert.rejects(f.respond(code), { code: '42501' });
    } else {
      await f.respond(code);
      await f.remove();
    }
    assert.equal(await f.role(), null);
    assert.equal(await f.effective('room'), null);
  }
});

test('acceptance preserves direct roles, rejects changes and consumes a matching code only once', async t => {
  const f = await setup(t);
  await f.join();
  for (const scope of ['room', 'channel']) {
    await f.grant(scope, 'member');
    for (const role of ['manager', 'viewer']) {
      const conflict = await f.invite(scope, role);
      await assert.rejects(f.respond(conflict), { code: 'P8701' });
      assert.equal(await f.status(conflict), 'pending');
      assert.equal(await f.effective(scope), 'member');
      assert.equal(await f.respond(conflict, false), 'declined');
    }
    const match = await f.invite(scope);
    assert.equal(await f.respond(match), 'accepted');
    await assert.rejects(f.respond(match), { code: '42501' });
    const stale = await f.invite(scope);
    await f.grant(scope, 'viewer');
    assert.equal(await f.status(stale), 'revoked');
    await f.grant(scope, null);
    await assert.rejects(f.respond(stale), { code: '42501' });
    assert.equal(await f.effective(scope), null);
  }
});

test('room acceptance preserves inherited access and organization roles take precedence', async t => {
  const f = await setup(t);
  const mismatched = await f.invite('organization', 'admin');
  await f.join();
  await assert.rejects(f.respond(mismatched), { code: 'P8701' });
  await f.respond(mismatched, false);
  assert.equal(await f.role(), 'member');
  await f.grant('channel', 'member');
  const changed = await f.invite('room', 'manager');
  await assert.rejects(f.respond(changed), { code: 'P8701' });
  await f.respond(changed, false);
  assert.equal(await f.respond(await f.invite('room')), 'accepted');
  await f.grant('channel', null);
  assert.equal(await f.effective('room'), null);
  await f.remove();
  await f.join('viewer');
  const writable = await f.invite('room', 'member');
  await assert.rejects(f.respond(writable), { code: 'P8701' });
  assert.equal(await f.effective('room'), null);
});

test('changing or releasing the recipient address invalidates the code before reassignment', async t => {
  const f = await setup(t);
  const old = await f.invite('room');
  await f.db.query("update auth.users set email = 'moved@example.com' where id = $1", [f.member]);
  assert.equal(await f.status(old), 'revoked');
  const replacement = await f.user('member@example.com');
  await assert.rejects(f.respond(old, true, replacement), { code: '42501' });
  const fresh = await f.invite('room');
  await f.db.query('delete from auth.users where id = $1', [replacement]);
  assert.equal(await f.status(fresh), 'revoked');
});

test('a matching verified email on another account cannot redeem an account-bound code', async t => {
  const f = await setup(t);
  const code = await f.invite('room');
  const alternate = await f.user('Member@example.com');
  await assert.rejects(f.respond(code, true, alternate), { code: '42501' });
  assert.equal(await f.respond(code), 'accepted');
  await assert.rejects(f.invite('channel'), { code: '22023' });

  const beforeSignup = await f.invite('room', 'viewer', f.org, 'future@example.com');
  const future = await f.user('future@example.com');
  const other = await f.user('Future@example.com');
  await assert.rejects(f.respond(beforeSignup, true, other), { code: '42501' });
  await assert.rejects(f.respond(beforeSignup, true, future), { code: '42501' });
});

test('preview_organization_invitation enforces auth/email/authority and detects role conflicts without mutating', async t => {
  const f = await setup(t);
  const preview = (token, uid = f.member) =>
    f.db.transaction(async tx => {
      const claims = JSON.stringify({ sub: uid, role: 'authenticated' });
      await tx.query("select set_config('request.jwt.claims', $1, true)", [claims]);
      await tx.query("select set_config('request.jwt.claim.sub', $1, true)", [uid]);
      await tx.query("select set_config('request.jwt.claim.role', 'authenticated', true)");
      await tx.exec('set local role authenticated');
      return (await tx.query('select public.preview_organization_invitation($1) as value', [token])).rows[0].value;
    });

  const roomInvite = await f.invite('room', 'member');
  const info = await preview(roomInvite.token);
  assert.equal(info.organization_id, f.org);
  assert.equal(info.organization_name, 'Design');
  assert.equal(info.channel_id, f.channel);
  assert.equal(info.channel_name, 'Art');
  assert.equal(info.room_id, f.room);
  assert.equal(info.room_name, 'Print');
  assert.equal(info.scope_kind, 'room');
  assert.equal(info.role, 'member');
  assert.equal(info.inviter_name, 'owner');
  assert.equal(info.role_conflict, false);
  assert.equal(info.already_granted, false);
  assert.equal(await f.status(roomInvite), 'pending');

  const outsider = await f.user('outsider@example.com');
  await assert.rejects(preview(roomInvite.token, outsider), { code: '42501' });
  await assert.rejects(preview('z'.repeat(64), f.member), { code: '42501' });

  // Conflicting scope role surfaces role_conflict without leaking or mutating.
  await f.join('member');
  await f.grant('channel', 'viewer');
  const conflictView = await preview(roomInvite.token);
  assert.equal(conflictView.role_conflict, true);
  assert.equal(conflictView.current_role, 'viewer');
  assert.equal(await f.status(roomInvite), 'pending');
  assert.equal(await f.respond(roomInvite, false), 'declined');

  // Matching effective role reports already_granted cleanly.
  const viewerRoomInvite = await f.invite('room', 'viewer');
  const grantedView = await preview(viewerRoomInvite.token);
  assert.equal(grantedView.role_conflict, false);
  assert.equal(grantedView.already_granted, true);
  assert.equal(grantedView.current_role, 'viewer');

  // Revoking or accepting invalidates preview immediately.
  assert.equal(await f.respond(viewerRoomInvite, true), 'accepted');
  await assert.rejects(preview(viewerRoomInvite.token), { code: '42501' });

  // Unverified email is rejected on preview.
  const pendingAgain = await f.invite('room', 'viewer');
  await f.db.query('update auth.users set email_confirmed_at = null where id = $1', [f.member]);
  await assert.rejects(preview(pendingAgain.token), { code: '42501' });
});
