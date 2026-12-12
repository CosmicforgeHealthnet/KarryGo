// lib/chat/driverChatEngine.ts
//
// The fleet web app's live driver chat: one engine per signed-in company,
// shared by the chat page and the call overlay (DriverChatProvider). It
//
//   - keeps the CF Meet sign-ins fresh (user token from Fleet, then a chat
//     device and a calling endpoint), renewing a few minutes before expiry;
//   - lists the company's chats with the last message and unread count;
//   - streams new messages, typing and read receipts over one WebSocket;
//   - places, receives and ends voice calls (audio only, never recorded).
//
// Tokens live in memory only. Only the CF Meet installation id (a random
// device label, not a secret) is kept in localStorage, so the browser keeps
// one device instead of making a new one per visit.

import { Room, RoomEvent } from 'livekit-client';
import * as cf from './cfmeet';
import { driverChatService, type DriverChat, type DriverChatGrant } from './driverChatService';

const RENEW_BEFORE = 3 * 60_000;
const fresh = (expiresAt: number | undefined) => expiresAt != null && Date.now() + RENEW_BEFORE < expiresAt;

export type CallPhase = 'idle' | 'outgoing' | 'incoming' | 'connecting' | 'connected' | 'ended';

export type CallState = {
  phase: CallPhase;
  callId?: string;
  peerName: string;
  threadId?: string;
  connectedAt?: number;
  muted: boolean;
  endedReason?: string;
};

export type Snapshot = {
  status: 'off' | 'connecting' | 'ready' | 'unavailable';
  principalId?: string;
  threads: DriverChat[];
  lastMessage: Record<string, cf.ChatMessage | undefined>;
  unread: Record<string, number>;
  /** Who is typing, by conversation. */
  typing: Record<string, boolean>;
  /** The other side's read and delivered sequences, by conversation. */
  receipts: Record<string, { read: number; delivered: number }>;
  call: CallState;
  error?: string;
};

type MessageListener = (conversationId: string) => void;

function installationId(organizationId: string) {
  const key = `fleet.chat.installation.${organizationId}`;
  try {
    const existing = window.localStorage.getItem(key);
    if (existing) return existing;
    const id = Array.from(crypto.getRandomValues(new Uint8Array(16)), (b) => b.toString(16).padStart(2, '0')).join('');
    window.localStorage.setItem(key, id);
    return id;
  } catch {
    // Private windows can refuse storage: a device per visit then.
    return Array.from(crypto.getRandomValues(new Uint8Array(16)), (b) => b.toString(16).padStart(2, '0')).join('');
  }
}

const IDLE_CALL: CallState = { phase: 'idle', peerName: '', muted: false };

export class DriverChatEngine {
  private snap: Snapshot = { status: 'off', threads: [], lastMessage: {}, unread: {}, typing: {}, receipts: {}, call: IDLE_CALL };
  private listeners = new Set<() => void>();
  private messageListeners = new Set<MessageListener>();
  private grant?: DriverChatGrant & { expires: number };
  private device?: cf.ChatDevice;
  private endpoint?: cf.CallingEndpoint;
  private renewing?: Promise<void>;
  private socket?: WebSocket;
  private signal?: WebSocket;
  private closed = true;
  private failures = 0;
  private timers = new Set<ReturnType<typeof setTimeout>>();
  private typingTimers: Record<string, ReturnType<typeof setTimeout>> = {};
  private room?: Room;
  private invitation?: cf.CallInvitation;
  private ringTimer?: ReturnType<typeof setTimeout>;

  constructor(private readonly organizationId: string) {}

  // ---- store ----

  subscribe = (fn: () => void) => {
    this.listeners.add(fn);
    return () => this.listeners.delete(fn);
  };
  getSnapshot = () => this.snap;
  private set(patch: Partial<Snapshot>) {
    this.snap = { ...this.snap, ...patch };
    this.listeners.forEach((fn) => fn());
  }
  private setCall(patch: Partial<CallState>) {
    this.set({ call: { ...this.snap.call, ...patch } });
  }

  /** Called with a conversation id whenever its messages may have changed. */
  onMessages(fn: MessageListener) {
    this.messageListeners.add(fn);
    return () => {
      this.messageListeners.delete(fn);
    };
  }

  // ---- sign-ins ----

