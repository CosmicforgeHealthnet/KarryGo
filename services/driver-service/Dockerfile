# driver-service: taxi, dispatch, hauling and the driver account in one
# process (services/driver-service/cmd). Build from the repository root:
#
#   docker build -f services/driver-service/Dockerfile -t driver-service .
#
# Differs from services/Dockerfile only in what it copies next to the program:
# the combined command finds each part's migrations and seeds in that part's
# folder (taxi/migrations, dispatch/migrations, ...), relative to its working
# directory, exactly as in the source tree. The three single-mode images keep
# building from services/Dockerfile (deploy/platform/bin/build-args.sh).
ARG GO_VERSION=1.26.12-alpine
FROM golang:${GO_VERSION} AS build

ARG BUILD_COMMIT_SHA=unknown
ARG BUILD_TIME=unknown
ARG BUILD_VERSION=unknown

WORKDIR /workspace
COPY shared/go ./shared/go
COPY services/driver-service ./services/driver-service

WORKDIR /workspace/services/driver-service
RUN go mod download
RUN CGO_ENABLED=0 go build -trimpath \
      -ldflags "-X cosmicforge/logistics/shared/go/serviceapp.commitSHA=${BUILD_COMMIT_SHA} \
                -X cosmicforge/logistics/shared/go/serviceapp.buildTime=${BUILD_TIME} \
                -X cosmicforge/logistics/shared/go/serviceapp.version=${BUILD_VERSION}" \
      -o /bin/cosmicforge-logistics-service ./cmd
# Every part's migrations and seeds, in the layout the program expects, with
# nothing else from the source tree (no .env files, no tests).
RUN set -eu; mkdir -p /release; \
    for part in taxi dispatch hauling driver platform; do \
      mkdir -p "/release/$part/migrations" "/release/$part/seeds"; \
      [ ! -d "$part/migrations" ] || cp -R "$part/migrations/." "/release/$part/migrations/"; \
      [ ! -d "$part/seeds" ] || cp -R "$part/seeds/." "/release/$part/seeds/"; \
    done; \
    find /release \( -name '._*' -o -name '*.go' \) -delete

FROM alpine:3.22
# Same runtime as services/Dockerfile: CA certificates for outbound HTTPS,
# wget for the health check, psql for migrate.sh, the OpenSSL floor, and the
# non-root user 100:101.
RUN apk add --no-cache ca-certificates wget postgresql16-client \
    && addgroup -S cosmicforge \
    && adduser -S cosmicforge -G cosmicforge \
    && [ "$(id -u cosmicforge):$(id -g cosmicforge)" = "100:101" ] \
    && apk upgrade --no-cache libssl3 libcrypto3 busybox busybox-binsh ssl_client \
    && for p in libssl3 libcrypto3; do \
         v="$(apk info -e -v "$p" | sed "s/^$p-//")"; \
         [ "$(apk version -t "$v" 3.5.9-r2)" != "<" ] || { echo "$p $v is below 3.5.9-r2"; exit 1; }; \
         echo "openssl-runtime $p $v"; \
       done

WORKDIR /srv/app
COPY --from=build /bin/cosmicforge-logistics-service /bin/cosmicforge-logistics-service
COPY --from=build /release/ ./
# Dispatch's migrations are applied by deploy/platform/bin/migrate.sh, which
# reads /srv/app/migrations by default; point it at dispatch's folder.
RUN ln -s dispatch/migrations /srv/app/migrations
COPY deploy/platform/bin/migrate.sh /srv/app/migrate.sh

USER cosmicforge
EXPOSE 8117
ENTRYPOINT ["/bin/cosmicforge-logistics-service"]
