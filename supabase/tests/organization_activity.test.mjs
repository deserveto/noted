import assert from 'node:assert/strict';
import test from 'node:test';
import { createHash, randomBytes } from 'node:crypto';
import { createSupabaseScheduledMaintenanceStore, handleScheduledMaintenanceRequest } from '../functions/scheduled-maintenance/handler.ts';
import { createSupabaseTestDb } from './pglite_supabase_harness.mjs';

const owner='e0000000-0000-4000-8000-000000000001';
const member='e0000000-0000-4000-8000-000000000002';
const peer='e0000000-0000-4000-8000-000000000003';
const outsider='e0000000-0000-4000-8000-000000000004';

test('activity revalidates invitation, task, note and room access before read, delivery and navigation',async(t)=>{
  const ctx=await createSupabaseTestDb();
  t.after(()=>ctx.db.close());
  for(const [id,name] of [[owner,'owner'],[member,'member'],[peer,'peer'],[outsider,'outsider']]){
    await ctx.createAuthUser({id,name,email:name+'@example.com'});
  }
  await ctx.db.exec('update auth.users set email_confirmed_at=now()');
  const call=(uid,sql,args=[])=>ctx.asUser(uid,tx=>tx.query(sql,args));
  const value=async(uid,sql,args=[])=>(await call(uid,sql,args)).rows[0].value;
  const events=async(uid)=>(await call(uid,'select id,organization_event from public.notifications where organization_event is not null')).rows;
  const eventExists=(events,kind)=>events.some(event=>event.organization_event===kind);
  const deep=(uid,id)=>value(uid,'select public.organization_activity_destination($1) as value',[id]);
  const org=await value(owner,"select public.create_organization('Studio','') as value");
  const channel=await value(owner,"select public.manage_organization_scope($1,null,null,'channel','save','Design') as value",[org]);
  const room=await value(owner,"select public.manage_organization_scope($1,$2,null,'room','save','Workshop') as value",[org,channel]);
  const code=randomBytes(32).toString('hex');
  const digest=createHash('sha256').update(code).digest('hex');
  await ctx.asService(tx=>tx.query("select public.prepare_organization_invitation($1,$2,'member@example.com','member',$3)",[org,owner,digest]));
  const invite=(await events(member)).find((n)=>n.organization_event==='invitation');
  assert.ok(invite);
  assert.equal((await deep(member,invite.id)).event,'invitation');
  assert.equal(await deep(outsider,invite.id),null);
  await call(member,'select public.respond_to_organization_invitation($1,true)',[code]);
  assert.equal(await deep(member,invite.id),null);
  assert.ok(eventExists(await events(owner),'membership_accepted'));

  await ctx.db.query("insert into public.organization_members(organization_id,user_id,role) values ($1,$2,'member')",[org,peer]);
  for(const id of [member,peer]){
    await call(owner,"select public.set_organization_scope_member($1,$2,$3,$4,'member')",[org,channel,room,id]);
  }
  assert.ok(eventExists(await events(member),'room_member_assigned'));
  await call(owner,"select public.set_organization_scope_member($1,$2,null,$3,'member')",[org,channel,peer]);
  const channelGrant=(await events(peer)).find(n=>n.organization_event==='channel_member_assigned');
  assert.equal((await deep(peer,channelGrant.id)).channel_id,channel);
  const fields={title:'Review',assignee_id:member};
  const task=await value(owner,'select public.save_organization_task($1,null,$2::jsonb) as value',[room,JSON.stringify(fields)]);
  await call(owner,'select public.save_organization_task($1,$2,$3::jsonb)',[room,task,JSON.stringify(fields)]);
  const assigned=(await events(member)).filter(n=>n.organization_event==='task_assigned');
  assert.equal(assigned.length,1);
  assert.equal((await deep(member,assigned[0].id)).entity_id,task);
  await assert.rejects(call(member,"update public.notifications set entity_id = $1 where id = $2",[room,assigned[0].id]),{code:'42501'});
  await call(member,"select public.set_organization_task_status($1,'in_progress')",[task]);
  await call(member,"select public.set_organization_task_status($1,'completed')",[task]);
  assert.ok(eventExists(await events(owner),'task_status_changed'));
  assert.ok(eventExists(await events(owner),'task_completed'));

  await call(owner,'select public.save_organization_task($1,$2,$3::jsonb)',[room,task,JSON.stringify({...fields,assignee_id:peer})]);
  assert.ok(eventExists(await events(peer),'task_reassigned'));
  const note='e0000000-0000-4000-8000-000000000005';
  await call(peer,"select public.commit_organization_room_note($1,$2,null,'{\"title\":\"Draft\",\"category\":\"Docs\",\"content\":\"\",\"color\":\"mint\"}')",[room,note]);
  assert.ok(eventExists(await events(member),'room_note_published'));
  assert.deepEqual(await events(outsider),[]);

  const deliver=async id => (await ctx.asService(tx=>tx.query(
    'select public.can_deliver_organization_activity($1) as allowed',[id],
  ))).rows[0].allowed;
  const locate=async id => (await ctx.asService(tx=>tx.query(
    'select public.organization_activity_location($1) as place',[id],
  ))).rows[0]?.place ?? null;
  assert.equal(await deliver(assigned[0].id),true);
  assert.deepEqual(await locate(assigned[0].id),
    {event:'task_assigned',organization:'Studio',channel:'Design',room:'Workshop'});
  for(const uid of [member,outsider]){
    await assert.rejects(call(uid,'select public.organization_activity_location($1)',[assigned[0].id]),{code:'42501'});
  }
  await call(owner,'select public.set_organization_scope_member($1,$2,$3,$4,null)',[org,channel,room,member]);
  assert.equal(await deliver(assigned[0].id),false);
  assert.equal(await locate(assigned[0].id),null);
  assert.equal(await deep(member,assigned[0].id),null);
  assert.equal((await events(member)).length,0);
});