  private async userToken() {
    if (this.grant && fresh(this.grant.expires)) return this.grant.userToken;
    const g = await driverChatService.session();
    this.grant = { ...g, expires: Date.parse(g.expiresAt) };
    return g.userToken;
  }

  /** A chat client token, renewing the device near expiry (one renewal at a time). */
  async clientToken(): Promise<string> {
    if (this.device && fresh(this.device.expiresAt)) return this.device.clientToken;
    this.renewing ??= (async () => {
      const token = await this.userToken();
      const install = installationId(this.organizationId);
      try {
        this.device = await cf.openChatDevice(token, install, this.device?.deviceId);
      } catch (e) {
        if (!(e instanceof cf.CfMeetError) || e.status !== 404 || !this.device) throw e;
        this.device = await cf.openChatDevice(token, install);
      }
      this.set({ principalId: this.device.principalId });
    })().finally(() => {
      this.renewing = undefined;
    });
    await this.renewing;
    return this.device!.clientToken;
  }

  private async callingEndpoint() {
    if (this.endpoint && fresh(this.endpoint.expiresAt)) return this.endpoint;
    this.endpoint = await cf.openCallingEndpoint(await this.userToken(), `${installationId(this.organizationId)}-call`);
    return this.endpoint;
  }

  /**
   * This chat's calls, oldest first: calls with its driver between the chat
   * opening and closing, so the same driver's other jobs never show here.
   */
  async callLog(thread: DriverChat): Promise<cf.CallLogEntry[]> {
    if (!thread.counterpartUserId) return [];
    const since = await cf.conversationCreatedAt(await this.clientToken(), thread.conversationId);
    const until = thread.closedAt ? Date.parse(thread.closedAt) : Infinity;
    const history = await cf.callHistory((await this.callingEndpoint()).signaling, since);
    return history
      .filter((e) => e.at <= until && e.counterpartIds.includes(thread.counterpartUserId!))
      .sort((a, b) => a.at - b.at);
  }

  // ---- lifecycle ----

  async start() {
    if (!this.closed) return;
    this.closed = false;
    this.set({ status: 'connecting', error: undefined });
    if (!cf.CFMEET_ORIGIN) {
      this.set({ status: 'unavailable', error: 'Chat is not set up for this app yet.' });
      return;
    }
    try {
      await this.clientToken();
      await this.refresh();
      this.set({ status: 'ready' });
      void this.connectRealtime();
      void this.connectSignaling();
      this.scheduleCheck();
    } catch (e) {
      this.set({ status: 'unavailable', error: friendly(e) });
      this.closed = true;
    }
  }

  async stop() {
    this.closed = true;
    if (this.busy) await this.hangUp('Signed out');
    this.timers.forEach(clearTimeout);
    this.timers.clear();
    this.socket?.close();
    this.signal?.close();
    this.socket = this.signal = undefined;
    this.grant = this.device = this.endpoint = undefined;
    this.set({ status: 'off', threads: [], lastMessage: {}, unread: {}, typing: {}, receipts: {}, call: IDLE_CALL });
  }

  private later(fn: () => void, ms: number) {
    const t = setTimeout(() => {
      this.timers.delete(t);
      fn();
    }, ms);
    this.timers.add(t);
  }

  // ---- chats ----

  async refresh() {
    const threads = await driverChatService.threads();
    // Open chats first, then the most recent.
    threads.sort((a, b) => Number(b.state === 'OPEN') - Number(a.state === 'OPEN') || Date.parse(b.closedAt ?? '') - Date.parse(a.closedAt ?? ''));
    this.set({ threads });
    const token = await this.clientToken();
    await Promise.all(threads.map(async (t) => {
      if (!t.conversationId) return;
      try {
        const [last] = await cf.listMessages(token, t.conversationId, { limit: 1 });
        const unread = await cf.unreadCount(token, t.conversationId);
        this.set({ lastMessage: { ...this.snap.lastMessage, [t.conversationId]: last }, unread: { ...this.snap.unread, [t.conversationId]: unread } });
      } catch {
        // A chat whose history cannot load still lists.
      }
      this.send({ type: 'subscribe', conversationId: t.conversationId });
    }));
  }

  /** A new chat sends nothing over realtime until subscribed: look at the
   * list every 30 seconds and reload only when a chat opened or closed. */
  private scheduleCheck() {
    this.later(async () => {
      if (this.closed) return;
      try {
        const rows = await driverChatService.threads();
        const key = (list: DriverChat[]) => list.map((t) => `${t.threadId}:${t.state}:${t.counterpartUserId ?? ''}`).sort().join(',');
        if (key(rows) !== key(this.snap.threads)) await this.refresh();
      } catch {
        // Checked again shortly.
      }
      this.scheduleCheck();
    }, 30_000);
  }

