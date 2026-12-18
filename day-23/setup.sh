#!/usr/bin/env bash
# Day 23: start the stack, or tear it down.
#
#   ./setup.sh          create the database password if missing, check the port, build, start,
#                       wait until every service is healthy
#   ./setup.sh down     stop and remove containers, networks and volumes
#
# A second, independent copy: COMPOSE_PROJECT_NAME=other FRONTEND_PORT=8081 ./setup.sh
set -euo pipefail
cd "$(dirname "$0")"

export COMPOSE_PROJECT_NAME="${COMPOSE_PROJECT_NAME:-day23}"
export FRONTEND_PORT="${FRONTEND_PORT:-8080}"

if [ "${1:-}" = down ]; then
  docker compose down --volumes --remove-orphans
  exit 0
fi

# The password lives outside the compose file and outside git. Mode 0644 inside a 0700
# directory: the containers run as other users than you and read it through a bind mount.
mkdir -p .state
chmod 700 .state
if [ ! -s .state/db_password ]; then
  umask 022
  head -c 32 /dev/urandom | base64 | tr -d '/+=\n' > .state/db_password
  echo "created .state/db_password"
fi

# Fail early, with a clear message, if the frontend's port is taken. Docker would fail too, but
# only after building and starting the database, and with a message about the proxy.
port_in_use() {
  if command -v lsof >/dev/null 2>&1; then
    lsof -nP -iTCP:"$1" -sTCP:LISTEN >/dev/null 2>&1
  else
    [ -n "$(ss -Htln "sport = :$1")" ]
  fi
}
running_here=$(docker compose ps -q frontend 2>/dev/null || true)
if [ -z "$running_here" ] && port_in_use "$FRONTEND_PORT"; then
  echo "port $FRONTEND_PORT is in use:" >&2
  (lsof -nP -iTCP:"$FRONTEND_PORT" -sTCP:LISTEN 2>/dev/null || ss -tlnp "sport = :$FRONTEND_PORT" 2>/dev/null) | sed 's/^/  /' >&2
  echo "pick another one: FRONTEND_PORT=8081 $0" >&2
  exit 1
fi

docker compose up -d --build --wait --wait-timeout 120
docker compose ps --format 'table {{.Service}}\t{{.Status}}\t{{.Ports}}'
echo "open http://127.0.0.1:$FRONTEND_PORT"
