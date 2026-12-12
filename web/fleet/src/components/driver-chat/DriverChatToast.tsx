"use client";

// A driver's new message while the staff member is on another page: who sent
// it and a preview, for a few seconds. Clicking opens that chat.

import { useEffect, useRef, useState } from "react";
import { usePathname, useRouter } from "next/navigation";
import { MessageSquare, X } from "lucide-react";
import { requestOpenChat, useDriverChat } from "./DriverChatProvider";

type Toast = { threadId: string; from: string; text: string };

const CHATS = "/operations/driver-chats";

export function DriverChatToast() {
  const { snap } = useDriverChat();
  const pathname = usePathname();
  const router = useRouter();
  const [toast, setToast] = useState<Toast | null>(null);
  const shown = useRef<Record<string, string>>({});
  const since = useRef<number | null>(null);

  useEffect(() => {
    // Only messages that arrive from now on, never the history on load.
    since.current ??= Date.now();
    if (pathname?.startsWith(CHATS)) return;
    for (const t of snap.threads) {
      const m = snap.lastMessage[t.conversationId];
      if (!m || m.announcement || m.senderId === snap.principalId || m.createdAt < since.current) continue;
      if (shown.current[t.conversationId] === m.id) continue;
      shown.current[t.conversationId] = m.id;
      const support = t.support?.find((s) => s.userId === m.senderId);
      setToast({ threadId: t.threadId, from: support?.displayName ?? t.counterpartName ?? "Driver", text: m.text || "New message" });
    }
  }, [snap.threads, snap.lastMessage, snap.principalId, pathname]);

  useEffect(() => {
    if (!toast) return;
    const timer = setTimeout(() => setToast(null), 5000);
    return () => clearTimeout(timer);
  }, [toast]);

  if (!toast || pathname?.startsWith(CHATS)) return null;
  return (
    <div className="fixed right-4 top-4 z-50 w-80 max-w-[calc(100vw-2rem)] rounded-2xl border border-ink-100 bg-surface shadow-lg">
      <div className="flex items-start gap-3 p-3">
        <button
          type="button"
          className="flex min-w-0 flex-1 items-start gap-3 text-left"
          onClick={() => {
            requestOpenChat(toast.threadId);
            setToast(null);
            router.push(CHATS);
          }}
        >
          <MessageSquare className="mt-0.5 h-5 w-5 shrink-0 text-primary" />
          <span className="min-w-0">
            <span className="block truncate text-sm font-semibold text-ink-900">{toast.from}</span>
            <span className="line-clamp-2 text-sm text-ink-500">{toast.text}</span>
          </span>
        </button>
        <button type="button" aria-label="Dismiss" className="text-ink-500 hover:text-ink-900" onClick={() => setToast(null)}>
          <X className="h-4 w-4" />
        </button>
      </div>
    </div>
  );
}