test('scheduled room activity email uses current authorization, verified email and existing preferences',async()=>{
  const rows=['revoked','allowed','muted'].map(id=>({
    id,user_id:id,type:'organization',title:'Task assigned',body:'Research',note_id:null,
  }));
  const marked=[];
  const sent=[];
  const response=await handleScheduledMaintenanceRequest(new Request('http://localhost/maintenance',{
    method:'POST',headers:{'x-cron-secret':'test-secret'},body:'{"job":"hourly"}',
  }),{
    cronSecret:'test-secret',
    env:{resendApiKey:'test',emailFrom:'noted@example.com'},
    store:{
      async listPendingEmailNotifications(){return rows.filter(row=>!marked.includes(row.id));},
      async organizationActivityEmail(id){return id==='revoked'?null:id+'@verified.example';},
      async getRecipientContext(id){return {
        email:'old@example.com',preferences:{nLive:id!=='muted',quietHours:false},timezoneOffsetMinutes:0,
      };},
      async markNotificationEmailDispatched(id){marked.push(id);},
      async listRecapCandidates(){return [];},
      async listCopyCleanup(){return [];},
      async listCopySweeps(){return [];},
      async cleanupEphemeralRows(){},
    },
    storage:{},
    fetchImpl:async(_url,init)=>{
      sent.push({key:init.headers['Idempotency-Key'],to:JSON.parse(init.body).to});
      return new Response('{}',{status:200});
    },
  });
  assert.equal(response.status,200);
  assert.deepEqual(sent,[{key:'activity-allowed',to:['allowed@verified.example']}]);
  assert.deepEqual(marked.sort(),['allowed','muted','revoked']);
});

