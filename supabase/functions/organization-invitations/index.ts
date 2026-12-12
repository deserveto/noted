import { serveEdgeFunction } from '../_shared/runtime_env.ts';
import {
  createSupabaseInvitationStore,
  handleOrganizationInvitationRequest,
} from './handler.ts';

serveEdgeFunction((deps) => (request) =>
  handleOrganizationInvitationRequest(request, {
    verifyToken: deps.verifyToken,
    prepare: createSupabaseInvitationStore(deps.admin),
    env: deps.env,
  }),
);
