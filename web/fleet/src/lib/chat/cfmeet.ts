// lib/chat/cfmeet.ts
//
// The small part of CF Meet's partner API the fleet web app uses for driver
// chat and calls, called straight from the browser. Fleet's own service hands
// out a short-lived CF Meet user token (driverChatService); everything below
// is authorised by that token, a chat device's client token or a calling
// endpoint's signaling credential, never by anything Fleet stores.
//
// Same API as the Karryam phone apps (packages/karryam_chat), so both sides of
// a chat behave alike. Karryam chats are MANAGED: text arrives in
// `managed.text`.

export const CFMEET_ORIGIN = (process.env.NEXT_PUBLIC_CFMEET_API_ORIGIN || '').replace(/\/+$/, '');

export class CfMeetError extends Error {
  constructor(readonly status: number, readonly code: string) {
    super(`CF Meet ${status} ${code}`);
  }
  /** The chat ended or this account is no longer in it. */
  get gone() {
    return this.status === 404 || this.status === 409 || this.code === 'CONVERSATION_NOT_ACTIVE';
  }
}

let seq = 0;
const freshKey = () => `fw-${Date.now()}-${seq++}-${Math.random().toString(36).slice(2, 8)}`;

async function call<T>(method: string, path: string, auth: string, body?: unknown, query?: Record<string, string>): Promise<T> {
  if (!CFMEET_ORIGIN) throw new CfMeetError(0, 'NOT_CONFIGURED');
  const url = new URL(CFMEET_ORIGIN + path);
  for (const [k, v] of Object.entries(query ?? {})) url.searchParams.set(k, v);
  const headers: Record<string, string> = { Authorization: auth, Accept: 'application/json' };
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  // Every write carries a fresh key: none of these may replay an old answer.
  if (method !== 'GET') headers['Idempotency-Key'] = freshKey();
  const res = await fetch(url, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) });
  const text = await res.text();
  let json: unknown = null;
  try {
    json = text ? JSON.parse(text) : null;
  } catch {
    json = null;
  }
  if (!res.ok) {
    const error = (json as { error?: { code?: string } } | null)?.error;
    throw new CfMeetError(res.status, error?.code ?? '');
  }
  return (json ?? {}) as T;
}

// ---- sessions ----

export type ChatDevice = { principalId: string; deviceId: string; clientToken: string; expiresAt: number };
export type CallingEndpoint = { endpointId: string; signaling: string; expiresAt: number };

export async function openChatDevice(userToken: string, installationId: string, renewDeviceId?: string): Promise<ChatDevice> {
  const j = await call<{ principalId: string; sessionDeviceId: string; clientToken: string; clientTokenExpiresAt: string }>(
    'POST', '/v1/messaging/user-sessions', `Bearer ${userToken}`,
    renewDeviceId ? { installationId, sessionDeviceId: renewDeviceId } : { installationId },
  );
  return { principalId: j.principalId, deviceId: j.sessionDeviceId, clientToken: j.clientToken, expiresAt: Date.parse(j.clientTokenExpiresAt) };
}

export async function openCallingEndpoint(userToken: string, installationId: string): Promise<CallingEndpoint> {
  const j = await call<{ endpointId: string; signalingCredential: string; signalingCredentialExpiresAt?: string }>(
    'POST', '/v1/calling/user-sessions', `Bearer ${userToken}`, { installationId, kind: 'WEB' },
  );
  const expires = Date.parse(j.signalingCredentialExpiresAt ?? '');
  return { endpointId: j.endpointId, signaling: j.signalingCredential, expiresAt: Number.isNaN(expires) ? Date.now() + 30 * 60_000 : expires };
}

// ---- messages ----

export type ChatMessage = {
  id: string;
  clientMessageId: string;
  sequence: number;
  senderId: string;
  text: string;
  createdAt: number;
  replyToId?: string;
  attachmentIds: string[];
  announcement: boolean;
  deleted: boolean;
};

type RawMessage = {
  messageId: string;
  clientMessageId?: string;
  sequence: number;
  senderPrincipalId?: string;
  createdAt?: string;
  replyToMessageId?: string;
  attachmentIds?: string[];
  lifecycle?: string;
  managed?: { text?: string; presentation?: string };
};

export function messageFromJson(j: RawMessage): ChatMessage {
  const created = Date.parse(j.createdAt ?? '');
  return {
    id: j.messageId,
    clientMessageId: j.clientMessageId ?? '',
    sequence: Number(j.sequence),
    senderId: j.senderPrincipalId ?? '',
    text: j.managed?.text ?? '',
    createdAt: Number.isNaN(created) ? Date.now() : created,
    replyToId: j.replyToMessageId || undefined,
    attachmentIds: (j.attachmentIds ?? []).map(String),
    announcement: j.managed?.presentation === 'ANNOUNCEMENT',
    deleted: j.lifecycle != null && j.lifecycle !== 'ACTIVE',
  };
}

