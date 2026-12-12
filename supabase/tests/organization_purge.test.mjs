import assert from 'node:assert/strict';
import test from 'node:test';
import { createSupabaseTestDb } from './pglite_supabase_harness.mjs';

test('sole owner purges an archived workspace and retries storage cleanup after account deletion', async t => {
  const owner = 'b0000000-0000-4000-8000-000000000001';
  const other = 'b0000000-0000-4000-8000-000000000002';
  const note = 'b0000000-0000-4000-8000-000000000003';
  let upgraded = false;
  const ctx = await createSupabaseTestDb({
    async beforeMigration(db, file) {
      if (!file.startsWith('20261211000010')) return;
      await db.query("insert into auth.users(id,email) values ($1,'other@example.com')", [other]);
      await db.query("insert into public.organizations(owner_id,name) values ($1,'Keep')", [other]);
      await db.query(`insert into public.organization_invitations(organization_id,inviter_id,email,role,token_hash)
        select id,owner_id,'new@example.com','member',repeat('b',64) from public.organizations`);
      upgraded = true;
    },
  });
  t.after(() => ctx.db.close());
  assert.ok(upgraded);
  assert.equal((await ctx.db.query("select status from public.organization_invitations")).rows[0].status,'revoked');
  await ctx.createAuthUser({id:owner,name:'Owner',email:'owner@example.com'});
  const call = (sql, args=[], uid=owner) => ctx.asUser(uid, tx => tx.query(sql,args));
  const rpc = async (expr,args) => (await call('select public.'+expr+' as result',args)).rows[0].result;
  const org = await rpc("create_organization('Studio','')");
  const channel = await rpc("manage_organization_scope($1,null,null,'channel','save','Design')",[org]);
  const room = await rpc("manage_organization_scope($1,$2,null,'room','save','Workshop')",[org,channel]);
  await rpc("commit_organization_room_note($1,$2,null,$3)",[room,note,JSON.stringify({title:'Plan',category:'Docs',content:'',color:'mint'})]);
  await ctx.asService(tx => tx.query("select public.prepare_organization_invitation($1,$2,'other@example.com','member',repeat('a',64))",[org,owner]));
  const path = room+'/'+note+'/image.png';
  await call("insert into storage.objects(bucket_id,name,owner) values ('room-media',$1,$2)",[path,owner]);
  await rpc("commit_organization_room_note($1,$2,0,$3)",[room,note,JSON.stringify({
    title:'Plan',category:'Docs',content:'',color:'mint',
    attachments:[{type:'image',path,url:'noted-media://room-media/'+path}],
  })]);
  assert.equal((await ctx.db.query('select unused_since from public.organization_room_media')).rows[0].unused_since,null);
  const task = await rpc("save_organization_task($1,null,$2)",[room,JSON.stringify({title:'Ship',note_id:note})]);
  await rpc("manage_organization_task_checklist($1,null,'save','Review',null)",[task]);
  await rpc('archive_organization_task($1)',[task]);
  await rpc('set_organization_room_note_archived($1,$2,true)',[room,note]);
  await rpc("manage_organization_scope($1,$2,$3,'room','archive',null)",[org,channel,room]);
  await assert.rejects(rpc("manage_organization_scope($1,$2,$3,'room','delete',null)",[org,channel,room]),{code:'23503'});
  await ctx.db.query("insert into public.organization_members(organization_id,user_id,role) values ($1,$2,'admin')",[org,other]);
  await rpc('set_organization_archived($1,true)',[org]);
  const begin = () => ctx.asService(tx => tx.query('select public.audit_begin_account_deletion($1)',[owner]));
  await assert.rejects(begin(),{code:'P8501'});
  const purge = uid => call('select public.purge_archived_organization($1)',[org],uid);
  await assert.rejects(purge(other),{code:'42501'});
  await assert.rejects(purge(owner),{code:'55000'});
  await rpc('set_organization_archived($1,false)',[org]);
  await rpc('set_organization_member_role($1,$2,null)',[org,other]);
  await assert.rejects(purge(owner),{code:'55000'});
  await rpc('set_organization_archived($1,true)',[org]);
  await assert.rejects(rpc('delete_archived_organization($1)',[org]),{code:'23503'});
  await purge(owner);
  await begin();
  await ctx.db.query('delete from auth.users where id=$1',[owner]);
  for (const table of ['rooms','channels','tasks','task_checklist','room_notes','room_members','channel_members']) {
    assert.equal((await ctx.db.query('select * from public.organization_'+table)).rows.length,0,table);
  }
  assert.deepEqual((await ctx.db.query('select status from public.organization_invitations')).rows,[{status:'revoked'}]);
  assert.deepEqual((await ctx.db.query('select name from public.organizations')).rows,[{name:'Keep'}]);
  assert.equal((await ctx.db.query('select * from public.notifications where organization_id=$1',[org])).rows.length,0);
  const cleanup = action => ctx.asService(tx => tx.query('select public.'+action+'_organization_room_media_cleanup($1) as result',[path]));
  assert.equal((await cleanup('claim')).rows[0].result,true);
  await cleanup('finish');
  assert.equal((await cleanup('claim')).rows[0].result,false);
  await ctx.db.query("update public.organization_room_media set cleanup_claimed_at = now() - interval '2 hours'");
  assert.equal((await cleanup('claim')).rows[0].result,true);
  await ctx.db.query("delete from storage.objects where bucket_id='room-media' and name=$1",[path]);
  await cleanup('finish');
  assert.equal((await ctx.db.query('select * from public.organization_room_media')).rows.length,0);
});
