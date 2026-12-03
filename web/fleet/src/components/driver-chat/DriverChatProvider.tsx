"use client";

// One live driver chat for the signed-in company, shared by every dashboard
// page: the chat screen reads it, and the call overlay rings on any page. It
// starts once the company is known and stops (hanging up any call) when the
// staff member signs out or switches company.

import { createContext, useContext, useEffect, useMemo, useSyncExternalStore, type ReactNode } from "react";
import { DriverChatEngine, type Snapshot } from "@/lib/chat/driverChatEngine";
import { useAuthStore } from "@/lib/stores/authStore";
import { useOrganizationStore } from "@/lib/stores/organizationStore";
import { DriverCallOverlay } from "./DriverCallOverlay";
import { DriverChatToast } from "./DriverChatToast";

const EngineContext = createContext<DriverChatEngine | null>(null);

const OFF: Snapshot = { status: "off", threads: [], lastMessage: {}, unread: {}, typing: {}, receipts: {}, call: { phase: "idle", peerName: "", muted: false } };
const noop = () => () => undefined;

export function DriverChatProvider({ children }: { children: ReactNode }) {
  const organizationId = useOrganizationStore((s) => s.organization?.organizationId ?? null);
  const signedIn = useAuthStore((s) => Boolean(s.accessToken));
  const engine = useMemo(() => (organizationId && signedIn ? new DriverChatEngine(organizationId) : null), [organizationId, signedIn]);

  useEffect(() => {
    if (!engine) return;
    void engine.start();
    return () => {
      void engine.stop();
    };
  }, [engine]);

  return (
    <EngineContext.Provider value={engine}>
      {children}
      {engine && <DriverCallOverlay />}
      {engine && <DriverChatToast />}
    </EngineContext.Provider>
  );
}

let openNext: string | null = null;

/** Asks the driver chats page to open this chat when it next shows. */
export function requestOpenChat(threadId: string) {
  openNext = threadId;
}

/** The chat a toast asked to open, once. */
export function takeOpenChatRequest() {
  const id = openNext;
  openNext = null;
  return id;
}

/** The company's driver chat engine and its current state. */
export function useDriverChat() {
  const engine = useContext(EngineContext);
  const snap = useSyncExternalStore(engine?.subscribe ?? noop, engine?.getSnapshot ?? (() => OFF), () => OFF);
  return { engine, snap };
}