const TOP = 2 ** 31;

/** Newest first, below [before] (the newest when omitted). */
export async function listMessages(clientToken: string, conversationId: string, opts: { before?: number; after?: number; limit?: number } = {}) {
  const query: Record<string, string> = { limit: String(opts.limit ?? 40) };
  if (opts.after != null) query.afterSequence = String(opts.after);
  else query.beforeSequence = String(opts.before ?? TOP);
  const j = await call<{ messages?: RawMessage[] }>('GET', `/v1/conversations/${encodeURIComponent(conversationId)}/messages`, `CF-Client-Token ${clientToken}`, undefined, query);
  return (j.messages ?? []).map(messageFromJson);
}

export async function sendMessage(clientToken: string, conversationId: string, m: { clientMessageId: string; text: string; replyToMessageId?: string; attachmentIds?: string[] }) {
  const body: Record<string, unknown> = { clientMessageId: m.clientMessageId, text: m.text };
  if (m.replyToMessageId) body.replyToMessageId = m.replyToMessageId;
  if (m.attachmentIds?.length) body.attachmentIds = m.attachmentIds;
  return messageFromJson(await call<RawMessage>('POST', `/v1/conversations/${encodeURIComponent(conversationId)}/messages`, `CF-Client-Token ${clientToken}`, body));
}

export async function markRead(clientToken: string, conversationId: string, sequence: number) {
  await call('PUT', `/v1/conversations/${encodeURIComponent(conversationId)}/read-cursor`, `CF-Client-Token ${clientToken}`, { sequence });
}

export async function unreadCount(clientToken: string, conversationId: string) {
  const j = await call<{ unreadCount?: number }>('GET', `/v1/conversations/${encodeURIComponent(conversationId)}/unread`, `CF-Client-Token ${clientToken}`);
  return Number(j.unreadCount ?? 0);
}

// ---- attachments ----

export type ChatAttachment = { id: string; kind: string; mediaType: string; fileName: string; durationMs?: number };

export async function attachmentInfo(clientToken: string, conversationId: string, attachmentId: string): Promise<ChatAttachment> {
  const j = await call<{ attachmentId: string; kind: string; mediaType?: string; fileName?: string; media?: { durationMs?: number } }>(
    'GET', `/v1/conversations/${encodeURIComponent(conversationId)}/attachments/${encodeURIComponent(attachmentId)}`, `CF-Client-Token ${clientToken}`);
  return { id: j.attachmentId, kind: j.kind, mediaType: j.mediaType ?? '', fileName: j.fileName ?? '', durationMs: j.media?.durationMs };
}

/** A fresh, membership-checked download of an attachment. */
export async function downloadAttachment(clientToken: string, conversationId: string, attachmentId: string): Promise<Blob> {
  const grant = await call<{ url: string }>('POST', `/v1/conversations/${encodeURIComponent(conversationId)}/attachments/${encodeURIComponent(attachmentId)}/download-grants`, `CF-Client-Token ${clientToken}`, {});
  const res = await fetch(grant.url);
  if (!res.ok) throw new CfMeetError(res.status, 'DOWNLOAD_FAILED');
  return res.blob();
}

async function sha256Hex(data: ArrayBuffer) {
  const digest = await crypto.subtle.digest('SHA-256', data);
  return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, '0')).join('');
}

/** Uploads a file and waits for CF Meet's scan; returns the attachment id. */
export async function uploadAttachment(clientToken: string, conversationId: string, file: Blob, meta: { kind: 'IMAGE' | 'VOICE_NOTE'; fileName: string; durationMs?: number }) {
  const bytes = await file.arrayBuffer();
  const base = `/v1/conversations/${encodeURIComponent(conversationId)}/attachments`;
  const intent = await call<{ attachmentId: string; upload: { method?: string; url: string; headers?: { name: string; value: string }[] } }>(
    'POST', base, `CF-Client-Token ${clientToken}`,
    { kind: meta.kind, size: bytes.byteLength, sha256: await sha256Hex(bytes), mediaType: file.type || 'application/octet-stream', fileName: meta.fileName, ...(meta.durationMs ? { durationMs: meta.durationMs } : {}) },
  );
  const headers: Record<string, string> = {};
  for (const h of intent.upload.headers ?? []) headers[h.name] = h.value;
  const stored = await fetch(intent.upload.url, { method: intent.upload.method ?? 'PUT', headers, body: bytes });
  if (!stored.ok) throw new CfMeetError(stored.status, 'UPLOAD_FAILED');
  for (let attempt = 0; attempt < 10; attempt++) {
    const done = await call<{ state?: string }>('POST', `${base}/${encodeURIComponent(intent.attachmentId)}/finalize`, `CF-Client-Token ${clientToken}`, {});
    if (done.state === 'READY') return intent.attachmentId;
    if (done.state === 'QUARANTINED' || done.state === 'REJECTED') throw new CfMeetError(422, 'ATTACHMENT_REFUSED');
    // VERIFYING while the scanner works.
    await new Promise((r) => setTimeout(r, 600 * (attempt + 1)));
  }
  throw new CfMeetError(504, 'ATTACHMENT_NOT_READY');
}

