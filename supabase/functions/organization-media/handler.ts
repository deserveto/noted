import { requireAuthenticatedUser, type VerifyBearerToken } from '../_shared/auth.ts';
import { AppError, errorResponse, handleCorsPreflight, jsonResponse } from '../_shared/cors.ts';

interface MediaDependencies {
  verifyToken: VerifyBearerToken;
  canSign: (actor: string, path: string) => Promise<boolean>;
  sign: (path: string, expiresIn: number) => Promise<string>;
}

const objectPath = /^[0-9a-f-]{36}\/[0-9a-f-]{36}\/[A-Za-z0-9_][A-Za-z0-9._-]{0,199}$/;

export async function handleOrganizationMediaRequest(req: Request, deps: MediaDependencies) {
  const preflight = handleCorsPreflight(req);
  if (preflight) return preflight;
  try {
    if (req.method !== 'POST') throw new AppError('invalid-argument', 'Use POST.', 405);
    const user = await requireAuthenticatedUser(req, deps.verifyToken);
    const payload = await req.json().catch(() => null);
    const path: unknown = payload?.path;
    if (typeof path !== 'string' || !objectPath.test(path)) {
      throw new AppError('invalid-argument', 'Invalid room attachment path.');
    }
    if (!await deps.canSign(user.uid, path)) {
      throw new AppError('permission-denied', 'This attachment is unavailable.');
    }
    return jsonResponse({ url: await deps.sign(path, 3600) });
  } catch (error) {
    return errorResponse(error);
  }
}
