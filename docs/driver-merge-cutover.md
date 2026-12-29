# Driver merge: staging cutover runbook

This replaces the three driver containers on staging with one:

| Before | After |
|---|---|
| `karrygo-taxi-service` (8102) | `karrygo-driver-service` (8117), still answering on 8102 |
| `karrygo-dispatch-delivery-service` (8103, published as 127.0.0.1:4103) | the same container, still answering on 8103 / 4103 |
| `karrygo-hauling-service` (8104) | the same container, still answering on 8104 |

It happens in two stages. Each can be stopped or rolled back on its own.

- **Stage A, one program.** driver-service takes over the three old container names
  (network aliases) and their ports (`DRIVER_LEGACY_LISTENERS`). Nothing that calls the
  drivers changes: the api-gateway, Fleet, Vendor, Wallet, Support and the old apps reach the
  same names and ports. Each mode keeps its own database and Redis containers, so rollback is
  "stop the new container, start the old ones". A new `karrygo-driver-db` holds the driver
  account (schema `driver`).
- **Stage B, one database.** The mode schemas move into `driver_service` and the shared tables
  move into schema `platform`. This stage is not ready to run yet; see the end of this page.

Every staging change on this page needs the owner's explicit approval at the time. An approval
does not carry over to the next step or the next day.

## What the merge into staging does by itself

Merging `feat/driver-merge` into `staging` starts the automatic staging deploy. It does **not**
start driver-service: that service has no row in `deploy/platform/services.tsv` yet, and
`deploy-service.sh` refuses it anyway. What it does deploy:

- **The three mode services**, rebuilt from their new folders in `services/driver-service`
  (`deploy/platform/bin/build-args.sh`). Taxi and hauling go through `deploy-service.sh`;
  Dispatch goes through `staging-special.sh`, and through the certified forward migration
  (`dispatch-forward-migrate.sh`) if its migration list changed.
- **payment-wallet-service** with migration `000027_driver_wallet`. The combined balance stays
  dormant until driver-service sends its first link event (step A8).
- **api-gateway**, because it gained the `/api/v1/driver` route. Resolve the standing hold on
  deploying the staging-tip gateway before merging. If it cannot be resolved, take the gateway
  change out of the merge. Stage A does not need it; only the new Karryam Driver app does.

After that run, all three old containers run the merge commit. Step A3 checks this.

## Stage A

### A1. Pause the automatic deploy

Between stopping the old containers (A5) and committing the register change (A7), the
automatic deploy would see the old containers missing and start them again next to
driver-service. That would give two Dispatch consumers and two owners of one network name.
Pause it first, and only when no run is in progress:

```bash
gh workflow disable deploy-staging-auto.yml
gh run list --workflow deploy-staging-auto.yml --limit 3   # nothing in progress
```

Also do not run the pairing workflow (`platform-staging-pairing.yml`) until A7 is done.

### A2. Prepare the settings (on the server, as the deploy account)

```bash
sudo -u deploy mkdir -p /opt/karrygo/driver-service
cd /opt/karrygo/driver-service
# driver.env from deploy/platform/env/driver.env.example; db.env from db.env.example
# with POSTGRES_DB=driver_service. Both mode 600, owned by the deploy account.
chmod 600 driver.env db.env
```

- `DRIVER_DATABASE_URL` uses the `POSTGRES_PASSWORD` from `db.env` and host `karrygo-driver-db`.
- Leave the `DRIVER_*_SECRET` lines as `GENERATE`. The settings hook writes real values once and
  never replaces them.
- Email sign-in codes: add `driver-service=<secret>` to notification-service
  `NOTIFICATION_SERVICE_SECRETS` and use the same secret for `DRIVER_NOTIFICATION_SECRET`.
  Then run `bin/apply-env.sh notification-service`.
- Leave `DRIVER_EVENTS_URL` and `DRIVER_EVENTS_SECRET` unset until A8.

Generate the driver secrets and `modes.env`. This runs the same hook the automatic deploy will
run after A7:

```bash
bash /opt/karrygo/platform/settings/driver-service.sh
```