// ---- realtime ----

export async function realtimeTicket(clientToken: string): Promise<{ url: string; protocols: string[] }> {
  const j = await call<{ path: string; subprotocol: string; ticketSubprotocolPrefix: string; ticket: string }>('POST', '/v1/realtime/tickets', `CF-Client-Token ${clientToken}`);
  return { url: CFMEET_ORIGIN.replace(/^http/, 'ws') + j.path, protocols: [j.subprotocol, `${j.ticketSubprotocolPrefix}${j.ticket}`] };
}

export function signalingSocket(signaling: string): WebSocket {
  // Browsers cannot set headers on a WebSocket: the credential travels as a
  // subprotocol entry, as CF Meet's own web app does.
  return new WebSocket(`${CFMEET_ORIGIN.replace(/^http/, 'ws')}/v1/calling/signaling`, ['cfmeet.signaling.v1', `bearer.${signaling}`]);
}

// ---- calls ----

export type CallInvitation = { id: string; callId: string; callVersion: number; actionable: boolean; expiresAt: number; callerName: string };

type RawInvitation = { invitationId?: string; id?: string; callId: string; callVersion?: number; actionable?: boolean; expiresAt?: string; callerDisplayName?: string };

export function invitationFromJson(j: RawInvitation, callVersion?: number): CallInvitation {
  const expires = Date.parse(j.expiresAt ?? '');
  return {
    id: String(j.invitationId ?? j.id),
    callId: j.callId,
    callVersion: Number(callVersion ?? j.callVersion ?? 0),
    actionable: j.actionable !== false,
    expiresAt: Number.isNaN(expires) ? Date.now() + 45_000 : expires,
    callerName: j.callerDisplayName ?? '',
  };
}

export async function pendingInvitations(signaling: string) {
  const j = await call<{ data?: RawInvitation[] }>('GET', '/v1/calling/invitations', `Bearer ${signaling}`);
  return (j.data ?? []).map((i) => invitationFromJson(i));
}

export async function acceptInvitation(signaling: string, i: CallInvitation) {
  const j = await call<{ sessionId: string }>('POST', `/v1/calling/invitations/${encodeURIComponent(i.id)}/accept`, `Bearer ${signaling}`, { expectedVersion: i.callVersion });
  return j.sessionId;
}

export async function declineInvitation(signaling: string, i: CallInvitation) {
  await call('POST', `/v1/calling/invitations/${encodeURIComponent(i.id)}/decline`, `Bearer ${signaling}`, { expectedVersion: i.callVersion });
}

export async function mediaCredential(signaling: string, sessionId: string) {
  return call<{ url: string; token: string }>('POST', `/v1/calling/sessions/${encodeURIComponent(sessionId)}/media-credentials`, `Bearer ${signaling}`, {});
}

// ---- call history ----

/** One call as it appears in this principal's history. */
export type CallLogEntry = { callId: string; at: number; outbound: boolean; outcome: string; durationMs?: number; counterpartIds: string[] };

type RawCallLog = {
  callId: string;
  createdAt?: string;
  durationMs?: number;
  participation?: { direction?: string; outcome?: string };
  counterparts?: { principalId: string }[];
};

/** When a conversation started (its calls are the ones after this). */
export async function conversationCreatedAt(clientToken: string, conversationId: string): Promise<number> {
  const j = await call<{ createdAt?: string }>('GET', `/v1/conversations/${encodeURIComponent(conversationId)}`, `CF-Client-Token ${clientToken}`);
  const at = Date.parse(j.createdAt ?? '');
  return Number.isNaN(at) ? 0 : at;
}

/** This principal's settled calls since [since]: CF Meet's answered / missed record. */
export async function callHistory(signaling: string, since: number): Promise<CallLogEntry[]> {
  const j = await call<{ data?: RawCallLog[] }>('GET', '/v1/calling/history', `Bearer ${signaling}`, undefined, {
    limit: '50',
    createdAfter: new Date(since).toISOString(),
  });
  return (j.data ?? [])
    .map((e) => {
      const at = Date.parse(e.createdAt ?? '');
      return {
        callId: e.callId,
        at: Number.isNaN(at) ? 0 : at,
        outbound: e.participation?.direction === 'OUTBOUND',
        outcome: e.participation?.outcome ?? '',
        durationMs: e.durationMs,
        counterpartIds: (e.counterparts ?? []).map((c) => c.principalId),
      };
    })
    .filter((e) => e.outcome !== 'RINGING' && e.outcome !== 'IN_PROGRESS');
}