  byConversation(conversationId: string) {
    return this.snap.threads.find((t) => t.conversationId === conversationId);
  }

  async markRead(conversationId: string, sequence: number) {
    try {
      await cf.markRead(await this.clientToken(), conversationId, sequence);
      this.set({ unread: { ...this.snap.unread, [conversationId]: 0 } });
    } catch {
      // Read state catches up next time.
    }
  }

  typing(conversationId: string, started: boolean) {
    this.send({ type: 'typing', conversationId, state: started ? 'started' : 'stopped' });
  }

  queryReceipts(conversationId: string) {
    this.send({ type: 'receipts.query', conversationId });
  }

  /** Whether [principal] is the driver (not this company, not support). */
  private isCounterpart(conversationId: string, principal: unknown) {
    if (principal === this.snap.principalId) return false;
    const t = this.byConversation(conversationId);
    if (t?.counterpartUserId) return principal === t.counterpartUserId;
    return !(t?.support ?? []).some((s) => s.userId === principal);
  }

  // ---- realtime ----

  private send(frame: Record<string, unknown>) {
    if (this.socket?.readyState === WebSocket.OPEN) {
      try {
        this.socket.send(JSON.stringify(frame));
      } catch {
        // The reconnect resubscribes.
      }
    }
  }

  private async connectRealtime() {
    if (this.closed) return;
    try {
      const ticket = await cf.realtimeTicket(await this.clientToken());
      const ws = new WebSocket(ticket.url, ticket.protocols);
      this.socket = ws;
      const ping = setInterval(() => this.send({ type: 'ping' }), 25_000);
      ws.onopen = () => {
        const reconnect = this.failures > 0;
        this.failures = 0;
        for (const t of this.snap.threads) if (t.conversationId) this.send({ type: 'subscribe', conversationId: t.conversationId });
        // After a gap, every open chat may have missed messages.
        if (reconnect) this.snap.threads.forEach((t) => this.messageListeners.forEach((fn) => fn(t.conversationId)));
      };
      ws.onmessage = (e) => this.onFrame(e.data);
      ws.onclose = () => {
        clearInterval(ping);
        if (this.socket === ws) this.socket = undefined;
        this.retry(() => this.connectRealtime());
      };
    } catch {
      this.retry(() => this.connectRealtime());
    }
  }

  private retry(fn: () => void) {
    if (this.closed) return;
    this.failures++;
    const seconds = Math.min(30, 2 ** Math.min(this.failures - 1, 5));
    this.later(fn, seconds * 1000 + Math.random() * 700);
  }

  private onFrame(data: unknown) {
    if (typeof data !== 'string') return;
    let frame: Record<string, unknown>;
    try {
      frame = JSON.parse(data);
    } catch {
      return;
    }
    const event = (frame.event ?? {}) as Record<string, unknown>;
    const conversationId = (frame.conversationId ?? event.conversationId) as string | undefined;
    if (!conversationId) return;
    switch (frame.type) {
      case 'event': {
        const seq = Number(frame.eventSequence ?? event.eventSequence);
        if (seq) this.send({ type: 'ack', conversationId, eventSequence: seq });
        const kind = (event.type ?? frame.eventType) as string;
        if (kind?.startsWith('message.')) void this.onNewMessages(conversationId);
        else if (kind === 'read.cursor.updated' || kind === 'delivery.cursor.updated') this.queryReceipts(conversationId);
        else if (kind === 'conversation.updated' || kind?.startsWith('member.')) void this.refresh().catch(() => undefined);
        break;
      }
      case 'typing': {
        // Support reading along never shows as the driver typing.
        if (!this.isCounterpart(conversationId, frame.principalId)) return;
        const on = frame.state === 'started';
        clearTimeout(this.typingTimers[conversationId]);
        if (on) this.typingTimers[conversationId] = setTimeout(() => this.set({ typing: { ...this.snap.typing, [conversationId]: false } }), 6000);
        this.set({ typing: { ...this.snap.typing, [conversationId]: on } });
        break;
      }
      case 'receipts.snapshot': {
        let read = 0;
        let delivered = 0;
        for (const m of (frame.members as Record<string, unknown>[] | undefined) ?? []) {
          // Only the driver's receipts make the ticks.
          if (!this.isCounterpart(conversationId, m.principalId)) continue;
          read = Math.max(read, Number(m.readSequence ?? 0));
          delivered = Math.max(delivered, Number(m.deliveredSequence ?? 0));
        }
        this.set({ receipts: { ...this.snap.receipts, [conversationId]: { read, delivered } } });
        break;
      }
    }
  }

