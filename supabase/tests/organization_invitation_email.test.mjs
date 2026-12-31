import assert from 'node:assert/strict';
import test from 'node:test';
import { createHash } from 'node:crypto';
import {
  createSupabaseInvitationStore,
  handleOrganizationInvitationRequest,
} from '../functions/organization-invitations/handler.ts';

const organizationId = 'a0000000-0000-4000-8000-000000000001';
const actorId = 'a0000000-0000-4000-8000-000000000002';
const invitationId = 'a0000000-0000-4000-8000-000000000003';

function request(token = 'valid', body = {}) {
  return new Request('https://project.example/functions/v1/organization-invitations', {
    method: 'POST',
    headers: { Authorization: 'Bearer ' + token, 'Content-Type': 'application/json' },
    body: JSON.stringify({ organizationId, email: ' Viewer@example.com ', role: 'viewer', ...body }),
  });
}

test('invitation email requires authentication and sends only for an authorized reservation', async () => {
  let digest;
  let sent = 0;
  let reserved = 0;
  const deps = {
    verifyToken: async (token) => token === 'valid' ? { uid: actorId, email: 'owner@example.com' } : null,
    async prepare(params) {
      reserved++;
      assert.equal(params.actorId, actorId);
      assert.equal(params.organizationId, organizationId);
      assert.equal(params.email, 'viewer@example.com');
      assert.equal(params.role, 'viewer');
      digest = params.tokenHash;
      return { id: invitationId, organizationName: '<Studio>' };
    },
    env: { resendApiKey: 'test', emailFrom: 'test@example.com' },
    fetchImpl: async (_url, init) => {
      sent++;
      assert.equal(init.headers['Idempotency-Key'], 'organization-invitation-' + invitationId);
      const body = JSON.parse(init.body);
      assert.deepEqual(body.to, ['viewer@example.com']);
      assert.match(body.html, /&lt;Studio&gt;/);
      const code = body.html.match(/[a-f0-9]{64}/)?.[0];
      assert.equal(createHash('sha256').update(code).digest('hex'), digest);
      return new Response('{}', { status: 200 });
    },
  };

  assert.equal((await handleOrganizationInvitationRequest(request('invalid'), deps)).status, 401);
  assert.equal((await handleOrganizationInvitationRequest(request('valid', { role: 'owner' }), deps)).status, 400);
  assert.equal((await handleOrganizationInvitationRequest(request(), { ...deps, env: {} })).status, 412);
  assert.equal(reserved, 0);
  assert.equal(sent, 0);

  const response = await handleOrganizationInvitationRequest(request(), deps);
  assert.equal(response.status, 200);
  const legacy = await response.json();
  assert.deepEqual(Object.keys(legacy).sort(), ['code', 'delivery', 'emailSent', 'id']);
  assert.deepEqual([legacy.id, legacy.delivery, legacy.emailSent], [invitationId, 'email', true]);
  assert.equal(createHash('sha256').update(legacy.code).digest('hex'), digest);
  assert.equal(sent, 1);

  let httpsHtml = '';
  const httpsResponse = await handleOrganizationInvitationRequest(request(), {
    ...deps,
    env: { ...deps.env, appUrl: 'https://noted.example.org/', webLinksEnabled: true },
    fetchImpl: async (_url, init) => {
      httpsHtml = JSON.parse(init.body).html;
      return new Response('{}', { status: 200 });
    },
  });
  assert.equal(httpsResponse.status, 200);
  assert.match(httpsHtml, /href="https:\/\/noted\.example\.org\/org-invite\/[a-f0-9]{64}"/);
  assert.match(httpsHtml, /href="noted:\/\/app\/org-invite\/[a-f0-9]{64}"/);
  assert.match(httpsHtml, /Open invitation/);

  const failure = await handleOrganizationInvitationRequest(request(), {
    ...deps,
    fetchImpl: async () => new Response('{}', { status: 503 }),
  });
  assert.equal(failure.status, 503);
  assert.match((await failure.json()).message, /revoke/i);
});

