import assert from 'node:assert/strict';
import test from 'node:test';
import { createSupabaseTestDb } from './pglite_supabase_harness.mjs';

const owner = 'b0000000-0000-4000-8000-000000000001';
const member = 'b0000000-0000-4000-8000-000000000002';
const viewer = 'b0000000-0000-4000-8000-000000000003';
const stranger = 'b0000000-0000-4000-8000-000000000004';
const note = 'b0000000-0000-4000-8000-000000000005';
const draft = { title: 'Planning', content: JSON.stringify({notedDocument:1,ops:[{insert:'Hello\n'}]}), category: 'Docs', color: 'mint', attachments: [] };

test('room note revisions, Storage authorization and contributor removal are room scoped', async (t) => {
  const ctx = await createSupabaseTestDb();
  t.after(() => ctx.db.close());
  for (const [id, name] of [[owner,'owner'],[member,'member'],[viewer,'viewer'],[stranger,'stranger']]) {
    await ctx.createAuthUser({ id, name, email: name + '@example.com' });
  }
  const call = (uid, sql, args = []) => ctx.asUser(uid, tx => tx.query(sql, args));
  const result = async (uid, sql, args = []) => (await call(uid, sql, args)).rows[0].value;
  const org = await result(owner, "select public.create_organization('Studio', '') as value");
  const channel = await result(owner, "select public.manage_organization_scope($1,null,null,'channel','save','Design') as value",[org]);
  const room = await result(owner, "select public.manage_organization_scope($1,$2,null,'room','save','Research') as value",[org,channel]);
  const sibling = await result(owner, "select public.manage_organization_scope($1,$2,null,'room','save','Other') as value",[org,channel]);
  await ctx.db.query("insert into public.organization_members (organization_id,user_id,role) values ($1,$2,'member'),($1,$3,'viewer')",[org,member,viewer]);
  await call(owner, "select public.set_organization_scope_member($1,$2,$3,$4,'member')",[org,channel,room,member]);
  await call(owner, "select public.set_organization_scope_member($1,$2,$3,$4,'viewer')",[org,channel,room,viewer]);
  const write = (uid, target, revision, fields = draft) =>
    result(uid, 'select public.commit_organization_room_note($1,$2,$3,$4::jsonb) as value', [target,note,revision,JSON.stringify(fields)]);

  assert.equal((await write(member,room,null)).note.created_by, member);
  assert.equal((await write(member,room,null)).note.note_id, note);
  assert.equal((await write(owner,room,0,{...draft,title:'Edited'})).note.revision, 1);
  assert.equal((await write(owner,room,0)).remote.title, 'Edited');
  await assert.rejects(write(viewer,room,1), {code:'42501'});
  await assert.rejects(write(member,sibling,1), {code:'42501'});
  assert.equal((await call(stranger,'select note_id from public.organization_room_notes')).rows.length, 0);
  assert.equal((await call(viewer,'select note_id from public.organization_room_notes')).rows.length, 1);
  assert.equal((await call(member,'select note_id from public.notes where note_id=$1',[note])).rows.length, 0);
  const path = room + '/' + note + '/image.png';
  await call(member, "insert into storage.objects(bucket_id,name,owner) values ('room-media',$1,$2)",[path,member]);
  assert.equal((await ctx.db.query('select owner from storage.objects where name=$1',[path])).rows[0].owner,null);
  await assert.rejects(call(viewer,"insert into storage.objects(bucket_id,name) values ('room-media',$1)",[room+'/'+note+'/viewer.png']),{code:'42501'});
  assert.equal((await call(viewer,"select name from storage.objects where bucket_id='room-media'")).rows.length,0);
  const visible = uid => ctx.asService(tx => tx.query('select public.can_sign_organization_room_media($1,$2) as allowed',[uid,path]));
  const authorized = {path,url:'noted-media://room-media/'+path,type:'image'};
  assert.equal((await visible(viewer)).rows[0].allowed,false);
  await assert.rejects(write(member,room,1,{...draft,content:'![external](https://example.com/image)'}),{code:'22023'});
  await assert.rejects(write(member,room,1,{...draft,attachments:[{...authorized,duration:'invalid'}]}),{code:'22023'});
  const inline = {...draft,content:JSON.stringify({notedDocument:1,ops:[{insert:{image:authorized.url}},{insert:'\n'}]})};
  assert.equal((await write(member,room,1,inline)).note.revision,2);
  assert.equal((await visible(viewer)).rows[0].allowed,true);
  assert.equal((await write(member,room,2)).note.revision,3);
  assert.equal((await visible(viewer)).rows[0].allowed,false);
  await ctx.db.query("update public.organization_room_media set unused_since = now() - interval '2 days' where path=$1",[path]);
  const claim = await ctx.asService(tx=>tx.query('select public.claim_organization_room_media_cleanup($1) as claimed',[path]));
  assert.equal(claim.rows[0].claimed,true);
  const competing = await ctx.asService(tx=>tx.query('select public.claim_organization_room_media_cleanup($1) as claimed',[path]));
  assert.equal(competing.rows[0].claimed,false);
  await assert.rejects(write(member,room,3,inline),{code:'22023'});
  await ctx.db.query("delete from storage.objects where bucket_id='room-media' and name=$1",[path]);
  await ctx.asService(tx=>tx.query('select public.finish_organization_room_media_cleanup($1)',[path]));
  assert.equal((await ctx.db.query('select path from public.organization_room_media')).rows.length,0);
  assert.equal((await visible(stranger)).rows[0].allowed,false);
  await assert.rejects(write(member,room,1,{...draft,attachments:[{path: sibling+'/'+note+'/image.png', url:'invalid'}]}),{code:'22023'});
  await call(owner,"select public.set_organization_member_role($1,$2,null)",[org,member]);
  assert.equal((await call(member,'select note_id from public.organization_room_notes')).rows.length,0);
  await assert.rejects(write(member,room,1),{code:'42501'});
  await ctx.db.query('delete from auth.users where id=$1',[member]);
  assert.equal((await call(owner,'select created_by from public.organization_room_notes')).rows[0].created_by,null);
  await call(owner,"select public.manage_organization_scope($1,$2,$3,'room','archive',null)",[org,channel,room]);
  assert.equal((await visible(viewer)).rows[0].allowed,false);
  assert.equal((await call(owner,'select note_id from public.organization_room_notes')).rows.length,0);
});
