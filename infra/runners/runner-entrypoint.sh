#!/usr/bin/env bash
# Entrypoint of workpulse-runner: wait for the slot's dind, register as an ephemeral runner,
# take exactly one job, exit. wp-agent then recycles the runner + dind pair.
#
# Env (set by wp-agent): RUNNER_URL, RUNNER_NAME, RUNNER_LABELS, RUNNER_TOKEN (secret).
# Set WP_SMOKE_TEST=1 to skip registration and just prove the Docker wiring (see README).
set -euo pipefail

log() { echo "[runner-entrypoint] $*"; }

# Volumes are created empty by Docker; make sure the runner user owns its writable ones.
sudo chown runner:runner /home/runner/_work /opt/hostedtoolcache 2>/dev/null || true

# Wait for the dind daemon behind /var/run/docker.sock (a symlink into the /dind-sock volume).
ready=
for _ in $(seq 1 90); do
  if [ -S /dind-sock/docker.sock ] && docker version >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 1
done
if [ -z "$ready" ]; then
  log "dind is not reachable via /var/run/docker.sock after 90s"
  exit 3
fi
log "dind is up: $(docker version --format 'server {{.Server.Version}}')"

if [ "${WP_SMOKE_TEST:-}" = 1 ]; then
  log "smoke test: running hello-world via dind"
  log "user: $(id)"
  docker run --rm hello-world
  log "_ping over /var/run/docker.sock: $(curl -fsS --unix-socket /var/run/docker.sock http://localhost/_ping)"
  log "TLS tcp: $(DOCKER_HOST="tcp://$WP_DIND_HOST:2376" DOCKER_TLS_VERIFY=1 DOCKER_CERT_PATH=/certs/client \
    docker version --format 'server {{.Server.Version}}')"
  sudo -n true && log "passwordless sudo: ok"
  echo "from the runner" > /home/runner/_work/smoke.txt
  log "work dir seen by a dind container: $(docker run --rm -v /home/runner/_work:/w busybox:1.36 cat /w/smoke.txt)"
  log "smoke test passed"
  exit 0
fi

: "${RUNNER_URL:?RUNNER_URL is required}"
: "${RUNNER_NAME:?RUNNER_NAME is required}"
: "${RUNNER_LABELS:?RUNNER_LABELS is required}"
if [ -z "${RUNNER_TOKEN:-}" ]; then
  log "RUNNER_TOKEN is missing"
  exit 2
fi
token="$RUNNER_TOKEN"
unset RUNNER_TOKEN

log "registering $RUNNER_NAME at $RUNNER_URL with labels $RUNNER_LABELS"
./config.sh --unattended --ephemeral --replace --disableupdate \
  --url "$RUNNER_URL" \
  --token "$token" \
  --name "$RUNNER_NAME" \
  --labels "$RUNNER_LABELS" \
  --work /home/runner/_work
unset token

exec ./run.sh
