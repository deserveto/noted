import assert from 'node:assert/strict';
import test from 'node:test';
import { createSupabaseTestDb } from './pglite_supabase_harness.mjs';

const owner = 'c1000000-0000-4000-8000-000000000001';
const editor = 'c1000000-0000-4000-8000-000000000002';
const outsider = 'c1000000-0000-4000-8000-000000000003';
const roomNote = 'c1000000-0000-4000-8000-000000000004';

const doc = text => JSON.stringify({ notedDocument: 1, ops: [{ insert: text + '\n' }] });

async function setup(t) {
  const ctx = await createSupabaseTestDb();
  t.after(() => ctx.db.close());
  for (const [id, name] of [[owner, 'owner'], [editor, 'editor'], [outsider, 'outsider']]) {
    await ctx.createAuthUser({ id, name, email: name + '@example.com' });
  }
  const value = async (uid, sql, args = []) =>
    (await ctx.asUser(uid, tx => tx.query(sql, args))).rows[0].value;
  return { ctx, value };
}

test('a repeated personal commit is applied once and stays authorized', async (t) => {
  const { ctx, value } = await setup(t);
  await ctx.asUser(owner, tx => tx.query("insert into notes(note_id,user_id,title) values('n',$1,'T')", [owner]));
  await ctx.asService(tx => tx.query(
    "update notes set live_member_ids=array[$1]::uuid[], live_roles=jsonb_build_object($1::text,'edit') where note_id='n'", [editor]));
  const commit = (uid, revision, content, operation) => value(uid,
    "select commit_note_revision('n',$1,'T',$2,'Personal','blue',false,'[]',null,$3) as value", [revision, content, operation]);

  const start = await value(owner, "select revision as value from notes where note_id='n'");
  const first = await commit(owner, start, 'mine', 'operation-1');
  assert.equal(first.committed, true);
  const other = await commit(editor, first.note.revision, 'mine and theirs', 'operation-2');
  assert.equal(other.committed, true);

  const repeat = await commit(owner, start, 'mine', 'operation-1');
  assert.equal(repeat.committed, true);
  assert.equal(repeat.note.content, 'mine and theirs');
  assert.equal(repeat.note.revision, other.note.revision);

  // Another person's operation id proves nothing about this person's save.
  const borrowed = await commit(owner, start, 'mine', 'operation-2');
  assert.equal(borrowed.committed, false);
  // Installed apps send nine arguments.
  const old = await value(owner,
    "select commit_note_revision('n',$1,'T','old app','Personal','blue',false,'[]',null) as value", [other.note.revision]);
  assert.equal(old.note.content, 'old app');

  await assert.rejects(commit(outsider, start, 'x', 'operation-1'), /permission denied/i);
  await ctx.asService(tx => tx.query("update notes set live_member_ids='{}', live_roles='{}' where note_id='n'"));
  await assert.rejects(commit(editor, start, 'x', 'operation-2'), /permission denied/i);
  await assert.rejects(ctx.asUser(owner, tx => tx.query('select * from note_commit_receipts')), /permission denied/i);
});

test('a repeated room commit is applied once and stays room scoped', async (t) => {
  const { ctx, value } = await setup(t);
  const org = await value(owner, "select create_organization('Studio','') as value");
  const channel = await value(owner, "select manage_organization_scope($1,null,null,'channel','save','Design') as value", [org]);
  const room = await value(owner, "select manage_organization_scope($1,$2,null,'room','save','Research') as value", [org, channel]);
  await ctx.db.query("insert into organization_members(organization_id,user_id,role) values($1,$2,'member')", [org, editor]);
  await ctx.asUser(owner, tx => tx.query("select set_organization_scope_member($1,$2,$3,$4,'member')", [org, channel, room, editor]));
  const commit = (uid, revision, text, operation) => value(uid,
    'select commit_organization_room_note_once($1,$2,$3,$4::jsonb,$5) as value',
    [room, roomNote, revision, JSON.stringify({ title: 'Plan', content: doc(text), category: 'Docs', color: 'mint', attachments: [] }), operation]);

  const created = await commit(editor, null, 'one', 'create-0001');
  const again = await commit(editor, null, 'one', 'create-0001');
  assert.equal(again.note.revision, created.note.revision);
  const next = await commit(editor, created.note.revision, 'two', 'update-0001');
  await commit(owner, next.note.revision, 'three', 'update-0002');
  const repeat = await commit(editor, created.note.revision, 'two', 'update-0001');
  assert.equal(repeat.note.content, doc('three'));

  const stale = await commit(editor, created.note.revision, 'stale', 'update-0003');
  assert.equal(stale.remote.content, doc('three'));
  assert.equal(stale.note, undefined);

  await assert.rejects(commit(outsider, null, 'x', 'update-0001'));
  await ctx.asUser(owner, tx => tx.query("select set_organization_scope_member($1,$2,$3,$4,null)", [org, channel, room, editor]));
  await assert.rejects(commit(editor, created.note.revision, 'two', 'update-0001'));
});
