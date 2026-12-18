#!/usr/bin/env bash
# Checks the Day 23 targets on the stack that setup.sh starts.
#
#   ./verify.sh          # about 1-2 minutes; needs ./setup.sh first and internet access
#
#   config      compose file valid; images pinned; no container_name, fixed subnets or IPs
#   running     five services up and healthy
#   networks    edge, app, data exist; app and data are internal; each service on exactly the
#               networks it needs
#   ports       only the frontend publishes a port, on 127.0.0.1
#   app         page, /api/health through the proxy, a job from the frontend to the worker
#   dns         Docker's DNS server answers each service only for the names on its networks
#   reach       by IP: a container on edge or app can't reach the database, one on data can
#   egress      app and data have no internet (neither TCP nor DNS), edge has
#   proxy       nginx finds new replicas (--scale) and loses old ones without failed requests,
#               starts while no backend exists, follows a recreated backend
#   conflicts   a taken port stops setup.sh before anything starts; a second copy of the stack
#               (other project name and port) runs next to this one, isolated from it
set -uo pipefail
cd "$(dirname "$0")" || exit 1

export COMPOSE_PROJECT_NAME="${COMPOSE_PROJECT_NAME:-day23}"
export FRONTEND_PORT="${FRONTEND_PORT:-8080}"
P=$COMPOSE_PROJECT_NAME
URL="http://127.0.0.1:$FRONTEND_PORT"
NETSHOOT=nicolaka/netshoot:v0.17@sha256:7c6d613e96cbd29bc74f2d1d35035eeb2ec5e7b1cfbbc3277bd697bc3db7b40a
TEST_PORT=${TEST_PORT:-18080}       # taken on purpose for the conflict check; +1 for the second copy
SCALE_ERRORS=${SCALE_ERRORS:-2}     # failed requests allowed while scaling 1 -> 3 -> 1 (see README)

if [ -t 1 ]; then G=$'\e[32m' R=$'\e[31m' Y=$'\e[33m' N=$'\e[0m'; else G='' R='' Y='' N=''; fi
pass=0 fail=0 known=0
ok() { echo "${G}PASS${N} $*"; pass=$((pass + 1)); }
bad() { echo "${R}FAIL${N} $*"; fail=$((fail + 1)); }
info() { echo "${Y}....${N} $*"; }
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
fails() { ! "$@"; }

# OrbStack's Docker engine doesn't drop traffic between bridge networks: from any non-internal
# network, every container's IP is reachable (stock Docker Engine on Linux drops it; README).
# There, the checks that depend on it are reported as KNOWN instead of failing.
ORBSTACK=false
case "$(docker info -f '{{.OperatingSystem}}' 2>/dev/null)" in *OrbStack*) ORBSTACK=true ;; esac
isolation_check() {
  local d=$1; shift
  if "$@" >/dev/null 2>&1; then ok "$d"
  elif [ "$ORBSTACK" = true ]; then echo "${Y}KNOWN${N} $d (OrbStack doesn't isolate bridge networks)"; known=$((known + 1))
  else bad "$d"; fi
}

dc() { docker compose "$@"; }
cid() { dc ps -q "$1" | head -1; }
status() { curl -s -o /dev/null -m 5 -w '%{http_code}' "$URL$1"; }

[ -f compose.override.yaml ] && info "compose.override.yaml is active (a mutation): $(head -1 compose.override.yaml)"

# --- config -----------------------------------------------------------------------------------
CONFIG=$(dc config --format json 2>/dev/null)
check "config: compose.yaml is valid" test -n "$CONFIG"
built=$(jq -r '[.services[] | select(.build) | .image] | join(" ")' <<<"$CONFIG")
unpinned=$(jq -r --arg built " $built " '.services[] | .image as $i | select(($i | test("@sha256:")) or ($built | contains(" " + $i + " ")) | not) | $i' <<<"$CONFIG" | sort -u)
check "config: every pulled image is pinned by digest${unpinned:+ (not: $unpinned)}" test -z "$unpinned"
check "config: no container_name (would block --scale and a second copy)" \
  test -z "$(jq -r '.services[] | .container_name // empty' <<<"$CONFIG")"
