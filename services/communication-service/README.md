# communication-service

In-app chat and voice calls for every Karryam app, run on CF Meet. Karryam
decides who may talk, when a conversation opens and closes, and who is in it;
CF Meet carries the messages, media, calls and realtime delivery. Nobody needs
a CF Meet account, and no phone number or email is ever shared between
registered users.

## How it fits

```
domain service (vendor, dispatch, taxi, hauling, fleet)
   │ outbox event: thread opened / participant set / thread closed
   ▼
communication-service ── desired state in Postgres ── sync worker ──► CF Meet
   ▲
   │ signed internal call after the service authenticated the person:
   │ "chat session for this account", "my threads", "call the other side"
domain service ◄── app
```

* **No public routes.** Apps never call this service. Each domain service
  authenticates its own users (session, suspension and permissions checked on
  every request) and then calls `/internal/communication/v1` with its
  service signature. A service may only act for the account types it signs in
  (`DefaultActorOwners`), and may only drive the thread kinds the contract
  gives it (`shared/go/commcontract`).
* **Desired state, not commands.** An event only changes what a conversation
  should look like. The sync worker makes CF Meet match it, idempotently, with
  backoff while CF Meet is unavailable. A change that lands during a sync bumps
  the generation and is synced again, so nothing is lost or reordered.
* **Ordering.** Each event carries the outbox `AggregateVersion`; an event not
  newer than the last one applied to its thread is ignored. A closed thread
  never reopens, and a close that arrives before its opening leaves a closed
  tombstone.
* **Ownership.** Every CF Meet conversation is owned by one system account
  (`system:karryam`), never by a participant, so a replaced rider or driver can
  always be removed. The system account never receives a session.

## Rules it enforces

| Rule | Where |
|---|---|
| A conversation exists only for an order, delivery, booking or assignment | contract kinds; only domain events create threads |
| One holder per slot; a replaced participant loses chat and any live call at once | `models.setSlot`, `sync.stopCalls`, partial unique index |
| Closed: read-only, no new messages or calls, ongoing calls ended | `models.Closed`, `sync.syncThread`, `PlaceCall` |
| Viewable 30 days after close, deleted after 90 unless under legal hold | `RetentionPass`, `PurgePass`, `COMMUNICATION_VIEW_DAYS` / `KEEP_DAYS` |
| Voice only, never recorded | `cfmeet.PlaceVoiceCall`; nothing calls the CF Meet upgrade route |
| No phone numbers or emails as display names | `commcontract.CleanDisplayName` |
| Who used chat and calls, including the staff member behind a branch | `comm_access_log` (append-only trigger) |

## Running

```
COMMUNICATION_DATABASE_URL=postgres://...       # own database
COMMUNICATION_CFMEET_CREDENTIAL=cfmk_sbx_...     # Karryam's CF Meet platform credential
COMMUNICATION_SERVICE_SECRETS=vendor-service=...,customer-service=...
COMMUNICATION_MIGRATION=true
go run ./cmd
```

All settings and their meaning: `deploy/platform/env/communication.env.example`.

## Tests

```
go test ./...                                                  # rules, use cases, routes
COMMUNICATION_TEST_DATABASE_URL=postgres://.../x_test go test ./...   # plus Postgres
```

The Postgres tests wipe the named database, so it must end in `_test`.

## Before the first deploy

The staging deploy skips a service whose settings files are missing on the
server (and reports it). Before this service can run there:

1. In the CF Meet developer console, create Karryam's project and a SANDBOX
   environment, give the project the permissions listed in the settings
   example, and create a platform credential with them.
2. Create `/opt/karrygo/communication-service/communication.env` and `db.env`
   (mode 600) from the examples, with the credential and a generated secret per
   calling service. Each calling service gets the same secret in its own
   settings.

## Known CF Meet limits

* A MANAGED message with a photo, voice note or file must also carry text.
  Apps send a short caption ("Photo", "Voice message") until CF Meet allows
  attachment-only messages.
