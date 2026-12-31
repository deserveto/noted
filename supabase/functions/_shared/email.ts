import { AppError } from './cors.ts';
import { emailAllowed, escapeHtml } from './policy.ts';

export interface EmailEnv {
  resendApiKey?: string;
  emailFrom?: string;
  appUrl?: string;
  webLinksEnabled?: boolean;
}

export async function sendResendEmail(params: {
  fetchImpl?: typeof fetch;
  env: EmailEnv;
  to: string;
  subject: string;
  html: string;
  idempotencyKey?: string;
  requireConfigured?: boolean;
}): Promise<{ sent: boolean; reason?: string }> {
  const fetchFn = params.fetchImpl ?? fetch;
  const apiKey = params.env.resendApiKey?.trim() ?? '';
  const from = params.env.emailFrom?.trim() ?? '';

  if (!apiKey || !from) {
    if (params.requireConfigured) {
      throw new AppError(
        'failed-precondition',
        'Email invitations are not configured yet.',
      );
    }
    return { sent: false, reason: 'unconfigured' };
  }

  const headers: Record<string, string> = {
    Authorization: `Bearer ${apiKey}`,
    'Content-Type': 'application/json',
  };
  if (params.idempotencyKey) {
    headers['Idempotency-Key'] = params.idempotencyKey;
  }

  const res = await fetchFn('https://api.resend.com/emails', {
    method: 'POST',
    headers,
    body: JSON.stringify({
      from,
      to: [params.to],
      subject: params.subject,
      html: params.html,
    }),
  });

  if (!res.ok) {
    throw new AppError('unavailable', 'Email provider rejected the message.');
  }

  return { sent: true };
}

/** The website address for email links, or '' until the website is live. */
export function liveWebUrl(env: { appUrl?: string; webLinksEnabled?: boolean }): string {
  const url = env.appUrl?.trim().replace(/\/+$/, '') ?? '';
  return env.webLinksEnabled && url.startsWith('https://') ? url : '';
}

export interface OrganizationActivityLocation {
  event: string;
  organization: string;
  channel?: string | null;
  room?: string | null;
}

/** Noted has no link to an organization item, so the email names its place. */
export function describeActivityLocation(place: OrganizationActivityLocation | null): string {
  if (!place) return 'To find it in Noted, open Activity on Home.';
  const section = place.event.startsWith('task_') ? 'Tasks' : null;
  const path = ['Teams', 'Organizations', place.organization, place.channel, place.room, section]
    .filter(Boolean)
    .join(' > ');
  return `To find it in Noted, open Activity on Home or go to ${path}.`;
}

export function buildNotificationEmailHtml(params: {
  title: string;
  body: string;
  appUrl?: string;
  noteId?: string | null;
  location?: string;
}): string {
  const baseUrl = params.appUrl?.trim().replace(/\/+$/, '') ?? '';
  const hasHttps = baseUrl.startsWith('https://');
  const webUrl = hasHttps
    ? params.noteId
      ? `${baseUrl}/notes/${encodeURIComponent(params.noteId)}`
      : baseUrl
    : '';
  const nativeUrl = params.noteId
    ? `noted://app/notes/${encodeURIComponent(params.noteId)}`
    : '';
  const links = [
    nativeUrl
      ? `<a href="${escapeHtml(nativeUrl)}" style="color:#2D6A4F;font-weight:600">Open in Noted</a>`
      : '',
    webUrl
      ? `<a href="${escapeHtml(webUrl)}" style="color:#57534E">Open on the web</a>`
      : '',
  ].filter(Boolean);

  return (
    `<div style="font-family:Georgia,serif;color:#1C1917;line-height:1.6;max-width:480px">` +
    `<p style="font-size:18px;margin:0 0 8px"><strong>${escapeHtml(params.title)}</strong></p>` +
    `<p style="color:#57534E;margin:0 0 18px">${escapeHtml(params.body)}</p>` +
    (params.location
      ? `<p style="margin:0 0 18px">${escapeHtml(params.location)}</p>`
      : '') +
    (links.length
      ? `<p>${links.join('<span style="color:#A8A29E"> &middot; </span>')}</p>`
      : '') +
    `</div>`
  );
}

function notificationPreferenceKey(
  type: string,
  preferences: Record<string, unknown>,
): string | null {
  switch (type) {
    case 'request':
      return 'nRequests';
    case 'copy':
      return 'nCopies';
    case 'live':
      return 'nLive';
    case 'organization':
      // Accounts without this preference keep the choice they made for nLive.
      return typeof preferences.nOrganizations === 'boolean' ? 'nOrganizations' : 'nLive';
    default:
      return null;
  }
}

export function isNotificationEmailMuted(
  type: string,
  preferences: Record<string, unknown>,
): boolean {
  const key = notificationPreferenceKey(type, preferences);
  return key !== null && preferences[key] === false;
}

export function isNotificationEmailEnabled(
  type: string,
  preferences: Record<string, unknown> = {},
  timezoneOffsetMinutes = 0,
  now: Date = new Date(),
): boolean {
  if (!notificationPreferenceKey(type, preferences)) return false;
  if (isNotificationEmailMuted(type, preferences)) return false;
  return emailAllowed(preferences, timezoneOffsetMinutes, now);
}
