import assert from 'node:assert/strict';
import test from 'node:test';
import { createHash } from 'node:crypto';
import { handleOrganizationInvitationRequest } from '../functions/organization-invitations/handler.ts';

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
  assert.deepEqual(await response.json(), { id: invitationId });
  assert.equal(sent, 1);

  let httpsHtml = '';
  const httpsResponse = await handleOrganizationInvitationRequest(request(), {
    ...deps,
    env: { ...deps.env, appUrl: 'https://noted.example.org/' },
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