check "config: no fixed subnets or IP addresses" \
  test -z "$(jq -r '(.networks[] | .ipam.config // [] | .[] | .subnet // empty), (.services[] | .networks // {} | .[] | .ipv4_address // empty)' <<<"$CONFIG")"
declared=$(jq -r '.services | to_entries[] | select(.value.ports) | .key' <<<"$CONFIG" | sort | tr '\n' ' ' | sed 's/ $//')
check "config: only the frontend declares ports (declared: ${declared:-none})" test "$declared" = frontend

# --- running ----------------------------------------------------------------------------------
for s in frontend backend worker db cache; do
  check "running: $s is up and healthy" test "$(docker inspect -f '{{.State.Health.Status}}' "$(cid $s)" 2>/dev/null)" = healthy
done

# --- networks ---------------------------------------------------------------------------------
internal() { docker network inspect -f '{{.Internal}}' "${P}_$1" 2>/dev/null; }
check "networks: edge is a bridge with internet access" test "$(internal edge)" = false
check "networks: app is internal" test "$(internal app)" = true
check "networks: data is internal" test "$(internal data)" = true

networks_of() {
  docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$(cid "$1")" 2>/dev/null |
    tr ' ' '\n' | sed "s/^${P}_//" | grep . | sort | tr '\n' ' ' | sed 's/ $//'
}
for pair in "frontend:app edge" "backend:app data" "worker:data" "db:data" "cache:data"; do
  s=${pair%%:*} want=${pair#*:} have=$(networks_of "${pair%%:*}")
  check "networks: $s is on exactly: $want${have:+ (is on: $have)}" test "$have" = "$want"
done

# --- ports ------------------------------------------------------------------------------------
published=$(dc ps --format json | jq -r 'select(.Publishers) | .Service as $s | .Publishers[] | select(.PublishedPort > 0) | "\($s) \(.URL):\(.PublishedPort)->\(.TargetPort)"' | sort | tr '\n' ',' | sed 's/,$//')
check "ports: only frontend publishes, on 127.0.0.1:$FRONTEND_PORT (published: ${published:-none})" \
  test "$published" = "frontend 127.0.0.1:$FRONTEND_PORT->8080"

# --- app --------------------------------------------------------------------------------------
check "app: the page loads" grep -q "Day 23" <<<"$(curl -fsS -m 5 "$URL/")"
health=$(curl -fsS -m 5 "$URL/api/health" 2>/dev/null)
check "app: /api/health through the proxy: database and cache reachable" \
  test "$(jq -r '"\(.status) \(.db) \(.cache)"' <<<"$health" 2>/dev/null)" = "healthy ok ok"

job_round_trip() {
  local id job _
  id=$(curl -fsS -m 5 -X POST -H 'Content-Type: application/json' -d '{"text":"through every network"}' "$URL/api/jobs" | jq -r .id) || return 1
  for _ in $(seq 1 40); do
    job=$(curl -fsS -m 5 "$URL/api/jobs/$id")
    if [ "$(jq -r .status <<<"$job")" = "done" ]; then
      [ "$(jq -r .result <<<"$job")" = "THROUGH EVERY NETWORK" ] &&
        [ "$(jq -r .worker <<<"$job")" = "$(docker inspect -f '{{.Config.Hostname}}' "$(cid worker)")" ]
      return
    fi
    sleep 0.25
  done
  return 1
}
check "app: a job goes frontend -> backend -> db + cache -> worker -> db and back" job_round_trip

# --- dns --------------------------------------------------------------------------------------
# Resolve from inside the service's network namespace (same resolv.conf, same Docker DNS server),
# with netshoot's getent: the frontend image has no getent, and a missing tool must not pass as
# "doesn't resolve".
resolves() {  # resolves SERVICE NAME
  docker run --rm --network "container:$(dc ps -q "$1")" "$NETSHOOT" getent hosts "$2" >/dev/null 2>&1
}
check "dns: containers ask Docker's DNS server (127.0.0.11)" \
  grep -q '^nameserver 127.0.0.11' <<<"$(dc exec -T backend cat /etc/resolv.conf)"
dns_row() {
  local from=$1 yes=$2 no=$3 n bad_yes="" bad_no=""
  for n in $yes; do resolves "$from" "$n" || bad_yes+=" $n"; done
  for n in $no; do resolves "$from" "$n" && bad_no+=" $n"; done
  if [ -z "$bad_yes$bad_no" ]; then
    ok "dns: $from resolves {$yes}, not {$no}"
  else
    bad "dns: $from resolves {$yes}, not {$no}${bad_yes:+ (unresolved:$bad_yes)}${bad_no:+ (resolved:$bad_no)}"
  fi
}
dns_row frontend "backend" "db cache worker"
dns_row backend "db cache frontend worker" ""
dns_row worker "db cache backend" "frontend"
dns_row db "cache worker backend" "frontend"

# --- reach by IP ------------------------------------------------------------------------------
# DNS isolation alone would not be enough: a container that knows an IP could still connect.
ip_on() { docker inspect -f "{{(index .NetworkSettings.Networks \"${P}_$2\").IPAddress}}" "$(cid "$1")"; }
probe() { local net=$1; shift; docker run --rm --network "${P}_$net" "$NETSHOOT" "$@"; }
DB_IP=$(ip_on db data)
BACKEND_IP=$(ip_on backend app)
info "db is $DB_IP on data, backend is $BACKEND_IP on app"
isolation_check "reach: from edge, the database's IP is unreachable" fails probe edge nc -z -w 2 "$DB_IP" 5432
isolation_check "reach: from edge, the backend's IP is unreachable" fails probe edge nc -z -w 2 "$BACKEND_IP" 3000
check "reach: from app, the database's IP is unreachable" fails probe app nc -z -w 2 "$DB_IP" 5432
check "reach: from app, the backend answers (control)" probe app nc -z -w 2 "$BACKEND_IP" 3000
check "reach: from data, the database answers (control)" probe data nc -z -w 2 db 5432

# --- egress -----------------------------------------------------------------------------------
check "egress: app has no internet (TCP 1.1.1.1:443)" fails probe app nc -z -w 3 1.1.1.1 443
check "egress: data has no internet (TCP 1.1.1.1:443)" fails probe data nc -z -w 3 1.1.1.1 443
check "egress: data can't resolve outside names (example.com)" test -z "$(probe data dig +short +time=2 +tries=1 example.com A 2>/dev/null)"
check "egress: edge has internet (control): TCP 1.1.1.1:443" probe edge nc -z -w 3 1.1.1.1 443
check "egress: edge resolves outside names (control)" test -n "$(probe edge dig +short +time=2 +tries=1 example.com A 2>/dev/null)"

# --- proxy ------------------------------------------------------------------------------------
LOAD_DIR=$(mktemp -d)
trap 'rm -rf "$LOAD_DIR"' EXIT
load_start() {
  : >"$LOAD_DIR/codes"
  (while :; do curl -s -o /dev/null -m 3 -w '%{http_code}\n' "$URL/api/health" >>"$LOAD_DIR/codes"; done) &
  LOAD_PID=$!
}
load_stop() {
  kill "$LOAD_PID" 2>/dev/null; wait "$LOAD_PID" 2>/dev/null
  LOAD_TOTAL=$(wc -l <"$LOAD_DIR/codes" | tr -d ' ')
  LOAD_FAILED=$(grep -vc '^200$' "$LOAD_DIR/codes")
}
replicas_seen() {
  local _
  for _ in $(seq 1 "$1"); do curl -fsS -m 3 "$URL/api/health" | jq -r .host; done 2>/dev/null | sort -u | wc -l | tr -d ' '
}
wait_replicas() {   # wait_replicas N: until N different backends answer, at most 20 s
  local t0=$SECONDS
  while [ $((SECONDS - t0)) -lt 20 ]; do
    [ "$(replicas_seen 15)" -eq "$1" ] && { WAITED=$((SECONDS - t0)); return 0; }
    sleep 1
  done
  return 1
}

load_start
dc up -d --scale backend=3 --no-recreate --wait >/dev/null 2>&1
if wait_replicas 3; then ok "proxy: 3 backends answer ${WAITED} s after --scale backend=3, no reload"; else bad "proxy: 3 backends answer after --scale backend=3"; fi
dc up -d --scale backend=1 --no-recreate --wait >/dev/null 2>&1
if wait_replicas 1; then ok "proxy: 1 backend answers after scaling back"; else bad "proxy: 1 backend answers after scaling back"; fi
load_stop
if [ "$LOAD_FAILED" -le "$SCALE_ERRORS" ]; then
  ok "proxy: $LOAD_FAILED of $LOAD_TOTAL requests failed while scaling 1 -> 3 -> 1 (allowed: $SCALE_ERRORS)"
else
  bad "proxy: $LOAD_FAILED of $LOAD_TOTAL requests failed while scaling 1 -> 3 -> 1 (allowed: $SCALE_ERRORS)"
fi

wait_status() {  # wait_status CODE SECONDS
  local t0=$SECONDS
  while [ $((SECONDS - t0)) -lt "$2" ]; do
    [ "$(status /api/health)" = "$1" ] && { WAITED=$((SECONDS - t0)); return 0; }
    sleep 0.5
  done
  return 1
}
dc stop backend >/dev/null 2>&1
dc restart frontend >/dev/null 2>&1
wait_healthy() { local _; for _ in $(seq 1 30); do [ "$(docker inspect -f '{{.State.Health.Status}}' "$(cid "$1")")" = healthy ] && return 0; sleep 1; done; return 1; }
check "proxy: nginx starts and gets healthy while no backend exists" wait_healthy frontend
check "proxy: ... and answers 502 for /api/" test "$(status /api/health)" = 502
dc start backend >/dev/null 2>&1
if wait_status 200 20; then ok "proxy: the backend is served ${WAITED} s after it started, nginx untouched"; else bad "proxy: the backend is served after it started"; fi
dc up -d --force-recreate --no-deps --wait backend >/dev/null 2>&1
if wait_status 200 20; then ok "proxy: a recreated backend is served (${WAITED} s)"; else bad "proxy: a recreated backend is served"; fi

# --- conflicts --------------------------------------------------------------------------------
python3 -c "
import socket, time
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(('127.0.0.1', $TEST_PORT)); s.listen(); time.sleep(60)" &
BLOCKER=$!
sleep 0.5
out=$(COMPOSE_PROJECT_NAME=${P}-conflict FRONTEND_PORT=$TEST_PORT ./setup.sh 2>&1); rc=$?
kill "$BLOCKER" 2>/dev/null; wait "$BLOCKER" 2>/dev/null
check "conflicts: setup.sh stops when the port is taken, and says so" test "$rc" -ne 0 -a -n "$(grep "port $TEST_PORT is in use" <<<"$out")"
check "conflicts: ... before creating anything" test -z "$(docker ps -aq --filter "label=com.docker.compose.project=${P}-conflict")"

COPY=${P}-copy COPY_PORT=$((TEST_PORT + 1))
if COMPOSE_PROJECT_NAME=$COPY FRONTEND_PORT=$COPY_PORT ./setup.sh >/dev/null 2>&1; then
  ok "conflicts: a second copy ($COPY on port $COPY_PORT) starts next to this one"
else
  bad "conflicts: a second copy ($COPY on port $COPY_PORT) starts next to this one"
fi
check "conflicts: ... and answers" test "$(curl -fsS -m 5 "http://127.0.0.1:$COPY_PORT/api/health" | jq -r .status)" = healthy
check "conflicts: ... on its own networks" test -n "$(docker network ls -q --filter "name=^${COPY}_data$")"
FRONTEND_IP=$(ip_on frontend edge)
isolation_check "conflicts: from the copy's edge network, our frontend's IP is unreachable" \
  fails docker run --rm --network "${COPY}_edge" "$NETSHOOT" nc -z -w 2 "$FRONTEND_IP" 8080
isolation_check "conflicts: from the copy's edge network, our database's IP is unreachable" \
  fails docker run --rm --network "${COPY}_edge" "$NETSHOOT" nc -z -w 2 "$DB_IP" 5432
check "conflicts: this stack still answers" test "$(status /api/health)" = 200
COMPOSE_PROJECT_NAME=$COPY FRONTEND_PORT=$COPY_PORT ./setup.sh down >/dev/null 2>&1

for s in frontend backend worker db cache; do
  check "end: $s is healthy" wait_healthy "$s"
done

echo
echo "passed: $pass  failed: $fail$([ "$known" -gt 0 ] && echo "  known (OrbStack): $known")"
[ "$fail" -eq 0 ]
