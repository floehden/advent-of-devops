#!/usr/bin/env bash
# Runs the page's own files (page/, unchanged) with the scaffolding in page-app/, and checks what
# they do. About 3 minutes. Needs ports 80 and 8080 free, so stop this day's stack first
# (./setup.sh down).
#
#   broken      docker-compose.broken.yml: the names the backend asks for don't exist
#   fixed       docker-compose.yml + nginx.conf: without DB_PASSWORD, with it, the test script,
#               the checklist, scaling and a second copy
#   networks    networks.sh, the debug container, static-ip.yml
#   isolated    isolated-services.yml
set -uo pipefail
cd "$(dirname "$0")" || exit 1
NETSHOOT=nicolaka/netshoot:v0.17@sha256:7c6d613e96cbd29bc74f2d1d35035eeb2ec5e7b1cfbbc3277bd697bc3db7b40a

if [ -t 1 ]; then G=$'\e[32m' R=$'\e[31m' Y=$'\e[33m' N=$'\e[0m'; else G='' R='' Y='' N=''; fi
pass=0 fail=0
ok() { echo "${G}PASS${N} $*"; pass=$((pass + 1)); }
bad() { echo "${R}FAIL${N} $*"; fail=$((fail + 1)); }
info() { echo "${Y}....${N} $*"; }
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
fails() { ! "$@"; }
has() { grep -q -- "$1" <<<"$2"; }

for port in 80 8080; do
  if [ -n "$(lsof -nP -iTCP:"$port" -sTCP:LISTEN 2>/dev/null || ss -Htln "sport = :$port" 2>/dev/null)" ]; then
    echo "port $port is in use; the page's files publish it. Stop this day's stack: ./setup.sh down" >&2
    exit 1
  fi
done

WORK=$(mktemp -d)
cleanup() {
  local pf
  for pf in day23-page:docker-compose.yml day23-page2:docker-compose.yml \
    day23-page-broken:docker-compose.broken.yml day23-page-static:static-ip.yml \
    day23-page-isolated:isolated-services.yml; do
    (cd "$WORK" && docker compose -p "${pf%%:*}" -f "${pf#*:}" down --volumes --remove-orphans >/dev/null 2>&1)
  done
  docker network rm frontend-net backend-net database-net >/dev/null 2>&1
  docker rmi myapp >/dev/null 2>&1
  rm -rf "$WORK"
}
trap cleanup EXIT

