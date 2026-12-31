import { requireAuthenticatedUser, type VerifyBearerToken } from '../_shared/auth.ts';
import { AppError, errorResponse, handleCorsPreflight, jsonResponse } from '../_shared/cors.ts';
import { sendResendEmail, type EmailEnv } from '../_shared/email.ts';
import { escapeHtml, isValidEmailAddress, isValidUuid, sha256Hex } from '../_shared/policy.ts';

interface PrepareInvitation {
  actorId: string;
  organizationId: string;
  email: string;
  role: 'admin' | 'manager' | 'member' | 'viewer';
  channelId?: string;
  roomId?: string;
  tokenHash: string;
}

export interface InvitationDeps {
  verifyToken: VerifyBearerToken;
  prepare: (invitation: PrepareInvitation) => Promise<{ id: string; organizationName: string; scopeName?: string }>;
  env: EmailEnv;
  fetchImpl?: typeof fetch;
}

export function createSupabaseInvitationStore(admin: any): InvitationDeps['prepare'] {
  return async (invitation) => {
    const limit = await admin.rpc('check_rate_limit', {
      p_user_id: invitation.actorId,
      p_operation: 'organization_invitation',
      p_limit: 30,
      p_window_seconds: 3600,
    });
    if (limit.error) throw new AppError('internal', 'Could not check invitation limits.');
    if (!limit.data) throw new AppError('resource-exhausted', 'Invitation limit reached. Try again later.');

    const scope = invitation.channelId ? {
      p_channel_id: invitation.channelId,
      p_room_id: invitation.roomId ?? null,
    } : {};
    const rpc = invitation.channelId
      ? 'prepare_organization_scoped_invitation'
      : 'prepare_organization_invitation';
    const { data, error } = await admin.rpc(rpc, {
      ...scope,
      p_organization_id: invitation.organizationId,
      p_inviter_id: invitation.actorId,
      p_email: invitation.email,
      p_role: invitation.role,
      p_token_hash: invitation.tokenHash,
    });
    if (error?.code === '23505') {
      throw new AppError('already-exists', 'This address already belongs to a member or has a pending invitation.');
    }
    if (error?.code === '42501') {
      throw new AppError('permission-denied', 'You cannot invite a member to this organization.');
    }
    if (error?.code === '22023') throw new AppError('invalid-argument', 'Check the invitation details.');
    if (error || !data?.id || typeof data.organizationName !== 'string') {
      throw new AppError('internal', 'Could not create the invitation.');
    }
    return { id: data.id, organizationName: data.organizationName, scopeName: data.scopeName };
  };
}

function buildInvitationEmailHtml(params: {
  email: string;
  role: string;
  organizationName: string;
  scopeName?: string;
  code: string;
  env: EmailEnv;
}): string {
  const nativeUrl = escapeHtml('noted://app/org-invite/' + params.code);
  const appUrl = params.env.appUrl?.trim().replace(/\/+$/, '') ?? '';
  const webUrl = params.env.webLinksEnabled && appUrl.startsWith('https://')
    ? escapeHtml(appUrl + '/org-invite/' + params.code)
    : '';
  return (
    '<div style="font-family:sans-serif;color:#2F2F2F;line-height:1.6;max-width:480px">' +
    '<p>You were invited to <strong>' + escapeHtml(params.organizationName) + '</strong>' +
    (params.scopeName ? ' in <strong>' + escapeHtml(params.scopeName) + '</strong>' : '') +
    ' as <strong>' + escapeHtml(params.role) + '</strong>.</p>' +
    (webUrl
      ? '<p style="margin:20px 0"><a href="' + webUrl + '" ' +
        'style="display:inline-block;padding:12px 20px;background:#497665;color:#FFFFFF;text-decoration:none;border-radius:12px;font-weight:600">' +
        'Open invitation</a></p>'
      : '') +
    '<p>To respond, sign in to Noted as <strong>' + escapeHtml(params.email) +
    '</strong> and open Activity on Home. You can also go to ' +
    '<strong>Teams &gt; Organizations &gt; Enter invitation code</strong> and paste this code:</p>' +
    '<p style="font-family:monospace;font-size:16px;background:#EFEDE5;border-radius:12px;padding:16px;word-break:break-all">' +
    params.code + '</p>' +
    '<p>The invitation expires in seven days.</p>' +
    '<p style="font-size:13px;color:#666662">Some mail apps can also open it directly: ' +
    '<a href="' + nativeUrl + '">' + nativeUrl + '</a></p>' +
    '</div>'
  );
}