function setup(overrides = {}) {
  const calls = { prepared: [], emails: [] };
  const deps = {
    verifyToken: async (token) => token === 'valid' ? { uid: actorId, email: 'owner@example.com' } : null,
    async prepare(params) {
      calls.prepared.push(params);
      return { id: invitationId, organizationName: 'Studio', scopeName: 'Print' };
    },
    env: { resendApiKey: 'test', emailFrom: 'test@example.com', appUrl: 'https://parked.example' },
    fetchImpl: async (_url, init) => {
      calls.emails.push(JSON.parse(init.body));
      return new Response('{}', { status: 200 });
    },
    ...overrides,
  };
  return { calls, send: (body, token) => handleOrganizationInvitationRequest(request(token, body), deps) };
}

test('the email explains the working path and hides the web button until web links are live', async () => {
  const { calls, send } = setup();
  const { code } = await (await send({})).json();
  const [{ html, subject }] = calls.emails;
  assert.doesNotMatch(html, /https?:|parked\.example|Workspaces|Open invitation/);
  assert.match(html, /open Activity on Home/);
  assert.match(html, /Teams &gt; Organizations &gt; Enter invitation code/);
  assert.match(html, /viewer@example\.com/);
  assert.match(html, new RegExp('<p style="[^"]*monospace[^"]*">' + code + '</p>'));
  assert.ok(html.indexOf('Enter invitation code') < html.indexOf('noted://'));
  assert.doesNotMatch(subject, new RegExp(code));
});

test('direct delivery creates the invitation without sending or needing email', async () => {
  for (const env of [undefined, {}]) {
    const { calls, send } = setup(env ? { env } : {});
    const response = await send({ delivery: 'direct' });
    assert.equal(response.status, 200);
    assert.equal(response.headers.get('cache-control'), 'no-store');
    const result = await response.json();
    assert.deepEqual([result.id, result.delivery, result.emailSent], [invitationId, 'direct', false]);
    assert.equal(createHash('sha256').update(result.code).digest('hex'), calls.prepared[0].tokenHash);
    assert.ok(!JSON.stringify(calls.prepared).includes(result.code));
    assert.deepEqual(calls.emails, []);
  }
});

test('direct delivery keeps authentication, validation and authorization', async () => {
  const { calls, send } = setup();
  assert.equal((await send({ delivery: 'direct' }, 'invalid')).status, 401);
  assert.equal((await send({ delivery: 'direct', role: 'owner' })).status, 400);
  for (const delivery of ['sms', '', 1]) assert.equal((await send({ delivery })).status, 400);
  assert.deepEqual(calls.prepared, []);

  const denied = setup({
    prepare: createSupabaseInvitationStore({
      rpc: async (name) => name === 'check_rate_limit' ? { data: true } : { error: { code: '42501' } },
    }),
  });
  const response = await denied.send({ delivery: 'direct' });
  assert.equal(response.status, 403);
  assert.doesNotMatch(await response.text(), /[0-9a-f]{64}/);
});

test('a failed email still returns the code to clients that chose a delivery', async (t) => {
  const logged = [];
  for (const method of ['log', 'info', 'warn', 'error', 'debug']) {
    t.mock.method(console, method, (...args) => logged.push(args));
  }
  const failing = { fetchImpl: async () => { throw new Error('network down'); } };
  const current = setup(failing);
  const response = await current.send({ delivery: 'email' });
  assert.equal(response.status, 200);
  const result = await response.json();
  assert.equal(result.emailSent, false);
  assert.match(result.code, /^[0-9a-f]{64}$/);

  // Version 2.0.9 reads any success as a sent email.
  const legacy = await setup(failing).send({});
  assert.equal(legacy.status, 503);
  assert.doesNotMatch(await legacy.text(), /[0-9a-f]{64}/);

  const unconfigured = setup({ env: {} });
  const refused = await unconfigured.send({ delivery: 'email' });
  assert.equal(refused.status, 412);
  assert.match((await refused.json()).message, /Direct/);
  assert.deepEqual(unconfigured.calls.prepared, []);
  assert.deepEqual(logged, []);
});
