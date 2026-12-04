# ADR-014 (W5): Field encryption without a cloud KMS

- Status: PROPOSED (W5, 2026-12-03)
- Affected specification: Sections 57.7, 64.4, 71.6.4

## Context

Spec 64.4 asks for envelope encryption of sensitive columns with keys held
in a key management service, a key id on every ciphertext, and rotation.
KarryGo has no cloud KMS (no AWS KMS, GCP KMS or Vault) provisioned for any
service, and adding one is an infrastructure decision outside this work
stream.

## Decision

`internal/platform/fieldcrypto` implements real envelope encryption behind a
`KMS` interface:

- every sealed value gets a fresh random 256-bit data key; the data key is
  wrapped (AES-256-GCM) by a key-encryption key (KEK) named by a key id;
- the stored value is `fce1.<keyId>.<wrapped data key>.<nonce||ciphertext>`,
  and the data ciphertext is bound to its column by additional
  authenticated data, so a value copied into another column does not open;
- the only adapter shipped is `LocalKMS`, which holds KEKs parsed from
  `FIELD_ENCRYPTION_KEYS` (`keyId:base64(32 bytes)`, comma-separated) with
  `FIELD_ENCRYPTION_KEY_ID` naming the KEK for new values. KEKs live only in
  process memory and must come from the deployment's secret store, never
  from a table this service owns;
- rotation: add the new KEK, switch `FIELD_ENCRYPTION_KEY_ID`, run
  `go run ./cmd/fieldcrypto-backfill`, then remove the retired KEK. Values
  under a removed key no longer open, by design.

Columns sealed today: idempotency replay bodies
(`fleet_partner_idempotency_keys.response_body`), webhook signing secrets
(current and previous; legacy single-key ciphertext stays readable until the
backfill re-seals it) and restricted medical/safety notes
(`fleet_partner_workforce_restricted_notes.note_sealed`, which refuses writes
when no key is configured). Legacy plaintext rows stay readable and are
sealed by the backfill.

## Consequences

- A cloud KMS adapter only has to implement `Wrap`/`Unwrap`/`CurrentKeyID`;
  no stored value or caller changes when it is introduced.
- Until then the KEK is as strong as the deployment's secret handling; this
  is the same trust boundary every other Fleet secret already has.
- The remaining plaintext personal columns in
  `docs/section28-sensitive-column-inventory.json` (contact names, emails,
  phones, coordinates) are equality-searched, deduplicated or indexed by the
  features that own them; sealing them needs blind-index columns and
  repository changes in those features and is left to a follow-up.

## Update (X2, 2026-12-04): personal contact and location columns

The "remaining plaintext personal columns" consequence above is closed for
the columns that hold a natural person's contact details or precise
location. The single list is `internal/platform/sealedcolumns`:

- sealed in place (same column, text type, `fce1.` envelope with the column
  as AAD): corporate identity email/phone and their display copies, OTP
  challenge email/phone, staff invitation name/email/phone, organization
  user name, provider invitation email/phone, customer contact
  name/email/phone, authorized representative name/email/phone;
- sealed as one `latitude,longitude` value in a new `location_sealed`
  column, numeric columns NULL: tracking projections (live provider
  position) and proof records (where proof was captured).

Searching. Columns searched by equality get a deterministic keyed blind
index next to them (`email_bidx`, `phone_bidx`): HMAC-SHA256 under
`FIELD_BLIND_INDEX_KEY` (default: derived from the contact-hash secret)
over `fleet-bidx:v1:<kind>:<normalized value>`; email is trimmed and
lowered first, so the case-insensitive login lookup keeps working. The
uniqueness rules that sat on the plaintext (one live identity per email and
per phone, one pending staff invitation per email) are repeated as partial
unique indexes on the blind index. A search is `bidx = $index OR (bidx IS
NULL AND <legacy plaintext predicate>)`, so rows the backfill has not yet
reached are still found. Blind indexes reveal equality between rows to a
database reader (by design: that is what makes the search possible); they
are kind-separated and keyed, so they cannot be reversed or precomputed
without the key.

Backfill. A migration cannot reach the key service, so migration 000144
only adds columns and indexes. The service seals existing rows itself:
`StartFieldEncryptionBackfill` (once at start, then every
`FIELD_ENCRYPTION_BACKFILL_INTERVAL`, on by default, a no-op without a
field-encryption key) and the same code in `cmd/fieldcrypto-backfill`. Each
row is rewritten only if it still holds what was read, so concurrent
writers and replicas are safe, and the backfill also fills missing blind
indexes and reseals values under a retired key. Readers accept legacy
plaintext (`fieldcrypto.OpenText` returns a value that is not sealed as
is), so nothing depends on the backfill having finished. Proof records stay
append-only: their trigger now allows exactly the sealing rewrite and
nothing else.

Without a configured key (development) values are stored as before and the
blind index is still filled when a key for it exists; configuring the key
later lets the backfill seal everything.

Kept in plaintext, with the reason recorded in
`docs/section28-sensitive-column-inventory.json`: coordinates of places
(branches, operating locations, customer sites, planned order and route
stops), which spec 64.5 classifies as operational data, not a person's
location trace, and which routing needs in clear; the company's own
business email/phone/addresses in the organization profile; and contact
timestamps (`email_verified_at`, `phone_bound_at`). Privacy exports open
sealed values; privacy erasure also clears the staff invitation blind index.