export async function handleOrganizationInvitationRequest(
  req: Request,
  deps: InvitationDeps,
): Promise<Response> {
  const preflight = handleCorsPreflight(req);
  if (preflight) return preflight;
  try {
    if (req.method !== 'POST') throw new AppError('invalid-argument', 'Use POST.', 405);
    const user = await requireAuthenticatedUser(req, deps.verifyToken);
    const body = await req.json().catch(() => null);
    const email = typeof body?.email === 'string' ? body.email.trim().toLowerCase() : '';
    const organizationId = body?.organizationId;
    const role = body?.role;
    const channelId = body?.channelId;
    const roomId = body?.roomId;
    const delivery = body?.delivery ?? 'email';
    // 2.0.9 and earlier send no delivery and treat any success as a sent email.
    const reportsEmailStatus = body?.delivery !== undefined;
    const scoped = typeof channelId === 'string' && isValidUuid(channelId);
    const validRole = role === 'member' || role === 'viewer' ||
      (scoped ? role === 'manager' : role === 'admin');
    if (
      typeof organizationId !== 'string' || !isValidUuid(organizationId) ||
      email.length > 254 || !isValidEmailAddress(email) ||
      (channelId !== undefined && !scoped) ||
      (roomId !== undefined && (!scoped || typeof roomId !== 'string' || !isValidUuid(roomId))) ||
      !validRole
    ) {
      throw new AppError('invalid-argument', 'Enter a valid email and role.');
    }
    if (delivery !== 'email' && delivery !== 'direct') {
      throw new AppError('invalid-argument', 'Choose Direct or Email.');
    }
    if (delivery === 'email' && (!deps.env.resendApiKey?.trim() || !deps.env.emailFrom?.trim())) {
      throw new AppError(
        'failed-precondition',
        'Email invitations are not configured yet.' + (reportsEmailStatus ? ' Choose Direct instead.' : ''),
      );
    }

    const token = Array.from(crypto.getRandomValues(new Uint8Array(32)), (byte) =>
      byte.toString(16).padStart(2, '0')).join('');
    const invitation = await deps.prepare({
      actorId: user.uid,
      organizationId,
      email,
      role,
      channelId,
      roomId,
      tokenHash: await sha256Hex(token),
    });

    let emailSent = false;
    if (delivery === 'email') {
      try {
        await sendResendEmail({
          env: deps.env,
          fetchImpl: deps.fetchImpl,
          to: email,
          subject: 'Noted organization invitation',
          html: buildInvitationEmailHtml({
            email,
            role,
            organizationName: invitation.organizationName,
            scopeName: invitation.scopeName,
            code: token,
            env: deps.env,
          }),
          idempotencyKey: 'organization-invitation-' + invitation.id,
          requireConfigured: true,
        });
        emailSent = true;
      } catch {
        if (!reportsEmailStatus) {
          throw new AppError(
            'unavailable',
            'The invitation is pending, but email delivery could not be confirmed. Revoke it before sending another.',
          );
        }
      }
    }
    // Only the hash is stored, so this response is the inviter's one copy.
    const response = jsonResponse({ id: invitation.id, delivery, emailSent, code: token });
    response.headers.set('Cache-Control', 'no-store');
    return response;
  } catch (error) {
    return errorResponse(error);
  }
}