`modes.env` is rebuilt from `taxi.env`, `dispatch.env` and `hauling.env` every time. Keep
changing a mode's settings in its old file, never in `modes.env`. `bin/apply-env.sh
driver-taxi-service` (and the pairing workflow) keep working after the cutover: they rebuild
`modes.env` and recreate driver-service.

### A3. Build the image and run the preflight

Run the **Build driver-service image (no deploy)** workflow on `staging`. It builds
`ghcr.io/cosmicforgehealthnet/driver-service:<commit>`, pushes it and never touches the server.
Then, on the server:

```bash
image=ghcr.io/cosmicforgehealthnet/driver-service:<commit>
docker pull "$image"
bash /opt/karrygo/platform/bin/driver-cutover-preflight.sh "$image"
```

The preflight only reads. It stops at the first problem. It checks:

- The settings files are private.
- The mode databases are running.
- Dispatch's 070 relay fence is intact.
- **Dispatch's ledger already holds every migration in the image.** driver-service never
  migrates Dispatch. If a file is pending, bring Dispatch forward through its certified path
  first.
- `modes.env` can be generated: the three files agree on every key that is not mode-prefixed.
- The three old containers run the same commit as the image.

Do not continue unless it ends with `PREFLIGHT ok all checks passed`.

### A4. Back up

```bash
stamp=$(date -u +%Y%m%dT%H%M%SZ); dir=/opt/karrygo/backups/driver-merge/$stamp
mkdir -p "$dir" && chmod 700 "$dir"
for db in karrygo-taxi-db karrygo-dispatch-delivery-db karrygo-hauling-db; do
  docker exec "$db" sh -c 'pg_dumpall -U "$POSTGRES_USER"' > "$dir/$db.sql"
done
docker run --rm -v karrygo-dispatch-uploads:/data:ro -v "$dir":/out alpine \
  tar -C /data -czf /out/dispatch-uploads.tgz .
ls -l "$dir"   # every file is non-empty
```

### A5. Stop the old program containers (start of the maintenance window)

Stop only the three program containers. Their databases and Redis keep running, and
driver-service uses them as they are.

```bash
for c in karrygo-taxi-service karrygo-dispatch-delivery-service karrygo-hauling-service; do
  docker update --restart=no "$c"
  docker stop -t 60 "$c"      # lets requests in flight finish
done
```

Nothing has to drain. Outbox rows, Dispatch's queued jobs in Redis and open broadcasts stay
where they are, and driver-service picks them up from the same databases and Redis.

### A6. Start driver-service

```bash
cd /opt/karrygo/platform
printf 'IMAGE=%s\n' "$image" > /opt/karrygo/driver-service/release.env
chmod 600 /opt/karrygo/driver-service/release.env
docker compose --project-directory compose -f compose/driver-service.yml \
  --env-file /opt/karrygo/driver-service/release.env up -d
```

Check that it is healthy and serves every mode on every port:

```bash
docker inspect -f '{{.State.Health.Status}}' karrygo-driver-service      # healthy
for p in 8117 8102 4103 8104; do curl -fsS "http://127.0.0.1:$p/ready"; echo; done
curl -fsS http://127.0.0.1:8102/api/v1/taxi/meta
curl -fsS http://127.0.0.1:8104/api/v1/hauling/meta
curl -fsS http://127.0.0.1:8117/api/v1/driver/meta
docker logs --tail 100 karrygo-driver-service      # no restart loop, no migration error
```

Then run the smoke tests:

- Each existing app signs in and goes online (taxi, bike, truck).
- One test booking per mode reaches the driver.
- An approval with `bin/approve-driver.sh taxi <phone>` still works. It finds the new container
  by itself.

If anything fails, roll back (below) before going further.

### A7. Make it permanent: the register change

Commit to `staging` in `deploy/platform/services.tsv`:

- Remove the three rows `driver-taxi-service`, `driver-dispatch-delivery-service` and
  `driver-hauling-service`.
- Add this row:

  ```
  driver-service | services/driver-service/Dockerfile | driver-service | karrygo-driver-service | 8117 | driver.env | builtin | -
  ```

Then switch the automatic deploy back on:

```bash
gh workflow enable deploy-staging-auto.yml
```

From now on, a code change under `services/driver-service` selects driver-service. That run
**stops with a refusal** in `deploy-service.sh`, on purpose: driver-service carries Dispatch,
and there is no reviewed routine update path for it yet. Until there is, update it by repeating
A3 (new image), then A6 with the new image. See the follow-ups below.

### A8. Switch on the combined wallet

Once payment-wallet with migration 000027 is live (the merge run did this):

1. In `wallet.env`, set `PAYMENT_WALLET_DRIVER_EVENTS_SECRET`, and add
   `driver=<DRIVER_ACCESS_TOKEN_SECRET>` to `PAYMENT_WALLET_PROVIDER_ACCESS_TOKEN_SECRETS`.
2. Run `bin/apply-env.sh payment-wallet-service`.
3. In `driver.env`, set `DRIVER_EVENTS_URL=http://karrygo-payment-wallet-service:8105` and
   `DRIVER_EVENTS_SECRET` to the same secret.
