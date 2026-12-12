import { AppError } from '../_shared/cors.ts';
import { serveEdgeFunction } from '../_shared/runtime_env.ts';
import { handleOrganizationMediaRequest } from './handler.ts';

serveEdgeFunction(({ admin, verifyToken }) => (req) =>
  handleOrganizationMediaRequest(req, {
    verifyToken,
    async canSign(actor, path) {
      const { data, error } = await admin.rpc('can_sign_organization_room_media', {
        p_actor: actor,
        p_path: path,
      });
      if (error) throw new AppError('unavailable', 'Could not check attachment access.');
      return data === true;
    },
    async sign(path, expiresIn) {
      const { data, error } = await admin.storage.from('room-media').createSignedUrl(path, expiresIn);
      if (error || !data?.signedUrl) throw new AppError('not-found', 'This attachment is unavailable.');
      return data.signedUrl;
    },
  })
);
