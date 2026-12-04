# X7 report: OpenAPI for every enabled route (spec 71.3.1)

Branch `fleet-close-x7`. No migrations, no config, no events, no product code changed.

## Gap

Spec 71.3.1: "Every enabled route appears in OpenAPI with request/response/error examples and
permission." Of the routes in `internal/platform/riskregistry/registry.go`, 185 appeared in no
OpenAPI document (service `docs/openapi/*.json` or repo-root `docs/openapi/*.json`). Checking the
existing documents also showed that none of their roughly 700 operations carries an error
example, and about 17% carry no `x-permission`.

## What was built

1. **`internal/routecatalogue`** (new, test/docs support; not linked into the binary). It holds
   the one live-route enumeration, which `section28contract` used to keep inline:
   - `Manifested()` calls every feature manifest, as before, and reads each entry by reflection,
     so permission, operationId, auth class, feature flag, Idempotency-Key and expected-version
     flags travel with the route. CRM customer-token routes record `Mounted`
     (`/fleet-partner/public/v1/...`), the path they are actually served at.
   - `Manifestless()` is the hand-maintained list of directly registered routes, moved from
     `section28contract`. Each entry now names the package and the handler (`Type.method` where
     the name is ambiguous) that serves it.
   - `StaticPlatform()` is the `internal/app` routes. `PendingObjectDeclaration()` is described
     under Findings.
   - `section28contract/route_coverage_test.go` now adapts this list (about 420 lines removed).
     Its behaviour is unchanged: manifestless routes still carry an empty permission there,
     because objectauth resolves those itself.

2. **`docs/openapi/generate_core.go`** (`//go:build ignore`; run
   `go run ./docs/openapi/generate_core.go` from the service directory). Every per-route value
   comes from the registries or the code:
   - The route set is `riskregistry.All()`, which section28contract ties to the mounted
     manifests. Where several live routes share one registry key, each gets its own operation at
     the path it is served at.
   - Manifest routes take their permission and header flags from the manifest.
   - Directly registered routes are analysed with go/ast. From the handler, the generator reads
     the permission literal or constant passed to the authorize/gate/tenantWith call, the request
     DTO (the struct whose address goes to a bind/decode call, with json tags walked into a JSON
     schema, nested and cross-package types included), `respond.Created`/`List`,
     Idempotency-Key handling (required when an empty key is refused, otherwise accepted), and
     If-Match handling (`ParseIfMatch` = required, `ExpectedVersion` = If-Match or body version,
     conditional read = optional). It follows calls only into package functions and methods on
     the same receiver, so a name collision cannot leak another handler's facts.
   - When neither source gives a permission, objectauth's declaration is used. A route that is
     not a corporate route gets the objectauth-style sentinel for its class (HMAC caller
     allowlist, provider self-service resolution, public pre-session, public health, metrics
     token, customer token). The generator refuses to write anything if a corporate route still
     has no permission, or if a handler name is ambiguous.
   - Step-up comes from `internal/platform/stepup`, risk class from riskregistry, and error codes
     are checked against `errorcodes.Section63` (code and status) at generation time.
   - Every operation has `x-permission` (also stated in the description), `x-permission-source`,
     `x-auth-class`, `x-risk-class`, `x-idempotency-required`, `x-if-match`, and
     `x-step-up-action-class` and `x-feature-flag` where they apply. It has path and header
     parameters (HMAC headers, Idempotency-Key, If-Match, X-Step-Up-Reference, branchId,
     limit/cursor for lists), a request body with a generated example, a success example in the
     real Fleet envelope, and Section 63 error examples: 401/403/404/422/429/500 on every
     route, 409 on commands, `mfa_required` for step-up, and `idempotency_key_required`,
     `idempotency_conflict` and `version_conflict` where those headers apply.

   It writes:
   - `docs/openapi/fleet-core-tenant.openapi.json`: 158 operations, every corporate route no
     other document describes (organization settings, closure and activation, branches,
     departments, teams, cost centres, locations, roles, permissions, staff and invitations,
     sessions, approvals, policies and delegations, eligibility, providers and sub-wallets,
     wallet, marketplace offers, assignments, trips, requests and metrics, finance operations,
     projections, reconciliation, settlements, refunds and reversals, safety references,
     retention runs, meta).
   - `docs/openapi/fleet-core-internal.openapi.json`: 27 operations, the internal
     provider-facing and ingest routes plus `/metrics`.
   - `docs/openapi/fleet-route-catalogue.openapi.json`: all 932 served routes once (930 registry
     keys, plus the two CRM customer-token routes that share a key with staff routes), each with
     the metadata above. `x-detailed-contract` names the document(s) that carry its full
     schemas.

   Output is deterministic: two runs give byte-identical files.

