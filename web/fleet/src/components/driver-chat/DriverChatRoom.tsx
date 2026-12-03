"use client";

// One driver chat: its messages (newest at the bottom, older on scroll up),
// photos and voice notes, typing and read ticks, and sending text or a photo.
// A finished assignment's chat stays readable but takes no new messages.

import {
  useCallback,
  useEffect,
  useLayoutEffect,
  useRef,
  useState,
} from "react";
import {
  Check,
  CheckCheck,
  ImagePlus,
  Loader2,
  Mic,
  Phone,
  PhoneIncoming,
  PhoneMissed,
  PhoneOff,
  PhoneOutgoing,
  Send,
  ShieldCheck,
  Square,
  X,
} from "lucide-react";
import * as cf from "@/lib/chat/cfmeet";
import type { DriverChat } from "@/lib/chat/driverChatService";
import { useDriverChat } from "./DriverChatProvider";

const MAX_PHOTO_BYTES = 15 * 1024 * 1024;

const clock = (ms: number) =>
  new Date(ms).toLocaleTimeString(undefined, {
    hour: "2-digit",
    minute: "2-digit",
  });
const day = (ms: number) =>
  new Date(ms).toLocaleDateString(undefined, {
    weekday: "long",
    day: "numeric",
    month: "short",
  });

type Pending = { clientMessageId: string; text: string; failed?: boolean };

const callLength = (ms: number) => {
  const s = Math.round(ms / 1000);
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
};

/** A call in the timeline, from the fleet's side. */
function CallRow({ entry }: { entry: cf.CallLogEntry }) {
  const answered = entry.outcome === "ANSWERED";
  const [Icon, label, alarming] = answered
    ? [
        entry.outbound ? PhoneOutgoing : PhoneIncoming,
        `Voice call${entry.durationMs ? ` · ${callLength(entry.durationMs)}` : ""}`,
        false,
      ]
    : entry.outbound
      ? [PhoneOutgoing, "No answer", false]
      : entry.outcome === "DECLINED"
        ? [PhoneOff, "Declined call", false]
        : [PhoneMissed, "Missed voice call", true];
  return (
    <p className="my-2 flex justify-center">
      <span
        className={`inline-flex items-center gap-1.5 rounded-full bg-surface px-3 py-1 text-xs shadow-sm ${alarming ? "text-red-600" : "text-ink-700"}`}
      >
        <Icon className="h-3.5 w-3.5" />
        {label} · {clock(entry.at)}
      </span>
    </p>
  );
}

function newId() {
  return Array.from(crypto.getRandomValues(new Uint8Array(12)), (b) =>
    b.toString(16).padStart(2, "0"),
  ).join("");
}

