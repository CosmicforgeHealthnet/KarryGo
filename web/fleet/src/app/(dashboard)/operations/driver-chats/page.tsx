"use client";

// Driver chats: the company's chats with its drivers, one per assignment.
// Open jobs first; a finished job's chat stays readable for 30 days.

import { useMemo, useState } from "react";
import { MessageSquare, RefreshCw } from "lucide-react";
import { DriverChatRoom } from "@/components/driver-chat/DriverChatRoom";
import { takeOpenChatRequest, useDriverChat } from "@/components/driver-chat/DriverChatProvider";

const when = (ms?: number) => {
  if (!ms) return "";
  const d = new Date(ms);
  return d.toDateString() === new Date().toDateString()
    ? d.toLocaleTimeString(undefined, { hour: "2-digit", minute: "2-digit" })
    : d.toLocaleDateString(undefined, { day: "numeric", month: "short" });
};

export default function DriverChatsPage() {
  const { engine, snap } = useDriverChat();
  const [selected, setSelected] = useState<string | null>(takeOpenChatRequest);
  const [refreshing, setRefreshing] = useState(false);
  const thread = useMemo(() => snap.threads.find((t) => t.threadId === selected) ?? null, [snap.threads, selected]);

  async function refresh() {
    if (!engine) return;
    setRefreshing(true);
    try {
      await engine.refresh();
    } catch {
      // The list keeps what it had.
    } finally {
      setRefreshing(false);
    }
  }

  return (
    <div className="space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="text-xl font-bold text-ink-900">Driver chats</h1>
          <p className="text-sm text-ink-500">Message and call your drivers about their jobs. Phone numbers are never shared.</p>
        </div>
        <button type="button" onClick={() => void refresh()} disabled={!engine || refreshing}
          className="inline-flex h-9 items-center gap-2 rounded-lg border border-line px-3 text-sm font-semibold text-ink-700 hover:bg-surface-2 disabled:opacity-50">
          <RefreshCw className={`h-4 w-4 ${refreshing ? "animate-spin" : ""}`} /> Refresh
        </button>
      </div>

      {snap.status === "unavailable" || snap.status === "off" ? (
        <div className="rounded-lg border border-line bg-surface px-4 py-16 text-center text-sm text-ink-500">
          {snap.error ?? "Driver chat is starting…"}
        </div>
      ) : (
        <div className="grid h-[calc(100vh-13rem)] min-h-[480px] overflow-hidden rounded-lg border border-line bg-surface md:grid-cols-[320px_1fr]">
          <aside className={`min-h-0 overflow-y-auto border-line md:border-r ${thread ? "hidden md:block" : ""}`} aria-label="Chats">
            {snap.status === "connecting" && snap.threads.length === 0 && <p className="px-4 py-10 text-center text-sm text-ink-500">Loading chats…</p>}
            {snap.status === "ready" && snap.threads.length === 0 && (
              <div className="px-6 py-16 text-center">
                <MessageSquare className="mx-auto h-8 w-8 text-ink-400" />
                <p className="mt-3 text-sm font-semibold text-ink-900">No driver chats yet</p>
                <p className="mt-1 text-xs text-ink-500">When a driver accepts a job, you can chat with them here.</p>
              </div>
            )}
            {snap.threads.map((t) => {
              const last = snap.lastMessage[t.conversationId];
              const unread = snap.unread[t.conversationId] ?? 0;
              const active = t.threadId === selected;
              return (
                <button key={t.threadId} type="button" onClick={() => setSelected(t.threadId)} aria-current={active}
                  className={`flex w-full items-center gap-3 border-b border-line px-4 py-3 text-left hover:bg-surface-2 ${active ? "bg-surface-2" : ""}`}>
                  <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-primary-bg font-bold text-primary">
                    {(t.counterpartName || "D").slice(0, 1).toUpperCase()}
                  </div>
                  <div className="min-w-0 flex-1">
                    <div className="flex items-center gap-2">
                      <p className={`flex-1 truncate text-sm ${unread ? "font-bold" : "font-semibold"} text-ink-900`}>{t.counterpartName || "Driver"}</p>
                      <span className={`text-[11px] ${unread ? "font-bold text-primary" : "text-ink-500"}`}>{when(last?.createdAt)}</span>
                    </div>
                    <div className="mt-0.5 flex items-center gap-2">
                      <span className={`rounded px-1.5 py-0.5 text-[10px] font-semibold ${t.state === "OPEN" ? "bg-primary-bg text-primary" : "bg-surface-2 text-ink-500"}`}>
                        {t.state === "OPEN" ? t.title.replace("Job ", "") : t.closeReason === "CANCELLED" ? "Cancelled" : "Finished"}
                      </span>
                      <p className={`flex-1 truncate text-xs ${unread ? "text-ink-900" : "text-ink-500"}`}>
                        {last ? (last.deleted ? "Message deleted" : last.attachmentIds.length ? (last.text === "Voice message" ? "Voice message" : "Photo") : last.text) : t.state === "OPEN" ? "Say hello" : "No messages"}
                      </p>
                      {unread > 0 && <span className="rounded-full bg-primary px-1.5 text-[10px] font-bold text-white">{unread > 99 ? "99+" : unread}</span>}
                    </div>
                  </div>
                </button>
              );
            })}
          </aside>
          <section className={`min-h-0 ${thread ? "" : "hidden md:flex md:items-center md:justify-center"}`}>
            {thread ? (
              <div className="flex h-full flex-col">
                <button type="button" onClick={() => setSelected(null)} className="border-b border-line px-4 py-2 text-left text-xs font-semibold text-primary md:hidden">← All chats</button>
                <div className="min-h-0 flex-1"><DriverChatRoom key={thread.threadId} thread={thread} /></div>
              </div>
            ) : (
              <p className="text-sm text-ink-500">Choose a chat to read it.</p>
            )}
          </section>
        </div>
      )}
    </div>
  );
}
