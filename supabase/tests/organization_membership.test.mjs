import assert from 'node:assert/strict';
import test from 'node:test';
import { createHash, randomBytes } from 'node:crypto';
import { createSupabaseTestDb } from './pglite_supabase_harness.mjs';

const owner = 'a0000000-0000-4000-8000-000000000001';
const admin = 'a0000000-0000-4000-8000-000000000002';
const member = 'a0000000-0000-4000-8000-000000000003';
const viewer = 'a0000000-0000-4000-8000-000000000004';
const other = 'a0000000-0000-4000-8000-000000000005';

test('organization membership requires a verified invitation and protects ownership', async (t) => {
  const ctx = await createSupabaseTestDb();
  t.after(() => ctx.db.close());
  for (const [id, name] of [[owner, 'owner'], [admin, 'admin'], [member, 'member'], [viewer, 'viewer'], [other, 'other']]) {
    await ctx.createAuthUser({ id, name, email: name + '@example.com' });
  }
  await ctx.db.query('update auth.users set email_confirmed_at = now() where id <> $1', [member]);
  const call = (uid, sql, params = []) => ctx.asUser(uid, (tx) => tx.query(sql, params));
  const org = (await call(owner, "select public.create_organization('Studio', '') as id")).rows[0].id;
  const issue = async (actor, email, role) => {
    const token = randomBytes(32).toString('hex');
    const digest = createHash('sha256').update(token).digest('hex');
    const result = await ctx.asService((tx) => tx.query(
      'select public.prepare_organization_invitation($1, $2, $3, $4, $5) as invitation',
      [org, actor, email, role, digest],
    ));
    return { id: result.rows[0].invitation.id, token };
  };
  const respond = (uid, token, accept = true) => call(uid,
    'select public.respond_to_organization_invitation($1, $2) as status', [token, accept]);
  const membership = (uid) => call(uid, 'select public.organization_role($1) as role', [org]);

  const adminInvite = await issue(owner, ' ADMIN@example.com ', 'admin');
  await assert.rejects(respond(other, adminInvite.token), { code: '42501' });
  await assert.rejects(issue(owner, 'admin@example.com', 'viewer'), { code: '23505' });
  assert.equal((await respond(admin, adminInvite.token)).rows[0].status, 'accepted');
  await assert.rejects(respond(admin, adminInvite.token), { code: '42501' });
  await assert.rejects(issue(admin, 'member@example.com', 'admin'), { code: '42501' });
  await assert.rejects(issue(other, 'member@example.com', 'member'), { code: '42501' });

  const memberInvite = await issue(admin, 'member@example.com', 'member');
  await assert.rejects(respond(member, memberInvite.token), { code: '42501' });
  await ctx.db.query('update auth.users set email_confirmed_at = now() where id = $1', [member]);
  assert.equal((await respond(member, memberInvite.token)).rows[0].status, 'accepted');
  assert.equal((await membership(member)).rows[0].role, 'member');

  const expired = await issue(admin, 'viewer@example.com', 'viewer');
  await ctx.db.query(
    "update public.organization_invitations set expires_at = now() - interval '1 day' where id = $1", [expired.id]);
  await assert.rejects(respond(viewer, expired.token), { code: '42501' });
  const declined = await issue(admin, 'viewer@example.com', 'viewer');
  assert.equal((await respond(viewer, declined.token, false)).rows[0].status, 'declined');
  const revoked = await issue(admin, 'viewer@example.com', 'viewer');
  await call(owner, 'select public.revoke_organization_invitation($1, $2)', [org, revoked.id]);
  await assert.rejects(respond(viewer, revoked.token), { code: '42501' });
  const viewerInvite = await issue(admin, 'viewer@example.com', 'viewer');
  await respond(viewer, viewerInvite.token);
  assert.equal((await membership(viewer)).rows[0].role, 'viewer');

  const alter = (uid, target, role) => call(uid,
    'select public.set_organization_member_role($1, $2, $3)', [org, target, role]);
  await assert.rejects(alter(member, member, 'admin'), { code: '42501' });
  await assert.rejects(alter(admin, member, 'admin'), { code: '42501' });
  await assert.rejects(alter(owner, owner, null), { code: '42501' });
  await alter(admin, member, null);
  assert.equal((await membership(member)).rows[0].role, null);

  const transfer = (uid, target) => call(uid,
    'select public.transfer_organization_ownership($1, $2)', [org, target]);
  await assert.rejects(transfer(admin, viewer), { code: '42501' });
  await assert.rejects(transfer(owner, member), { code: '42501' });
  const results = await Promise.allSettled([transfer(owner, admin), transfer(owner, viewer)]);
  assert.equal(results.filter((result) => result.status === 'fulfilled').length, 1);
  assert.equal((await membership(owner)).rows[0].role, 'admin');
  const newOwner = (await ctx.db.query('select owner_id from public.organizations where id = $1', [org])).rows[0].owner_id;
  assert.ok(newOwner === admin || newOwner === viewer);
  await ctx.asService((tx) => tx.query('select public.audit_begin_account_deletion($1)', [owner]));
  await assert.rejects(ctx.asService((tx) => tx.query('select public.audit_begin_account_deletion($1)', [newOwner])), { code: 'P8501' });
});
