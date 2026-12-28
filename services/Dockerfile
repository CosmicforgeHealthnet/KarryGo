ARG GO_VERSION=1.26.12-alpine
FROM golang:${GO_VERSION} AS build

ARG SERVICE_DIR
# A service that lives inside a larger Go module (the driver modes, in
# services/driver-service) names that module's folder, the folder holding its
# own migrations and seeds, and its command. Every other service leaves these
# alone and builds exactly as before.
ARG SERVICE_MODULE=${SERVICE_DIR}
ARG SERVICE_HOME=.
ARG SERVICE_CMD=./cmd
# Stamped by the deployment pipeline. They are build ARGs rather than anything
# committed: a commit written into the tree describes the commit someone typed,
# not the commit that was built, and OPS-002 is precisely about asking a running
# service which commit it actually is.
ARG BUILD_COMMIT_SHA=unknown
ARG BUILD_TIME=unknown
ARG BUILD_VERSION=unknown

WORKDIR /workspace

COPY shared/go ./shared/go
COPY services/${SERVICE_MODULE} ./services/${SERVICE_MODULE}

WORKDIR /workspace/services/${SERVICE_MODULE}
RUN go mod download
RUN CGO_ENABLED=0 go build -trimpath \
      -ldflags "-X cosmicforge/logistics/shared/go/serviceapp.commitSHA=${BUILD_COMMIT_SHA} \
                -X cosmicforge/logistics/shared/go/serviceapp.buildTime=${BUILD_TIME} \
                -X cosmicforge/logistics/shared/go/serviceapp.version=${BUILD_VERSION}" \
      -o /bin/cosmicforge-logistics-service ${SERVICE_CMD}
# Not every service has migrations or seeds. Creating the folders here means
# the COPY lines below never fail on a service that has none.
RUN mkdir -p ${SERVICE_HOME}/migrations ${SERVICE_HOME}/seeds

FROM alpine:3.22
# Build ARGs do not cross stages; the COPY lines below need them again.
ARG SERVICE_DIR
ARG SERVICE_MODULE=${SERVICE_DIR}
ARG SERVICE_HOME=.
# ca-certificates: outbound HTTPS (Paystack, Firebase, Google) fails without it.
# wget: the container health check calls /ready with it.
# postgresql16-client: deploy/platform/bin/migrate.sh applies migrations with psql
#   for the services that have no migration runner of their own.
# The alpine:3.22 base still ships OpenSSL 3.5.9-r0; CVE-2026-124709 is fixed
# in 3.5.9-r2 (Alpine 3.22 main). Upgrade the two runtime libraries and fail
# the build if they are still below the fixed release, printing the installed
# versions as evidence.
# The runtime user is created before the BusyBox upgrade, which claims gid
# 101; the admin and analytics compose files pin user "100:101".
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

# Services read migrations/ and seeds/ relative to their working directory, so
# both live next to each other here and the process starts in this folder.
WORKDIR /srv/app
COPY --from=build /bin/cosmicforge-logistics-service /bin/cosmicforge-logistics-service
COPY --from=build /workspace/services/${SERVICE_MODULE}/${SERVICE_HOME}/migrations ./migrations
COPY --from=build /workspace/services/${SERVICE_MODULE}/${SERVICE_HOME}/seeds ./seeds
COPY deploy/platform/bin/migrate.sh /srv/app/migrate.sh

USER cosmicforge
EXPOSE 8080
ENTRYPOINT ["/bin/cosmicforge-logistics-service"]
