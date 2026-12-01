// lib/chat/driverChatService.ts
//
// Fleet's driver chat routes (fleet-partner-service /driver-chat). Staff act
// as the company; the backend checks driver_chat.use and records who did
// what. Responses use the standard envelope { data, meta }.

import apiClient from '@/lib/api/client';

export type DriverChatGrant = { userToken: string; userId: string; expiresAt: string };

export type DriverChat = {
  threadId: string;
  kind: string;
  /** The assignment the chat is about. */
  reference: string;
  title: string;
  state: 'OPEN' | 'CLOSED' | string;
  closeReason?: string;
  closedAt?: string | null;
  conversationId: string;
  canMessage: boolean;
  canCall: boolean;
  counterpartName?: string;
  counterpartRole?: string;
  counterpartUserId?: string;
  support?: { userId: string; displayName: string }[] | null;
};

export const driverChatService = {
  async session(): Promise<DriverChatGrant> {
    const res = await apiClient.post<{ data: DriverChatGrant }>('/driver-chat/session', {});
    return res.data.data;
  },

  async threads(): Promise<DriverChat[]> {
    const res = await apiClient.get<{ data: { threads: DriverChat[] } }>('/driver-chat/threads');
    return res.data.data?.threads ?? [];
  },

  async call(threadId: string, endpointId: string, requestKey: string): Promise<{ callId: string; state: string; sessionId?: string }> {
    const res = await apiClient.post<{ data: { callId: string; state: string; sessionId?: string } }>(
      `/driver-chat/threads/${encodeURIComponent(threadId)}/calls`, { endpointId, requestKey });
    return res.data.data;
  },

  async endCall(callId: string): Promise<void> {
    await apiClient.post(`/driver-chat/calls/${encodeURIComponent(callId)}/end`, {});
  },
};