  private async onNewMessages(conversationId: string) {
    this.messageListeners.forEach((fn) => fn(conversationId));
    try {
      const token = await this.clientToken();
      const [last] = await cf.listMessages(token, conversationId, { limit: 1 });
      const unread = await cf.unreadCount(token, conversationId);
      this.set({ lastMessage: { ...this.snap.lastMessage, [conversationId]: last }, unread: { ...this.snap.unread, [conversationId]: unread } });
    } catch {
      // The list catches up on the next refresh.
    }
  }

  // ---- calls ----

  get busy() {
    const p = this.snap.call.phase;
    return p !== 'idle' && p !== 'ended';
  }

  private async connectSignaling() {
    if (this.closed) return;
    try {
      const endpoint = await this.callingEndpoint();
      const ws = cf.signalingSocket(endpoint.signaling);
      this.signal = ws;
      const ping = setInterval(() => {
        try {
          ws.send(JSON.stringify({ type: 'ping' }));
        } catch {
          // Reconnects on close.
        }
      }, 25_000);
      ws.onmessage = (e) => this.onSignal(e.data);
      ws.onclose = () => {
        clearInterval(ping);
        if (this.signal === ws) this.signal = undefined;
        // A signaling credential expires: the next connect renews it.
        this.endpoint = fresh(this.endpoint?.expiresAt) ? this.endpoint : undefined;
        this.retry(() => this.connectSignaling());
      };
    } catch {
      this.retry(() => this.connectSignaling());
    }
  }

  private onSignal(data: unknown) {
    if (typeof data !== 'string') return;
    let frame: Record<string, unknown>;
    try {
      frame = JSON.parse(data);
    } catch {
      return;
    }
    const type = String(frame.type);
    if (type === 'signaling.ready') {
      void this.recoverInvitations();
      return;
    }
    const callId = frame.callId as string | undefined;
    if (type === 'call.incoming' && frame.invitation && !this.busy && callId) {
      const inv = cf.invitationFromJson({ ...(frame.invitation as Record<string, string>), callId } as never, Number(frame.callVersion ?? 0));
      this.ring(inv, String((frame.invitation as Record<string, unknown>).callerDisplayName ?? ''));
      return;
    }
    if (!callId || callId !== this.snap.call.callId) return;
    const phase = this.snap.call.phase;
    switch (type) {
      case 'call.answered':
      case 'call.connected':
        if (phase === 'outgoing' || phase === 'connecting') this.connected();
        break;
      case 'call.declined':
      case 'call.busy':
        this.finish('No answer');
        break;
      case 'call.no_answer':
      case 'call.invitation_expired':
        this.finish(phase === 'incoming' ? 'Missed call' : 'No answer');
        break;
      case 'call.cancelled':
      case 'call.ring_cancelled':
        this.finish(phase === 'incoming' ? 'Missed call' : 'Call cancelled');
        break;
      case 'call.answered_elsewhere':
        this.finish('Answered in another window');
        break;
      case 'call.ended':
      case 'call.failed':
        this.finish(type === 'call.failed' ? 'Call failed' : 'Call ended');
        break;
    }
  }

  private async recoverInvitations() {
    if (this.busy) return;
    try {
      const offers = await cf.pendingInvitations((await this.callingEndpoint()).signaling);
      const live = offers.find((o) => o.actionable && o.expiresAt > Date.now());
      if (live) this.ring(live, live.callerName);
    } catch {
      // Nothing to recover.
    }
  }

  private ring(invitation: cf.CallInvitation, name: string) {
    this.invitation = invitation;
    clearTimeout(this.ringTimer);
    this.ringTimer = setTimeout(() => {
      if (this.snap.call.phase === 'incoming') this.finish('Missed call');
    }, Math.max(0, invitation.expiresAt - Date.now()) + 2000);
    this.set({ call: { phase: 'incoming', callId: invitation.callId, peerName: name || 'Driver', muted: false } });
  }

