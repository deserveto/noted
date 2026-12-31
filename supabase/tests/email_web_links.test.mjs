import assert from 'node:assert/strict';
import test from 'node:test';
import { liveWebUrl } from '../functions/_shared/email.ts';
import { handleConnectionsRequest } from '../functions/connections/handler.ts';
import { handleScheduledMaintenanceRequest } from '../functions/scheduled-maintenance/handler.ts';

const parked = 'https://parked.example';
const links = html => [...html.matchAll(/href="([^"]*)"/g)].map(match => match[1]);
const caller = 'e1000000-0000-4000-8000-000000000001';

test('a website address is used only once web links are switched on', () => {
  assert.equal(liveWebUrl({ appUrl: parked }), '');
  assert.equal(liveWebUrl({ appUrl: 'http://plain.example', webLinksEnabled: true }), '');
  assert.equal(liveWebUrl({ appUrl: parked + '/ ', webLinksEnabled: true }), parked);
});

for (const live of [false, true]) {
  const env = { resendApiKey: 'test', emailFrom: 'noted@example.com', appUrl: parked, webLinksEnabled: live };

  test(`weekly recap ${live ? 'links' : 'does not link'} to the website`, async () => {
    let html;
    const response = await handleScheduledMaintenanceRequest(
      new Request('https://project.example/cron', { method: 'POST', headers: { 'x-cron-secret': 's', 'Content-Type': 'application/json' }, body: '{"job":"hourly"}' }),
      {
        cronSecret: 's', env, now: () => new Date('2026-10-25T09:15:00Z'), storage: {},
        fetchImpl: async (_url, init) => { html = JSON.parse(init.body).html; return new Response('{}'); },
        store: {
          async listCopyCleanup() { return []; }, async listCopySweeps() { return []; },
          async listPendingEmailNotifications() { return []; },
          async listRecapCandidates() { return [{ userId: caller, email: 'a@example.com', preferences: { nRecap: true }, timezoneOffsetMinutes: 0 }]; },
          async listOwnedNotesUpdatedSince() { return [{ title: 'Weekly wins' }]; },
          async cleanupEphemeralRows() {},
        },
      },
    );
    assert.equal(response.status, 200);
    assert.match(html, /Weekly wins/);
    assert.deepEqual(links(html), live ? [parked] : []);
  });

  test(`connection invitation ${live ? 'links' : 'does not link'} to the website`, async () => {
    let html;
    const store = new Proxy({
      async getProfile() { return { name: 'Maya' }; },
    }, { get: (target, name) => target[name] ?? (name.startsWith('check') || name.startsWith('reserve') || name.startsWith('claim') ? async () => true : async () => null) });
    const response = await handleConnectionsRequest(
      new Request('https://project.example/connections', { method: 'POST', headers: { Authorization: 'Bearer t', 'Content-Type': 'application/json' }, body: JSON.stringify({ action: 'inviteByEmail', email: 'new@example.com' }) }),
      { env, store, verifyToken: async () => ({ uid: caller, email: 'a@example.com' }), fetchImpl: async (_url, init) => { html = JSON.parse(init.body).html; return new Response('{}'); } },
    );
    assert.equal(response.status, 200, await response.clone().text());
    assert.match(html, /Maya invited you to Noted/);
    assert.deepEqual(links(html), live ? [parked] : []);
  });
}