export function DriverChatRoom({ thread }: { thread: DriverChat }) {
  const { engine, snap } = useDriverChat();
  const conversationId = thread.conversationId;
  const [messages, setMessages] = useState<cf.ChatMessage[]>([]);
  const [pending, setPending] = useState<Pending[]>([]);
  const [loading, setLoading] = useState(true);
  const [hasOlder, setHasOlder] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [draft, setDraft] = useState("");
  const [uploading, setUploading] = useState(false);
  const [recording, setRecording] = useState(false);
  const recorder = useRef<{
    media: MediaRecorder;
    stream: MediaStream;
    chunks: Blob[];
    cancelled: boolean;
  } | null>(null);
  const [files, setFiles] = useState<
    Record<string, { info?: cf.ChatAttachment; url?: string }>
  >({});
  const scroller = useRef<HTMLDivElement>(null);
  const atBottom = useRef(true);
  const typingSent = useRef(false);
  const typingStop = useRef<ReturnType<typeof setTimeout> | undefined>(
    undefined,
  );
  const open = thread.state === "OPEN" && thread.canMessage;
  const [calls, setCalls] = useState<cf.CallLogEntry[]>([]);
  const callPhase = snap.call.phase;

  // This chat's calls, read again whenever a call ends.
  useEffect(() => {
    if (!engine || callPhase !== "idle") return;
    let cancelled = false;
    engine
      .callLog(thread)
      .then((list) => {
        if (!cancelled) setCalls(list);
      })
      .catch(() => {
        // The chat works without its call log.
      });
    return () => {
      cancelled = true;
    };
  }, [engine, thread, callPhase]);
  // Calls shown before each message, and after the last one. With older
  // messages still unloaded, calls before the first loaded one wait for them.
  const callsBefore = (i: number) =>
    calls.filter(
      (c) =>
        (i === 0
          ? !hasOlder || c.at >= messages[0].createdAt
          : c.at >= messages[i - 1].createdAt) && c.at < messages[i].createdAt,
    );
  const lastAt = messages.length ? messages[messages.length - 1].createdAt : -1;
  const callsAfter = calls.filter(
    (c) => c.at >= lastAt && (messages.length > 0 || !hasOlder),
  );
  const supportNames = Object.fromEntries(
    (thread.support ?? []).map((s) => [s.userId, s.displayName]),
  );

  const merge = useCallback((fresh: cf.ChatMessage[]) => {
    setMessages((current) => {
      const byId = new Map(current.map((m) => [m.id, m]));
      for (const m of fresh) byId.set(m.id, m);
      return [...byId.values()].sort((a, b) => a.sequence - b.sequence);
    });
    setPending((p) =>
      p.filter(
        (o) => !fresh.some((m) => m.clientMessageId === o.clientMessageId),
      ),
    );
  }, []);

  // Photo and voice-note details, then their bytes, once per attachment.
  const loadFiles = useCallback(
    async (list: cf.ChatMessage[]) => {
      if (!engine) return;
      const token = await engine.clientToken();
      for (const m of list) {
        for (const id of m.attachmentIds) {
          setFiles((f) => (f[id] ? f : { ...f, [id]: {} }));
          try {
            const info = await cf.attachmentInfo(token, conversationId, id);
            const blob = await cf.downloadAttachment(token, conversationId, id);
            setFiles((f) => ({
              ...f,
              [id]: { info, url: f[id]?.url ?? URL.createObjectURL(blob) },
            }));
          } catch {
            // Shown as an unavailable file.
          }
        }
      }
    },
    [engine, conversationId],
  );

  const markRead = useCallback(
    (list: cf.ChatMessage[]) => {
      const last = list[list.length - 1];
      if (engine && last && document.visibilityState === "visible")
        void engine.markRead(conversationId, last.sequence);
    },
    [engine, conversationId],
  );

  // First page, newest last. The page remounts this per chat (key), so
  // state starts fresh.
  useEffect(() => {
    if (!engine) return;
    let cancelled = false;
    (async () => {
      try {
        const newest = (
          await cf.listMessages(await engine.clientToken(), conversationId)
        ).reverse();
        if (cancelled) return;
        setMessages(newest);
        setHasOlder(newest.length >= 40);
        markRead(newest);
        engine.queryReceipts(conversationId);
        void loadFiles(newest);
      } catch (e) {
        if (!cancelled)
          setError(
            e instanceof cf.CfMeetError && e.gone
              ? "This chat is no longer available."
              : "Messages could not load. Please try again.",
          );
      } finally {
        if (!cancelled) setLoading(false);
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [engine, conversationId, loadFiles, markRead]);

  // New messages as they arrive.
  useEffect(() => {
    if (!engine) return;
    return engine.onMessages(async (id) => {
      if (id !== conversationId) return;
      try {
        const latest = (
          await cf.listMessages(await engine.clientToken(), conversationId, {
            limit: 20,
          })
        ).reverse();
        merge(latest);
        markRead(latest);
        void loadFiles(latest);
      } catch {
        // Picked up on the next event.
      }
    });
  }, [engine, conversationId, merge, markRead, loadFiles]);

  // Free photo memory when leaving the chat.
  useEffect(
    () => () => {
      setFiles((f) => {
        Object.values(f).forEach((x) => x.url && URL.revokeObjectURL(x.url));
        return {};
      });
    },
    [conversationId],
  );

  const typing = Boolean(snap.typing[conversationId]);
  useLayoutEffect(() => {
    const el = scroller.current;
    if (el && atBottom.current) el.scrollTop = el.scrollHeight;
  }, [messages, pending, typing]);

  async function loadOlder() {
    if (!engine || !hasOlder || messages.length === 0) return;
    const el = scroller.current;
    const before = el?.scrollHeight ?? 0;
    try {
      const older = (
        await cf.listMessages(await engine.clientToken(), conversationId, {
          before: messages[0].sequence,
        })
      ).reverse();
      setHasOlder(older.length >= 40);
      merge(older);
      void loadFiles(older);
      requestAnimationFrame(() => {
        if (el) el.scrollTop = el.scrollHeight - before;
      });
    } catch {
      // Try again on the next scroll.
    }
  }

  function onScroll() {
    const el = scroller.current;
    if (!el) return;
    atBottom.current = el.scrollHeight - el.scrollTop - el.clientHeight < 80;
    if (el.scrollTop < 40) void loadOlder();
  }

  function onDraft(value: string) {
    setDraft(value);
    if (!engine || !open) return;
    if (!typingSent.current && value.trim()) {
      typingSent.current = true;
      engine.typing(conversationId, true);
    }
    clearTimeout(typingStop.current);
    typingStop.current = setTimeout(() => {
      typingSent.current = false;
      engine.typing(conversationId, false);
    }, 3000);
  }

  async function sendText(text: string, clientMessageId = newId()) {
    if (!engine || !text.trim()) return;
    setPending((p) => [
      ...p.filter((o) => o.clientMessageId !== clientMessageId),
      { clientMessageId, text },
    ]);
    atBottom.current = true;
    try {
      const sent = await cf.sendMessage(
        await engine.clientToken(),
        conversationId,
        { clientMessageId, text: text.trim() },
      );
      merge([sent]);
    } catch {
      setPending((p) =>
        p.map((o) =>
          o.clientMessageId === clientMessageId ? { ...o, failed: true } : o,
        ),
      );
    }
  }

  // Voice notes are AAC in MP4, the format the phone apps record and play.
  // A browser that cannot record it says so rather than sending a note the
  // phones could not play.
  const VOICE_TYPE = ["audio/mp4;codecs=mp4a.40.2", "audio/mp4"].find(
    (t) =>
      typeof MediaRecorder !== "undefined" && MediaRecorder.isTypeSupported(t),
  );
  const MAX_VOICE_MS = 2 * 60_000;

  async function startVoice() {
    if (!VOICE_TYPE) {
      setError(
        "This browser cannot record voice notes the phones can play. Use a recent Chrome, Edge or Safari.",
      );
      return;
    }
    setError(null);
    let stream: MediaStream;
    try {
      stream = await navigator.mediaDevices.getUserMedia({ audio: true });
    } catch {
      setError("Allow microphone access to record a voice note.");
      return;
    }
    const media = new MediaRecorder(stream, { mimeType: VOICE_TYPE });
    const state = { media, stream, chunks: [] as Blob[], cancelled: false };
    recorder.current = state;
    let startedAt = 0;
    media.onstart = (e) => {
      startedAt = e.timeStamp;
    };
    media.ondataavailable = (e) => e.data.size && state.chunks.push(e.data);
    media.onstop = (e) => {
      stream.getTracks().forEach((t) => t.stop());
      recorder.current = null;
      setRecording(false);
      const durationMs = e.timeStamp - startedAt;
      if (state.cancelled || durationMs < 800) return;
      void sendVoice(new Blob(state.chunks, { type: "audio/mp4" }), durationMs);
    };
    media.start();
    setRecording(true);
    setTimeout(() => {
      if (recorder.current === state && media.state === "recording")
        media.stop();
    }, MAX_VOICE_MS);
  }

  function stopVoice(cancel: boolean) {
    const r = recorder.current;
    if (!r) return;
    r.cancelled = cancel;
    if (r.media.state === "recording") r.media.stop();
  }

  // Never leave the microphone on when leaving the chat.
  useEffect(() => () => stopVoice(true), []);

  async function sendVoice(blob: Blob, durationMs: number) {
    if (!engine) return;
    setUploading(true);
    try {
      const token = await engine.clientToken();
      const attachmentId = await cf.uploadAttachment(
        token,
        conversationId,
        blob,
        { kind: "VOICE_NOTE", fileName: "voice-note.m4a", durationMs },
      );
      // CF Meet needs text with an attachment; the apps hide this label.
      const sent = await cf.sendMessage(token, conversationId, {
        clientMessageId: newId(),
        text: "Voice message",
        attachmentIds: [attachmentId],
      });
      atBottom.current = true;
      merge([sent]);
      void loadFiles([sent]);
    } catch {
      setError("The voice note could not be sent. Please try again.");
    } finally {
      setUploading(false);
    }
  }

  async function sendPhoto(file: File) {
    if (!engine) return;
    if (!file.type.startsWith("image/") || file.size > MAX_PHOTO_BYTES) {
      setError("Choose a photo under 15 MB.");
      return;
    }
    setUploading(true);
    setError(null);
    try {
      const token = await engine.clientToken();
      const attachmentId = await cf.uploadAttachment(
        token,
        conversationId,
        file,
        { kind: "IMAGE", fileName: file.name || "photo.jpg" },
      );
      // CF Meet needs text with an attachment; the apps hide this label.
      const sent = await cf.sendMessage(token, conversationId, {
        clientMessageId: newId(),
        text: "Photo",
        attachmentIds: [attachmentId],
      });
      atBottom.current = true;
      merge([sent]);
      void loadFiles([sent]);
    } catch {
      setError("The photo could not be sent. Please try again.");
    } finally {
      setUploading(false);
    }
  }

  const receipts = snap.receipts[conversationId] ?? { read: 0, delivered: 0 };
  const mine = (m: cf.ChatMessage) => m.senderId === snap.principalId;

  return (
    <div className="flex h-full min-h-0 flex-col">
      <header className="flex items-center gap-3 border-b border-line px-5 py-3">
        <div className="flex h-10 w-10 items-center justify-center rounded-full bg-primary-bg font-bold text-primary">
          {(thread.counterpartName || "D").slice(0, 1).toUpperCase()}
        </div>
        <div className="min-w-0 flex-1">
          <p className="truncate text-sm font-semibold text-ink-900">
            {thread.counterpartName || "Driver"}
          </p>
          <p className="truncate text-xs text-ink-500">
            {typing
              ? "typing…"
              : `${thread.title} · ${open ? "Chat and calls stay inside Karryam" : "Read-only"}`}
          </p>
        </div>
        {open && thread.canCall && (
          <button
            type="button"
            onClick={() => engine && void engine.callDriver(thread)}
            disabled={!engine || snap.call.phase !== "idle"}
            className="inline-flex h-9 items-center gap-2 rounded-lg border border-line px-3 text-sm font-semibold text-ink-700 hover:bg-surface-2 disabled:opacity-50"
          >
            <Phone className="h-4 w-4" /> Call
          </button>
        )}
      </header>

      <div
        ref={scroller}
        onScroll={onScroll}
        className="min-h-0 flex-1 overflow-y-auto bg-surface-2 px-5 py-4"
        aria-live="polite"
      >
        {loading && (
          <p className="py-10 text-center text-sm text-ink-500">
            Loading messages…
          </p>
        )}
        {!loading &&
          messages.length === 0 &&
          pending.length === 0 &&
          !error && (
            <p className="py-10 text-center text-sm text-ink-500">
              {open
                ? "No messages yet. Say hello to your driver."
                : "No messages in this chat."}
            </p>
          )}
        {messages.map((m, i) => {
          const prev = messages[i - 1];
          const newDay =
            !prev ||
            new Date(prev.createdAt).toDateString() !==
              new Date(m.createdAt).toDateString();
          const support = supportNames[m.senderId];
          const firstOfGroup = !prev || prev.senderId !== m.senderId || newDay;
          const photo = m.attachmentIds[0]
            ? files[m.attachmentIds[0]]
            : undefined;
          const caption =
            (photo?.info?.kind === "IMAGE" && m.text === "Photo") ||
            photo?.info?.kind === "VOICE_NOTE"
              ? ""
              : m.text;
          return (
            <div key={m.id}>
              {callsBefore(i).map((c) => (
                <CallRow key={c.callId} entry={c} />
              ))}
              {newDay && (
                <p className="my-3 text-center text-[11px] font-semibold uppercase tracking-wide text-ink-500">
                  {day(m.createdAt)}
                </p>
              )}
              {m.announcement ? (
                <p className="my-2 text-center text-xs text-ink-500">
                  {m.text}
                </p>
              ) : (
                <div
                  className={`flex ${mine(m) ? "justify-end" : "justify-start"} ${firstOfGroup ? "mt-2" : "mt-0.5"}`}
                >
                  <div
                    className={`max-w-[75%] rounded-2xl px-3 py-2 text-sm shadow-sm ${mine(m) ? "bg-primary text-white" : "bg-surface text-ink-900"}`}
                  >
                    {support && firstOfGroup && (
                      <p className="mb-1 flex items-center gap-1 text-xs font-semibold text-primary">
                        <ShieldCheck className="h-3.5 w-3.5" /> {support}
                      </p>
                    )}
                    {m.deleted ? (
                      <p className="italic opacity-70">
                        This message was deleted
                      </p>
                    ) : (
                      <>
                        {m.attachmentIds[0] &&
                          (photo?.url && photo.info?.kind === "IMAGE" ? (
                            <a
                              href={photo.url}
                              target="_blank"
                              rel="noreferrer"
                            >
                              {/* eslint-disable-next-line @next/next/no-img-element -- a private blob, not an optimisable asset */}
                              <img
                                src={photo.url}
                                alt="Photo from the chat"
                                className="mb-1 max-h-72 rounded-lg"
                              />
                            </a>
                          ) : photo?.url &&
                            photo.info?.kind === "VOICE_NOTE" ? (
                            <audio
                              controls
                              src={photo.url}
                              className="mb-1 max-w-full"
                              aria-label="Voice message"
                            />
                          ) : (
                            <p className="mb-1 text-xs opacity-70">
                              {photo?.info
                                ? "File unavailable"
                                : "Loading file…"}
                            </p>
                          ))}
                        {caption && (
                          <p className="whitespace-pre-wrap break-words">
                            {caption}
                          </p>
                        )}
                      </>
                    )}
                    <p
                      className={`mt-1 flex items-center justify-end gap-1 text-[10px] ${mine(m) ? "text-white/80" : "text-ink-500"}`}
                    >
                      {clock(m.createdAt)}
                      {mine(m) &&
                        (m.sequence <= receipts.read ? (
                          <CheckCheck
                            className="h-3.5 w-3.5 text-sky-200"
                            aria-label="Read"
                          />
                        ) : m.sequence <= receipts.delivered ? (
                          <CheckCheck
                            className="h-3.5 w-3.5"
                            aria-label="Delivered"
                          />
                        ) : (
                          <Check className="h-3.5 w-3.5" aria-label="Sent" />
                        ))}
                    </p>
                  </div>
                </div>
              )}
            </div>
          );
        })}
        {callsAfter.map((c) => (
          <CallRow key={c.callId} entry={c} />
        ))}
        {pending.map((o) => (
          <div key={o.clientMessageId} className="mt-0.5 flex justify-end">
            <div className="max-w-[75%] rounded-2xl bg-primary px-3 py-2 text-sm text-white opacity-80">
              <p className="whitespace-pre-wrap break-words">{o.text}</p>
              {o.failed ? (
                <button
                  type="button"
                  onClick={() => void sendText(o.text, o.clientMessageId)}
                  className="mt-1 text-[11px] font-semibold underline"
                >
                  Not sent · Retry
                </button>
              ) : (
                <p className="mt-1 text-right text-[10px]">Sending…</p>
              )}
            </div>
          </div>
        ))}
      </div>

      {error && (
        <p className="border-t border-line bg-red-bg px-5 py-2 text-xs text-red">
          {error}
        </p>
      )}

      {open ? (
        <form
          className="flex items-end gap-2 border-t border-line px-4 py-3"
          onSubmit={(e) => {
            e.preventDefault();
            const text = draft;
            setDraft("");
            clearTimeout(typingStop.current);
            if (typingSent.current && engine)
              engine.typing(conversationId, false);
            typingSent.current = false;
            void sendText(text);
          }}
        >
          {recording ? (
            <>
              <button
                type="button"
                onClick={() => stopVoice(true)}
                aria-label="Cancel voice note"
                className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-lg border border-line text-ink-600 hover:bg-surface-2"
              >
                <X className="h-4 w-4" />
              </button>
              <p
                className="flex h-10 flex-1 items-center gap-2 text-sm text-red"
                aria-live="polite"
              >
                <span className="h-2 w-2 animate-pulse rounded-full bg-red" />{" "}
                Recording… tap stop to send
              </p>
              <button
                type="button"
                onClick={() => stopVoice(false)}
                aria-label="Stop and send voice note"
                className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-lg bg-red text-white hover:opacity-90"
              >
                <Square className="h-4 w-4" />
              </button>
            </>
          ) : (
            <>
              <label
                className={`inline-flex h-10 w-10 shrink-0 cursor-pointer items-center justify-center rounded-lg border border-line text-ink-600 hover:bg-surface-2 ${uploading ? "pointer-events-none opacity-50" : ""}`}
                title="Send a photo"
              >
                {uploading ? (
                  <Loader2 className="h-4 w-4 animate-spin" />
                ) : (
                  <ImagePlus className="h-4 w-4" />
                )}
                <input
                  type="file"
                  accept="image/*"
                  className="hidden"
                  disabled={uploading}
                  onChange={(e) => {
                    const f = e.target.files?.[0];
                    e.target.value = "";
                    if (f) void sendPhoto(f);
                  }}
                />
              </label>
              <textarea
                value={draft}
                onChange={(e) => onDraft(e.target.value)}
                rows={1}
                maxLength={4000}
                placeholder="Message your driver"
                onKeyDown={(e) => {
                  if (e.key === "Enter" && !e.shiftKey) {
                    e.preventDefault();
                    e.currentTarget.form?.requestSubmit();
                  }
                }}
                className="max-h-32 min-h-10 flex-1 resize-none rounded-lg border border-field-border bg-field-bg px-3 py-2 text-sm text-ink-900 outline-none focus:border-primary"
              />
              {draft.trim() ? (
                <button
                  type="submit"
                  aria-label="Send"
                  className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-lg bg-primary text-white hover:bg-primary-hover"
                >
                  <Send className="h-4 w-4" />
                </button>
              ) : (
                <button
                  type="button"
                  onClick={() => void startVoice()}
                  disabled={uploading}
                  aria-label="Record a voice note"
                  title="Record a voice note"
                  className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-lg bg-primary text-white hover:bg-primary-hover disabled:opacity-40"
                >
                  <Mic className="h-4 w-4" />
                </button>
              )}
            </>
          )}
        </form>
      ) : (
        <p className="border-t border-line px-5 py-3 text-center text-xs text-ink-500">
          {thread.closeReason === "CANCELLED"
            ? "This job was cancelled."
            : "This job is finished."}{" "}
          The chat is read-only.
        </p>
      )}
    </div>
  );
}