3. **`internal/masterreleasecontract/openapi_coverage_test.go`**. It loads every OpenAPI document
   in both locations and has three tests:
   - `TestOpenAPIDocumentsCoverEveryRegisteredRoute`: every registry route, at its served path,
     must appear in at least one detailed document (anything except the catalogue) and in the
     catalogue, with a permission (waived only for the public health and public pre-session
     classes, which still carry a sentinel) and at least one error example.
   - `TestGeneratedOpenAPIOperationsAreComplete`: every operation in the three generated
     documents must have an operationId (unique per document), a route class, a permission
     stated in the description, the error examples listed above, a success example, and a
     request example on every command. Its `x-risk-class`, `x-permission` (against the live
     manifest) and `x-step-up-action-class` must equal the live registries, so a stale document
     fails instead of misleading. Documenting a route that is not registered fails as stale.
   - `TestRouteCatalogueNamesRealDetailedContracts`: every `x-detailed-contract` must name a
     document that really describes the route.

   **Proof that it fails:** removing `PATCH /fleet-partner/v1/teams/{teamId}` from the tenant
     document failed two tests, one naming the route as undocumented and one naming the stale
     catalogue reference. Removing `GET /fleet-partner/v1/staff` from the catalogue failed it as
     missing from the catalogue. Blanking one `x-permission` and stripping one operation's error
     responses each failed with the route named. All files were restored and the tests passed.

4. `docs/release1-master-spec-acceptance.json` 71.3.1: the check text now quotes the spec, and
   the evidence cites the generator, the three documents, the new test, the route catalogue and
   section28contract.

## Deviations from the brief, with reasons

- **The catalogue was not in the brief.** The brief asked the test to fail when *any* documented
  operation lacks a permission or an error example. Every existing document would fail that
  (0 error examples), and the brief also forbids changing their content. Most of them have no
  generator, so regenerating is not possible either. The catalogue gives every route a
  documented operation with permission and error examples. The test enforces the
  per-operation rules on the generated documents and coverage on all of them. Adding error
  examples to the per-section documents themselves would need their own generators (14, 21-24,
  28/56 have one; 15-20, 25-30, 55 and onboarding do not). That is a possible follow-up, not
  needed for 71.3.1.
- **Success envelope.** The brief said `{success,data}`. Fleet's `respond` package writes
  `{data, meta:{requestId, nextCursor}}`, which is also what the existing Fleet documents show,
  so that is what is documented.
- **No 412.** The brief asked for 412 on If-Match routes. Fleet never returns 412: a stale
  version is 409 `version_conflict` (`respond.errorBody`), and spec 59.10 and 63 require exactly
  that. A missing If-Match is a 400. The documents and the test use 409 `version_conflict`.
- **Request schemas** exist for every directly registered command whose handler binds a DTO
  (about 60 operations). Manifest-backed routes and commands with no DTO get a documented
  generic `Command` object with an example. For manifest-backed routes, the full field schema is
  in the detailed contract that `x-detailed-contract` names.

## Findings for the coordinator (not fixed: product code)

1. **`DELETE /fleet-partner/v1/organizations/:organizationId/documents/:documentId` is live but
   has no objectauth declaration.** The old hand-maintained list in section28contract omitted
   it, which hid the gap. Adding it to `Manifestless()` makes
   `TestObjectAuthorizationRegistry_CoversEveryMountedObjectRoute` fail, correctly. The fix is
   one `objectauth.manifestlessPermissions` entry (`organization.update`, read from
   `removeDocument`). That is a product registry change, so it was not made here. The route sits
   in `routecatalogue.PendingObjectDeclaration()` so it is still documented. Once objectauth
   declares it, move it into `Manifestless()`.
2. **CRM customer-token routes are mis-keyed in riskregistry and section28contract.** They are
   keyed as `/fleet-partner/v1/quotations/:quotationId/{view,accept,reject}`, but `internal/app`
   mounts them under `/fleet-partner/public/v1`. The section28contract comment claiming the
   corporate prefix is wrong. `accept` and `reject` therefore share a key with the staff routes
   of the same name. `view`'s key matches no served path, so a rate-limit lookup by `FullPath()`
   for the real public routes finds no entry. The documents and test use the served path
   (`routecatalogue.Route.Mounted`). Correcting the registry keys is product code.
3. Two hand-list omissions were found and fixed in `routecatalogue.Manifestless()`:
   `GET /identity/profile` and `POST /internal/fleet-partner/v1/platform-events`. Both were
   already registered in riskregistry.
4. Section 17/18 documents declare the server `/api/v1/corporate/fleet`, which is not a Fleet
   route prefix. The generator and the test read it as the corporate prefix.

## Verification

- `go build ./...`, `go vet ./...`: clean. `gofmt -l` is clean on every touched Go file.
- `go run ./cmd/test-migrate` against `fleet_test_x7`, then the full
  `go test -p 1 -count=1 ./...`: see the result line below.

## Shared files touched (merge notes)

- `services/fleet-partner-service/internal/section28contract/route_coverage_test.go`: the
  enumeration was replaced by a routecatalogue adapter. Any stream that adds a manifest or a
  manifestless route must now add it in `internal/routecatalogue/manifested.go` or
  `manifestless.go` instead of this file.
- `services/fleet-partner-service/docs/release1-master-spec-acceptance.json` (71.3.1 line only).
- After merging streams that add or rename routes, run `go run ./docs/openapi/generate_core.go`.
  The coverage test fails until you do.