4. Recreate driver-service (A6 with the same image).

The link backfill (`DRIVER_LINK_BACKFILL=true`) announces every linked driver, and the wallet
moves each driver's mode balances into one. Check a driver who has more than one mode: the sum
of their old balances must equal their new balance.

### Rollback (any time in Stage A)

The databases are the ones the old containers used. Rollback restores no data unless a
migration went wrong:

```bash
docker update --restart=no karrygo-driver-service && docker stop karrygo-driver-service
for c in karrygo-taxi-service karrygo-dispatch-delivery-service karrygo-hauling-service; do
  docker update --restart=unless-stopped "$c" && docker start "$c"
done
```

- **If A7 was already committed,** revert that commit before re-enabling the automatic deploy.
- **The new `karrygo-driver-db` can stay.** The old services never read it.
- **If driver accounts were already linked and wallet balances combined (A8),** the wallet keeps
  them combined. The old apps still read the right balance, because the wallet resolves the old
  `taxi:` / `dispatch:` / `hauling:` addresses to the combined one.

## Known gaps after Stage A (follow-ups, not blockers)

- **Admin HQ.** `admin-hq-staging.py` writes one override per owner container. driver-service
  holds three owners (taxi, dispatch, hauling), so their admin channels run at the code default,
  which is off. The admin back office cannot reach driver records until the helper can compose
  a multi-owner override. The settings hook deliberately does not call it.
- **Routine updates.** There is no reviewed automatic path for driver-service yet. It needs a
  `staging-special.sh` case like Dispatch's post-fence case: same consumer check, ledger
  compare, backup and image-verified start, with the old image restored on failure.
- **Public `/api/v1/driver`.** The new route goes through the api-gateway. It needs the gateway
  change deployed and `GATEWAY_UPSTREAM_DRIVER_URL=http://karrygo-driver-service:8117` in the
  gateway's settings. Until then those paths answer 404. Only the new app uses them.
- **Phone sign-in codes** for the driver account have no SMS channel on the platform. Email
  works through notification-service. The old per-mode sign-ins are unchanged.
- **The Karryam Driver app (`apps/driver`)** needs, on staging:
  - the public `/api/v1/driver` route above;
  - the combined wallet (A8), for the balance on its mode picker;
  - a build pointed at staging with `DRIVER_API_BASE_URL` and `PAYMENT_WALLET_API_BASE_URL`, plus each mode's own keys.

  Each mode inside it registers its push token with its existing mode identity, so
  notification-service needs no new trust. Until the gateway route is live, the old apps remain
  the way in. They keep working against driver-service unchanged.

## Stage B (one database), not ready to run

Stage B moves `taxi_service`, `dispatch_delivery_service` and `hauling_service` into the
`driver_service` database, one schema each (`scripts/driver-merge/move-into-schemas.sh`, the
procedure tested locally in Phase 2). It then sets `DRIVER_PLATFORM_MIGRATION=true`, so the
shared outboxes move into schema `platform`.

On staging it also needs these, none of which exist yet:

- One Redis plan for the merged container (or keep the three).
- A certified way to run Dispatch's migrations against `dispatch.` inside the merged database,
  because `dispatch-forward-migrate.sh` assumes Dispatch's own database container.
- The old databases kept read-only for 14 days as the rollback source.

Write and review that procedure before Stage B is scheduled.
