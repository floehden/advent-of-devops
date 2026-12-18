#!/usr/bin/env bash
# Breaks the stack on purpose, to prove that verify.sh notices. Each mutation is a
# compose.override.yaml, which Docker Compose merges into compose.yaml by itself.
#
#   ./mutate.sh db-on-app       the database also joins the app network (the frontend's)
#   ./mutate.sh data-external   the data network gets internet access (internal: false)
#   ./mutate.sh publish-db      the database publishes 5432 on the host
#   ./mutate.sh page-upstream   the page's nginx upstream: resolved once at startup
#   ./mutate.sh container-name  the backend gets a fixed container_name, as on the page
#   ./mutate.sh restore         back to compose.yaml alone
#
# Each one restarts the stack (volumes are kept), since Compose won't change an existing
# network's settings in place.
set -euo pipefail
cd "$(dirname "$0")"
export COMPOSE_PROJECT_NAME="${COMPOSE_PROJECT_NAME:-day23}"

restart() {
  docker compose down --remove-orphans >/dev/null 2>&1 || true
  ./setup.sh >/dev/null 2>&1 || echo "(the stack doesn't come up healthy with this mutation)"
}

case "${1:-}" in
  db-on-app)
    cat >compose.override.yaml <<'EOF'
# mutation db-on-app: the database also on the app network
services:
  db:
    networks: [data, app]
EOF
    ;;
  data-external)
    cat >compose.override.yaml <<'EOF'
# mutation data-external: the data network with internet access
networks:
  data:
    internal: false
EOF
    ;;
  publish-db)
    cat >compose.override.yaml <<'EOF'
# mutation publish-db: the database published on the host
services:
  db:
    ports: ["127.0.0.1:15432:5432"]
EOF
    ;;
  page-upstream)
    # frontend/nginx.conf with the page's upstream: no resolver, no "resolve", so nginx looks
    # "backend" up once at startup.
    mkdir -p .state
    sed -e '/^ *resolver /d' -e 's/server backend:3000 resolve max_fails=0;/server backend:3000;/' \
      -e '/zone backend 64k;/d' frontend/nginx.conf >.state/nginx-page-upstream.conf
    cat >compose.override.yaml <<'EOF'
# mutation page-upstream: nginx resolves the backend once, at startup
services:
  frontend:
    volumes:
      - ./.state/nginx-page-upstream.conf:/etc/nginx/nginx.conf:ro
EOF
    ;;
  container-name)
    cat >compose.override.yaml <<'EOF'
# mutation container-name: a fixed name for the backend container
services:
  backend:
    container_name: backend-api
EOF
    ;;
  restore)
    rm -f compose.override.yaml .state/nginx-page-upstream.conf
    ;;
  *)
    sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
    exit 2
    ;;
esac
restart
echo "${1}: applied"
