# Sourced only for the staging hauling app after database backup and startup
# of its dependencies. Never rename a database, Redis or a volume. Existing
# Compose-managed installs and new installations keep the regular deploy path.
hauling_adopt_if_needed() {
  [[ "${KARRYGO_DEPLOY_ENVIRONMENT:-}" = staging && "$SVC_KEY" = driver-hauling-service &&
     "$SVC_CONTAINER" = karrygo-hauling-service ]] || die "wrong hauling adoption target"
  local old project service policy running image_id revision previous new_id existing
  existing=$(docker container ls -a --filter 'name=^/karrygo-hauling-service$' --format '{{.ID}}')
  [ -n "$existing" ] || return 0
  old=$(docker inspect -f '{{.Id}}' "$SVC_CONTAINER")
  project=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' "$old")
  service=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.service"}}' "$old")
  if [ "$project" = karrygo-driver-hauling-service ] && [ "$service" = app ]; then
    return 0
  fi
  # The private network and an immutable first-party image must both match.
  # A name alone never authorizes taking over an arbitrary container.
  image_id=$(docker inspect -f '{{.Image}}' "$old")
  revision=$(docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$image_id")
  [[ "$revision" =~ ^[0-9a-f]{40}$ ]] || die "unidentified hauling revision"
  previous="ghcr.io/cosmicforgehealthnet/driver-hauling-service:$revision"
  [ "$(docker image inspect -f '{{.Id}}' "$previous")" = "$image_id" ] || die "unexpected hauling image"
  [ "$(docker inspect -f '{{if index .NetworkSettings.Networks "karrygo-net"}}yes{{end}}' "$old")" = yes ] || die "unexpected hauling network"
  running=$(docker inspect -f '{{.State.Running}}' "$old")
  [ "$running" = true ] || die "unmanaged hauling app is not running"
  policy=$(docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' "$old")
  case "$policy" in
    always|unless-stopped|no) ;;
    on-failure)
      local retries
      retries=$(docker inspect -f '{{.HostConfig.RestartPolicy.MaximumRetryCount}}' "$old")
      if [ "$retries" != 0 ]; then policy="on-failure:$retries"; fi ;;
    *) die "unknown hauling restart policy" ;;
  esac
  new_id=$(docker image inspect -f '{{.Id}}' "$NEW_IMAGE")
  [ "$(docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$new_id")" = "${NEW_IMAGE##*:}" ] || die "wrong hauling candidate revision"
  RELEASE_OVERRIDE="$NEW_RELEASE" svc_compose config --quiet
  # Keep the exact original stopped for recovery, including its settings.
  # The subshell keeps the rollback handler and captured IDs together.
  (
    moved=false
    restore_hauling() {
      local status=$? candidate
      trap - EXIT
      if $moved; then
        candidate=$(docker container ls -aq --no-trunc --filter 'name=^/karrygo-hauling-service$') || exit 1
        if [ -n "$candidate" ]; then
          [ "$(docker inspect -f '{{.Image}}' "$candidate")" = "$new_id" ] || exit 1
          [ "$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' "$candidate")" = karrygo-driver-hauling-service ] || exit 1
          [ "$(docker inspect -f '{{index .Config.Labels "com.docker.compose.service"}}' "$candidate")" = app ] || exit 1
          docker update --restart=no "$candidate" >/dev/null
          docker stop -t 30 "$candidate" >/dev/null
          docker rename "$candidate" "karrygo-hauling-failed-${candidate:0:12}"
        fi
        docker rename "$old" "$SVC_CONTAINER"
      fi
      docker update --restart="$policy" "$old" >/dev/null
      docker start "$old" >/dev/null
      wait_healthy "$old" 120 || exit 1
      warn "original hauling app restored"
      exit "$status"
    }
    trap restore_hauling EXIT
    docker update --restart=no "$old" >/dev/null
    docker stop -t 30 "$old" >/dev/null
    docker rename "$old" "karrygo-hauling-legacy-${old:0:12}"
    moved=true
    # Compose discovers a stopped failed candidate by label even after a rename.
    RELEASE_OVERRIDE="$NEW_RELEASE" svc_compose up -d --no-deps --force-recreate app
    [ "$(docker inspect -f '{{.Image}}' "$SVC_CONTAINER")" = "$new_id" ]
    wait_healthy "$SVC_CONTAINER" 120
    printf 'IMAGE=%s\n' "$previous" > "$SVC_RELEASE_PREV"
    mv "$NEW_RELEASE" "$SVC_RELEASE"
    trap - EXIT
    log "staging hauling app adopted and healthy, original retained stopped"
  )
  exit 0
}