  /** Rings the driver of [thread]. */
  async callDriver(thread: DriverChat) {
    if (this.busy || !thread.canCall) return;
    this.set({ call: { phase: 'outgoing', peerName: thread.counterpartName || 'Driver', threadId: thread.threadId, muted: false } });
    try {
      const endpoint = await this.callingEndpoint();
      const key = Array.from(crypto.getRandomValues(new Uint8Array(16)), (b) => b.toString(16).padStart(2, '0')).join('');
      const placed = await driverChatService.call(thread.threadId, endpoint.endpointId, key);
      this.setCall({ callId: placed.callId });
      if (placed.sessionId) await this.join(endpoint.signaling, placed.sessionId);
      clearTimeout(this.ringTimer);
      this.ringTimer = setTimeout(() => {
        if (this.snap.call.phase === 'outgoing') void this.hangUp('No answer');
      }, 50_000);
    } catch {
      this.finish('Call could not start');
    }
  }

  async accept() {
    const invitation = this.invitation;
    if (this.snap.call.phase !== 'incoming' || !invitation) return;
    this.setCall({ phase: 'connecting' });
    try {
      const endpoint = await this.callingEndpoint();
      const sessionId = await cf.acceptInvitation(endpoint.signaling, invitation);
      await this.join(endpoint.signaling, sessionId);
      this.connected();
    } catch {
      this.finish('Call could not connect');
    }
  }

  async decline() {
    const invitation = this.invitation;
    if (this.snap.call.phase !== 'incoming' || !invitation) return;
    this.finish('Declined');
    try {
      await cf.declineInvitation((await this.callingEndpoint()).signaling, invitation);
    } catch {
      // The invitation expires on its own.
    }
  }

  async hangUp(reason = 'Call ended') {
    const callId = this.snap.call.callId;
    this.finish(reason);
    if (!callId) return;
    try {
      await driverChatService.endCall(callId);
    } catch {
      // The server also ends calls when the assignment closes.
    }
  }

  async toggleMute() {
    const muted = !this.snap.call.muted;
    this.setCall({ muted });
    await this.room?.localParticipant.setMicrophoneEnabled(!muted);
  }

  private async join(signaling: string, sessionId: string) {
    const credential = await cf.mediaCredential(signaling, sessionId);
    const room = new Room({ adaptiveStream: false, dynacast: false });
    this.room = room;
    room.on(RoomEvent.TrackSubscribed, (track) => {
      if (track.kind === 'audio') {
        const el = track.attach();
        el.dataset.driverCall = 'true';
        document.body.appendChild(el);
      }
    });
    room.on(RoomEvent.Disconnected, () => {
      if (this.snap.call.phase === 'connected') this.finish('Call ended');
    });
    room.on(RoomEvent.ParticipantDisconnected, () => {
      if (this.snap.call.phase === 'connected' && room.remoteParticipants.size === 0) void this.hangUp();
    });
    await room.connect(credential.url, credential.token);
    // Voice only: the camera is never published.
    await room.localParticipant.setMicrophoneEnabled(!this.snap.call.muted);
  }

  private connected() {
    clearTimeout(this.ringTimer);
    this.setCall({ phase: 'connected', connectedAt: Date.now() });
  }

  private finish(reason: string) {
    const phase = this.snap.call.phase;
    if (phase === 'idle' || phase === 'ended') return;
    clearTimeout(this.ringTimer);
    const room = this.room;
    this.room = undefined;
    void room?.disconnect();
    document.querySelectorAll('audio[data-driver-call="true"]').forEach((el) => el.remove());
    this.setCall({ phase: 'ended', endedReason: reason });
    setTimeout(() => {
      if (this.snap.call.phase === 'ended') {
        this.invitation = undefined;
        this.set({ call: IDLE_CALL });
      }
    }, 1600);
  }
}

/** A message safe to show for a failure. */
export function friendly(e: unknown): string {
  const status = (e as { response?: { status?: number } })?.response?.status;
  if (status === 403) return 'Your role cannot use driver chat. Ask an owner for the driver_chat.use permission.';
  if (status === 503) return 'Driver chat is not available yet.';
  if (e instanceof cf.CfMeetError) {
    if (e.code === 'NOT_CONFIGURED') return 'Chat is not set up for this app yet.';
    return 'Chat is unavailable right now. Please try again.';
  }
  return 'Chat is unavailable right now. Please try again.';
}
