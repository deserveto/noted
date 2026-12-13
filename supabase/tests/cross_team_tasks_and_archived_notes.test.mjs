import test from 'node:test';
import assert from 'node:assert/strict';
import { createSupabaseTestDb } from './pglite_supabase_harness.mjs';

const owner = '11111111-1111-4111-8111-111111111111';
const member = '22222222-2222-4222-8222-222222222222';
const viewer = '33333333-3333-4333-8333-333333333333';
const outsider = '44444444-4444-4444-8444-444444444444';

test('cross-team tasks and archived room notes are scoped to the caller', async (t) => {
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
  for (const [uid, role] of [[member, 'member'], [viewer, 'viewer']]) {
    await call(owner, 'select public.set_organization_scope_member($1,$2,$3,$4,$5)',
      [org, channel, room, uid, role]);
  }

  const noteId = 'c0000000-0000-4000-8000-000000000011';
  await call(owner, `select public.commit_organization_room_note($1,$2,null,'{"title":"Plan","category":"Docs","content":"","color":"mint"}')`, [room, noteId]);
  const save = (uid, fields) => value(uid,
    "select public.save_organization_task($1,null,$2::jsonb) as value", [room, JSON.stringify(fields)]);
  const assigned = await save(owner, { title: 'Assigned', description: '', assignee_id: member });
  const own = await save(member, { title: 'Own', description: '', assignee_id: member });
  const archived = await save(owner, { title: 'Old', description: '', assignee_id: member });
  await call(owner, 'select public.archive_organization_task($1)', [archived]);

  const myTasks = async (uid) => call(uid, 'select title from public.my_organization_tasks()');
  assert.deepEqual((await myTasks(member)).rows.map((r) => r.title).sort(), ['Assigned', 'Own']);
  assert.deepEqual((await myTasks(owner)).rows.map((r) => r.title).sort(), ['Assigned']);
  assert.equal((await myTasks(viewer)).rows.length, 0);
  assert.equal((await myTasks(outsider)).rows.length, 0);

  const ownerNoteId = 'c0000000-0000-4000-8000-000000000012';
  const memberNoteId = 'c0000000-0000-4000-8000-000000000013';
  const createNote = (uid, id, title) => call(uid,
    `select public.commit_organization_room_note($1,$2,null,'{"title":"${title}","category":"Docs","content":"","color":"blue"}')`, [room, id]);
  await createNote(owner, ownerNoteId, 'Owner note');
  await createNote(member, memberNoteId, 'Member note');
  await call(owner, 'select public.set_organization_room_note_archived($1,$2,true)', [room, ownerNoteId]);
  await call(member, 'select public.set_organization_room_note_archived($1,$2,true)', [room, memberNoteId]);

  const archivedNotes = async (uid, targetRoom = room) => call(uid,
    'select title from public.list_archived_organization_room_notes($1)', [targetRoom]);
  assert.equal((await archivedNotes(owner)).rows.length, 2);
  assert.deepEqual((await archivedNotes(member)).rows.map((r) => r.title), ['Member note']);
  assert.equal((await archivedNotes(viewer)).rows.length, 0);
  assert.equal((await archivedNotes(outsider)).rows.length, 0);

  // A member of one organization cannot read another organization's notes by
  // passing that room id directly to the RPC.
  const otherOrg = await value(outsider, "select public.create_organization('Other', '') as value");
  const otherChannel = await value(outsider,
    "select public.manage_organization_scope($1,null,null,'channel','save','Other') as value", [otherOrg]);
  const otherRoom = await value(outsider,
    "select public.manage_organization_scope($1,$2,null,'room','save','Other room') as value", [otherOrg, otherChannel]);
  const otherNoteId = 'c0000000-0000-4000-8000-000000000014';
  await call(outsider,
    `select public.commit_organization_room_note($1,$2,null,'{"title":"Other note","category":"Docs","content":"","color":"blue"}')`,
    [otherRoom, otherNoteId]);
  await call(outsider, 'select public.set_organization_room_note_archived($1,$2,true)',
    [otherRoom, otherNoteId]);
  assert.equal((await archivedNotes(owner, otherRoom)).rows.length, 0);
  assert.equal((await archivedNotes(member, otherRoom)).rows.length, 0);
});