test('organization emails follow their own preference and say where to look',async()=>{
  const preferences={
    fallbackOn:{nLive:true},
    fallbackOff:{nLive:false},
    ownOn:{nLive:false,nOrganizations:true},
    ownOff:{nLive:true,nOrganizations:false},
    unknownPlace:{},
  };
  const rows=Object.keys(preferences).map(id=>({
    id,user_id:id,type:'organization',title:'Task assigned to you',body:'Review',note_id:null,
  }));
  const marked=[];
  const sent={};
  const response=await handleScheduledMaintenanceRequest(new Request('http://localhost/maintenance',{
    method:'POST',headers:{'x-cron-secret':'test-secret'},body:'{"job":"hourly"}',
  }),{
    cronSecret:'test-secret',
    env:{resendApiKey:'test',emailFrom:'noted@example.com',appUrl:'https://parked.example'},
    store:{
      async listPendingEmailNotifications(){return rows.filter(row=>!marked.includes(row.id));},
      async organizationActivityEmail(id){return id+'@verified.example';},
      async organizationActivityLocation(id){
        return id==='unknownPlace'?null:{event:'task_assigned',organization:'<Studio>',channel:'Design',room:'Workshop'};
      },
      async getRecipientContext(id){return {email:'x@example.com',preferences:preferences[id],timezoneOffsetMinutes:0};},
      async markNotificationEmailDispatched(id){marked.push(id);},
      async listRecapCandidates(){return [];},
      async listCopyCleanup(){return [];},
      async listCopySweeps(){return [];},
      async cleanupEphemeralRows(){},
    },
    storage:{},
    fetchImpl:async(_url,init)=>{
      const body=JSON.parse(init.body);
      sent[body.to[0].split('@')[0]]=body.html;
      return new Response('{}',{status:200});
    },
  });
  assert.equal(response.status,200);
  assert.deepEqual(Object.keys(sent).sort(),['fallbackOn','ownOn','unknownPlace']);
  assert.deepEqual(marked.sort(),Object.keys(preferences).sort());
  assert.match(sent.fallbackOn,/Teams &gt; Organizations &gt; &lt;Studio&gt; &gt; Design &gt; Workshop &gt; Tasks/);
  assert.match(sent.unknownPlace,/open Activity on Home/);
  assert.doesNotMatch(Object.values(sent).join(''),/parked\.example/);

  const located=createSupabaseScheduledMaintenanceStore({
    async rpc(){return {data:null,error:{code:'PGRST202'}};},
  });
  assert.equal(await located.organizationActivityLocation('any'),null);
});

test('room media maintenance removes claimed objects through the private Storage bucket',async()=>{
  const calls=[];
  const store=createSupabaseScheduledMaintenanceStore({
    async rpc(name,params){
      calls.push([name,params]);
      if(name==='list_organization_room_media_cleanup') return {data:[{path:'claimed'},{path:'busy'}]};
      if(name==='claim_organization_room_media_cleanup') return {data:params.p_path==='claimed'};
      return {data:null};
    },
  });
  const removed=[];
  await store.cleanupOrganizationRoomMedia({
    from(bucket){
      assert.equal(bucket,'room-media');
      return {async remove(paths){removed.push(...paths);return {error:null};}};
    },
  });
  assert.deepEqual(removed,['claimed']);
  assert.equal(calls.filter(([name])=>name==='finish_organization_room_media_cleanup').length,1);
});

test('organization_activity_access rejects mismatched account-bound invitations and registers realtime tables', async t => {
  const ctx = await createSupabaseTestDb();
  t.after(() => ctx.db.close());
  await ctx.createAuthUser({ id: owner, name: 'owner', email: 'owner@example.com' });
  await ctx.createAuthUser({ id: member, name: 'member', email: 'member@example.com' });
  await ctx.db.exec('update auth.users set email_confirmed_at = now()');
  const org = (await ctx.asUser(owner, tx => tx.query("select public.create_organization('Studio','') as v"))).rows[0].v;
  const code = randomBytes(32).toString('hex');
  const digest = createHash('sha256').update(code).digest('hex');
  await ctx.asService(tx => tx.query(
    "select public.prepare_organization_invitation($1,$2,'member@example.com','member',$3)",
    [org, owner, digest],
  ));
  const notifRow = (await ctx.db.query("select id from public.notifications where organization_event = 'invitation' limit 1")).rows[0];
  await ctx.createAuthUser({ id: peer, name: 'dupe', email: 'Member@example.com' });
  await ctx.db.exec('update auth.users set email_confirmed_at = now()');
  // Bound recipient still has access; duplicate-email peer receives nothing.
  const canMemberDeliver = (await ctx.asService(tx => tx.query(
    'select public.can_deliver_organization_activity($1) as ok',
    [notifRow.id],
  ))).rows[0].ok;
  assert.equal(canMemberDeliver, true);
  const peerRows = (await ctx.asUser(peer, tx => tx.query(
    "select id from public.notifications where organization_event = 'invitation'",
  ))).rows;
  assert.equal(peerRows.length, 0);

  const pubTables = (await ctx.db.query(
    "select tablename from pg_publication_tables where pubname = 'supabase_realtime' and tablename like 'organization_%' order by tablename",
  )).rows.map(r => r.tablename);
  assert.deepEqual(pubTables, [
    'organization_channel_members',
    'organization_channels',
    'organization_members',
    'organization_room_members',
    'organization_room_notes',
    'organization_rooms',
    'organization_task_checklist',
    'organization_tasks',
  ]);
});
