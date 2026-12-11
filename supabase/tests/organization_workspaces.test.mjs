import assert from 'node:assert/strict';
import test from 'node:test';
import { createSupabaseTestDb } from './pglite_supabase_harness.mjs';

const owner = 'a0000000-0000-4000-8000-000000000001';
const member = 'a0000000-0000-4000-8000-000000000002';
const outsider = 'a0000000-0000-4000-8000-000000000003';

test('organization workspace authorization and owner deletion barrier', async (t) => {
  const ctx = await createSupabaseTestDb();
  t.after(() => ctx.db.close());
  for (const [id, name] of [[owner, 'owner'], [member, 'member'], [outsider, 'outsider']]) {
    await ctx.createAuthUser({ id, name, email: name + '@example.com' });
  }
  const create = async (uid, name) => (await ctx.asUser(uid, (tx) => tx.query(
    'select public.create_organization($1, $2) as id', [name, '  Profile  '],
  ))).rows[0].id;
  const list = async (uid) => (await ctx.asUser(uid, (tx) => tx.query(
    'select id, name, description, owner_id from public.organizations order by name',
  ))).rows;

  const first = await create(owner, '  First  ');
  const second = await create(outsider, 'Second');
  assert.deepEqual(await list(owner), [{ id: first, name: 'First', description: 'Profile', owner_id: owner }]);
  assert.deepEqual(await list(member), []);
  assert.deepEqual((await list(outsider)).map((row) => row.id), [second]);

  await ctx.db.query(
    'insert into public.organization_members (organization_id, user_id, role) values ($1, $3, $4), ($2, $3, $4)',
    [first, second, member, 'member'],
  );
  assert.deepEqual((await list(member)).map((row) => row.id), [first, second]);
  await assert.rejects(ctx.asAnon((tx) => tx.query("select public.create_organization('Anon', '')")), { code: '42501' });
  await assert.rejects(ctx.asUser(owner, (tx) => tx.query("select public.create_organization(' ', '')")), { code: '22023' });
  await assert.rejects(ctx.asUser(owner, (tx) => tx.query(
    'update public.organizations set owner_id = $2 where id = $1', [first, member],
  )), { code: '42501' });
  await assert.rejects(ctx.asUser(member, (tx) => tx.query(
    "update public.organization_members set role = 'admin' where organization_id = $1", [first],
  )), { code: '42501' });

  for (const uid of [member, outsider]) {
    await assert.rejects(ctx.asUser(uid, (tx) => tx.query(
      "select public.update_organization($1, 'Forged', '')", [first],
    )), { code: '42501' });
  }
  await ctx.asUser(owner, (tx) => tx.query(
    "select public.update_organization($1, 'Renamed', 'Updated')", [first],
  ));
  assert.equal((await list(owner))[0].name, 'Renamed');

  await ctx.asUser(owner, (tx) => tx.query('select public.set_organization_archived($1, true)', [first]));
  assert.deepEqual((await list(member)).map((row) => row.id), [second]);
  assert.equal((await list(owner))[0].id, first);
  await assert.rejects(ctx.asUser(owner, (tx) => tx.query(
    'select public.delete_archived_organization($1)', [first],
  )), { code: '55000' });
  await assert.rejects(ctx.asService((tx) => tx.query(
    'select public.audit_begin_account_deletion($1)', [owner],
  )), { code: 'P8501' });
  assert.equal((await ctx.db.query("select count(*)::int as count from public.deleting_accounts")).rows[0].count, 0);
  await assert.rejects(ctx.db.query('delete from auth.users where id = $1', [owner]), { code: '23503' });

  await ctx.asUser(owner, (tx) => tx.query('select public.set_organization_archived($1, false)', [first]));
  assert.deepEqual((await list(member)).map((row) => row.id), [first, second]);
  await ctx.db.query('delete from public.organization_members where organization_id = $1', [first]);
  assert.deepEqual((await list(member)).map((row) => row.id), [second]);
  await assert.rejects(ctx.asUser(owner, (tx) => tx.query(
    'select public.delete_archived_organization($1)', [first],
  )), { code: '55000' });
  await ctx.asUser(owner, async (tx) => {
    await tx.query('select public.set_organization_archived($1, true)', [first]);
    await tx.query('select public.delete_archived_organization($1)', [first]);
  });
  await ctx.asService((tx) => tx.query('select public.audit_begin_account_deletion($1)', [owner]));
  await assert.rejects(create(owner, 'Deleting account'), { code: '55000' });
  assert.deepEqual(await list(owner), []);
});
