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
