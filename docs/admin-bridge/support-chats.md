# HQ support in Karryam chats

HQ support staff can find, read and join the in-app chats between customers,
vendors and riders, for a support case. Contract `karryam.support-chats.v1`,
owner `communication-service`. Everything is off by default.

## Routes (bridge base `/internal/karryam-admin/v1`)

All are `POST` with a JSON body, so the case reference is covered by the
signature. Every body needs `case_reference`.

| Capability | Path | Body | Returns |
|---|---|---|---|
| `hq.chats.find` | `/hq/support/chats/lookups` | `reference`: order, delivery, booking or trip id | The chats, their participants (role and first name only), who from support is in them, and whether each can be read or joined |
| `hq.chats.read` | `/hq/support/chats/{thread_id}/transcripts` | `before` (sequence, optional), `limit` (1-100, default 50) | A page of messages, newest first, each with the sender's role and name. Deleted messages have no text |
| `hq.chats.file` | `/hq/support/chats/{thread_id}/files` | `attachment_id` | A short-lived download link for a photo or voice note |
| `hq.chats.join` | `/hq/support/chats/{thread_id}/joins` | `minutes` (5-240, default 60) | A CF Meet chat session (`userToken`, `conversationId`) for the agent to talk in the chat |
| `hq.chats.leave` | `/hq/support/chats/{thread_id}/leaves` | — | `{"left": true}` |
| `hq.chats.hold` | `/hq/support/chats/{thread_id}/legal-holds` | `hold`: true to hold, false to lift | `{"legalHold": true}` or `false`. A held chat is never deleted; once lifted it is deleted at the end of its 90 days as usual |

Join, leave and hold also need `ADMIN_REMOTE_WRITES_ENABLED`.

## Rules

- The agent is always the verified staff subject (`sub`). Nothing in the body
  names who acts.
- Every request needs a support case. communication-service writes each
  lookup, read, file, join, leave and legal hold to its append-only log with the agent and
  the case, and the bridge audits the request as for every HQ route.
- Reading works on open and closed chats until they are deleted (90 days after
  close, unless under legal hold). Searching a booking or trip id finds every
  driver's chat on it. Joining works only on open chats.
- A join ends on its own when its time runs out; the agent is removed from the
  chat within about a minute.
- Participants see support as "Karryam Support", with a shield, apart from the
  other side. Support reading a chat never shows as "read" to anyone.
- Chats carry no market or tenant at the source. The signed policy rule must
  grant `hq.chats.*` only to platform-wide support roles.

## Turning it on

admin-backoffice-service:

```
ADMIN_HQ_SUPPORT_CHATS_ENABLED=true
ADMIN_COMMUNICATION_ORIGIN=<communication-service address>
ADMIN_COMMUNICATION_SECRET_FILE=<file holding the key>
```

communication-service: add `admin-backoffice-service=<secret>` to
`COMMUNICATION_SERVICE_SECRETS`.

The two must be the same secret. communication-service reads it as plain
text; the admin key file holds that same text base64url-encoded (no padding):

```
SECRET=$(openssl rand -hex 32)
printf %s "$SECRET" | basenc --base64url | tr -d '=\n' > communication.key
```

HQ also needs signed policy rules for the five capabilities naming owner
`communication-service` and contract `karryam.support-chats.v1`.

## For the HQ team

What HQ needs to build:

1. A support chat screen. Find chats by order or booking number, show the
   transcript, open photos and voice notes from the file links, and offer
   Join and Leave on open chats, and a legal hold switch (`legalHold` in the
   find result shows the current state).
2. To talk after joining, use the returned `userToken` with CF Meet's chat API
   for `conversationId`, the same way the Karryam apps do. Support only sees
   messages sent after joining in that live view, so keep showing the
   transcript for the earlier history.
3. Signed policy rules for `hq.chats.find`, `hq.chats.read`, `hq.chats.file`,
   `hq.chats.join`, `hq.chats.leave` and `hq.chats.hold`, for platform-wide
   support roles only (hold for legal or senior support staff).