cp page/* "$WORK"/
cp -R page-app/backend page-app/frontend page-app/init-db.sql "$WORK"/
cp app/requirements.txt "$WORK"/backend/
mkdir -p "$WORK/api" && cp "$WORK"/backend/* "$WORK/api/"     # isolated-services.yml builds ./api
cd "$WORK" || exit 1
info "working in $WORK"

state() { docker inspect -f '{{.State.Status}}' "$1" 2>/dev/null; }
wait_state() {  # wait_state CONTAINER STATE SECONDS
  local t0=$SECONDS
  while [ $((SECONDS - t0)) -lt "$3" ]; do [ "$(state "$1")" = "$2" ] && return 0; sleep 1; done
  return 1
}
wait_healthy() {
  local t0=$SECONDS
  while [ $((SECONDS - t0)) -lt "$2" ]; do
    [ "$(docker inspect -f '{{.State.Health.Status}}' "$1" 2>/dev/null)" = healthy ] && return 0
    sleep 1
  done
  return 1
}

# --- broken -----------------------------------------------------------------------------------
B=(docker compose -p day23-page-broken -f docker-compose.broken.yml)
out=$("${B[@]}" up -d --build 2>&1); rc=$?
info "broken: up -d exits $rc"
bcid=$("${B[@]}" ps -q backend)
check "broken: the backend can't resolve db (the service is called database)" fails docker exec "$bcid" getent hosts db
check "broken: the backend can't resolve cache (the service is called redis)" fails docker exec "$bcid" getent hosts cache
check "broken: ... but resolves database and redis" docker exec "$bcid" sh -c 'getent hosts database && getent hosts redis'
sleep 3
health=$(docker exec "$bcid" curl -s -m 10 http://localhost:3000/api/health)
info "broken: backend /api/health: $health"
check "broken: the backend reports both connections failing" has '"status": "unhealthy"' "$health"
wlog=$("${B[@]}" logs worker 2>&1)
check "broken: the worker can't reach db either" has "db error" "$wlog"
# shellcheck disable=SC2016  # a Go template, not a shell expansion
check "broken: everything is on the default network" test "$("${B[@]}" ps -q | xargs docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' | sort -u | tr -d ' ')" = "day23-page-broken_default"
"${B[@]}" down --volumes >/dev/null 2>&1

# --- fixed, without DB_PASSWORD ---------------------------------------------------------------
# No -p: the page's test-network.sh runs plain "docker compose", so the project name has to
# come from the environment for both to mean the same stack.
export COMPOSE_PROJECT_NAME=day23-page
F=(docker compose)
unset DB_PASSWORD
out=$("${F[@]}" up -d --build 2>&1); rc=$?
check "fixed: Compose warns that DB_PASSWORD isn't set" grep -qE 'DB_PASSWORD.{0,3} variable is not set' <<<"$out"
check "fixed: without DB_PASSWORD, up -d fails" test "$rc" -ne 0
dblog=$(docker logs database 2>&1)
check "fixed: ... because Postgres refuses to start without a password" has "superuser password is not specified" "$dblog"
"${F[@]}" down --volumes >/dev/null 2>&1

# --- fixed, with DB_PASSWORD ------------------------------------------------------------------
export DB_PASSWORD=page-test-password
out=$("${F[@]}" up -d --build 2>&1); rc=$?
info "fixed: up -d exits $rc"
wait_state frontend exited 20 >/dev/null
check "fixed: nginx exits at startup: backend-api doesn't exist yet" \
  has 'host not found in upstream "backend-api:3000"' "$(docker logs frontend 2>&1)"
check "fixed: ... and stays down (no restart policy)" test "$(state frontend)" = exited
check "fixed: backend gets healthy" wait_healthy backend-api 60
health=$(docker exec backend-api curl -s -m 10 http://localhost:3000/api/health)
info "fixed: backend /api/health: $health"
check "fixed: the backend can't log in: DATABASE_URL has no user or password" \
  has '"db": "error: OperationalError' "$health"
check "fixed: Redis works (cache, no password)" has '"cache": "ok"' "$health"

# The page's test script, unchanged. It starts the stack again (a no-op now) and checks.
tout=$(bash ./test-network.sh 2>&1); trc=$?
info "test-network.sh exits $trc; its ❌ lines:"
grep '❌' <<<"$tout" | sed 's/^/       /'
check "test-network.sh: its own 'up -d' restarts the crashed frontend, so it reports it as fine" \
  fails has "❌ Frontend not accessible" "$tout"
check "test-network.sh: reports the backend as not accessible via the proxy (it answers 503)" \
  has "❌ Backend not accessible via proxy" "$tout"
check "test-network.sh: its database check passes (a TCP connect, not a login)" fails has "❌ Backend cannot reach database" "$tout"

docker start frontend >/dev/null 2>&1
check "fixed: started again by hand, nginx stays up" wait_state frontend running 10
sleep 12   # let nginx forget earlier failures (fail_timeout 10 s)
codes=$(for _ in 1 2 3 4 5; do curl -s -o /dev/null -m 5 -w '%{http_code} ' http://127.0.0.1:8080/api/health; sleep 0.5; done)
info "fixed: /api/health through nginx, 5 requests: $codes"
check "fixed: through nginx, one 503 (no database login), then 502" test "$codes" = "503 502 502 502 502 "
check "fixed: ... 'no live upstreams': http_503 in proxy_next_upstream marks both (identical) servers failed for 10 s" \
  has "no live upstreams" "$(docker logs frontend 2>&1)"
check "fixed: frontend health check fails (wget to localhost on a server that listens on IPv4 only)" \
  fails docker exec frontend wget --quiet --tries=1 --spider http://localhost/health
check "fixed: ... while 127.0.0.1 works" docker exec frontend wget --quiet --tries=1 --spider http://127.0.0.1/health

# Isolation: what the page gets right, and what it doesn't.
check "fixed: the frontend can't resolve db (separate networks)" fails docker exec frontend getent hosts db
check "fixed: the worker has no internet (database-net is internal)" \
  fails docker exec background-worker python -c "import socket; socket.create_connection(('1.1.1.1', 443), timeout=3)"
check "fixed: the backend has internet (backend-net isn't internal)" \
  docker exec backend-api curl -s -m 5 -o /dev/null https://example.com
port=$("${F[@]}" port frontend 80 2>/dev/null)
check "fixed: the frontend is published on all interfaces ($port)" has "0.0.0.0:8080" "$port"

# The checklist (checklist.sh), item by item.
check "checklist: 'docker network inspect backend-net' fails: Compose calls it day23-page_backend-net" \
  fails docker network inspect backend-net
check "checklist: the grep for the three networks matches day23-page_*-net (as a substring)" \
  test "$(docker network ls | grep -E "frontend-net|backend-net|database-net" | grep -c " day23-page_")" -eq 3

out=$("${F[@]}" up -d --scale backend=2 2>&1)
check "fixed: --scale backend=2 only warns: the backend has a custom container name" has 'custom container name "backend-api"' "$out"
check "fixed: ... and stays at one replica" test "$("${F[@]}" ps -q backend | wc -l | tr -d ' ')" = 1
out=$(COMPOSE_PROJECT_NAME=day23-page2 docker compose up -d 2>&1)
check "fixed: a second copy (-p day23-page2) fails: the container names are taken" has 'is already in use' "$out"
COMPOSE_PROJECT_NAME=day23-page2 docker compose down --volumes >/dev/null 2>&1

# --- networks ---------------------------------------------------------------------------------
out=$(bash ./networks.sh 2>&1); rc=$?
info "networks.sh exits $rc: $(grep -i 'error\|overlap' <<<"$out" | head -2 | tr '\n' ' ')"
if docker network inspect backend-net >/dev/null 2>&1; then
  out=$(docker run --rm --network backend-net "$NETSHOOT" nslookup backend-api 2>&1)
  check "debug container: on networks.sh's backend-net, backend-api doesn't resolve (another network than Compose's)" \
    has "NXDOMAIN\|can't find" "$out"
  docker tag "$(docker inspect -f '{{.Config.Image}}' backend-api)" myapp >/dev/null 2>&1
  out=$(docker compose -p day23-page-static -f static-ip.yml up -d 2>&1)
  check "static-ip.yml: fails while networks.sh's frontend-net holds 172.20.0.0/16" has "overlap" "$out"
  docker compose -p day23-page-static -f static-ip.yml down >/dev/null 2>&1
else
  bad "networks.sh: created backend-net"
fi
docker network rm frontend-net backend-net database-net >/dev/null 2>&1
"${F[@]}" down --volumes >/dev/null 2>&1

# --- isolated ---------------------------------------------------------------------------------
I=(docker compose -p day23-page-isolated -f isolated-services.yml)
"${I[@]}" up -d --build >/dev/null 2>&1
dcid=$("${I[@]}" ps -aq database)
wait_state "$dcid" exited 30 >/dev/null
check "isolated-services.yml: the database exits: no password" has "superuser password is not specified" "$(docker logs "$dcid" 2>&1)"
port=$("${I[@]}" port adminer 8080 2>/dev/null)
check "isolated-services.yml: adminer (on the internal admin network) is published on all interfaces ($port)" has "0.0.0.0:8080" "$port"
"${I[@]}" down --volumes >/dev/null 2>&1

echo
echo "passed: $pass  failed: $fail"
[ "$fail" -eq 0 ]
