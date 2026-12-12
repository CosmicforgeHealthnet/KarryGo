"use client";

// The call card: rings for an incoming driver call on any page, and shows an
// outgoing or live call with mute and hang-up. Voice only.

import { useEffect, useState } from "react";
import { Mic, MicOff, Phone, PhoneOff } from "lucide-react";
import { useDriverChat } from "./DriverChatProvider";

function useClock(since?: number) {
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    if (!since) return;
    const t = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(t);
  }, [since]);
  if (!since) return "";
  const s = Math.max(0, Math.floor((now - since) / 1000));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
}

export function DriverCallOverlay() {
  const { engine, snap } = useDriverChat();
  const call = snap.call;
  const clock = useClock(call.phase === "connected" ? call.connectedAt : undefined);
  if (!engine || call.phase === "idle") return null;

  const status =
    call.phase === "incoming" ? "Incoming call" :
    call.phase === "outgoing" ? "Calling…" :
    call.phase === "connecting" ? "Connecting…" :
    call.phase === "connected" ? clock :
    call.endedReason ?? "Call ended";

  return (
    <div role="dialog" aria-live="assertive" aria-label={`Call with ${call.peerName}`}
      className="fixed bottom-6 right-6 z-50 w-[min(92vw,320px)] rounded-2xl border border-line bg-surface p-5 shadow-xl">
      <div className="flex items-center gap-3">
        <div className="flex h-12 w-12 items-center justify-center rounded-full bg-primary-bg text-lg font-bold text-primary">
          {(call.peerName || "D").slice(0, 1).toUpperCase()}
        </div>
        <div className="min-w-0">
          <p className="truncate text-sm font-semibold text-ink-900">{call.peerName || "Driver"}</p>
          <p className="text-xs text-ink-500">{status}</p>
        </div>
      </div>
      <div className="mt-4 flex justify-end gap-2">
        {call.phase === "incoming" && (
          <>
            <button type="button" onClick={() => void engine.decline()}
              className="inline-flex h-10 items-center gap-2 rounded-lg bg-red px-4 text-sm font-semibold text-white hover:opacity-90">
              <PhoneOff className="h-4 w-4" /> Decline
            </button>
            <button type="button" onClick={() => void engine.accept()}
              className="inline-flex h-10 items-center gap-2 rounded-lg bg-green px-4 text-sm font-semibold text-white hover:opacity-90">
              <Phone className="h-4 w-4" /> Answer
            </button>
          </>
        )}
        {(call.phase === "outgoing" || call.phase === "connecting" || call.phase === "connected") && (
          <>
            {call.phase === "connected" && (
              <button type="button" onClick={() => void engine.toggleMute()} aria-pressed={call.muted}
                className="inline-flex h-10 items-center gap-2 rounded-lg border border-line px-4 text-sm font-semibold text-ink-700 hover:bg-surface-2">
                {call.muted ? <MicOff className="h-4 w-4" /> : <Mic className="h-4 w-4" />} {call.muted ? "Unmute" : "Mute"}
              </button>
            )}
            <button type="button" onClick={() => void engine.hangUp()}
              className="inline-flex h-10 items-center gap-2 rounded-lg bg-red px-4 text-sm font-semibold text-white hover:opacity-90">
              <PhoneOff className="h-4 w-4" /> End
            </button>
          </>
        )}
      </div>
    </div>
  );
}
