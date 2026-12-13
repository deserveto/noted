import assert from 'node:assert/strict';
import test from 'node:test';
import { handleOrganizationMediaRequest } from '../functions/organization-media/handler.ts';

test('room media signs for authorized users with a fixed five minute lifetime', async () => {
  const room = 'b0000000-0000-4000-8000-000000000001';
  const note = 'b0000000-0000-4000-8000-000000000002';
  const path = room + '/' + note + '/image.png';
  let attempts = 0;
  const request = (token = 'member', suppliedPath = path) => new Request('http://localhost/media', {
    method: 'POST',
    headers: { Authorization: 'Bearer ' + token },
    body: JSON.stringify({ path: suppliedPath, expiresIn: 86400 }),
  });
  const deps = {
    verifyToken: async (token) => token === 'anon' ? null : { uid: token, email: '' },
    canSign: async (actor, object) => actor === 'member' && object === path,
    sign: async (object, ttl) => {
      attempts++;
      assert.equal(object, path);
      assert.equal(ttl, 3600);
      return 'https://example.invalid/signed';
    },
  };
  assert.equal((await handleOrganizationMediaRequest(request('anon'),deps)).status,401);
  assert.equal((await handleOrganizationMediaRequest(request('stranger'),deps)).status,403);
  assert.equal((await handleOrganizationMediaRequest(request('member','../other'),deps)).status,400);
  assert.equal(attempts,0);
  assert.deepEqual(await (await handleOrganizationMediaRequest(request(),deps)).json(),
    { url: 'https://example.invalid/signed' });
  assert.equal(attempts,1);
});
