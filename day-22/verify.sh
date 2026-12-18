#!/usr/bin/env bash
# Checks the Day 22 targets on the clusters that setup.sh builds, and measures the dev loop.
#
#   ./verify.sh              # kind and k3d (about 4 minutes with both clusters running)
#   ./verify.sh kind         # one cluster
#   ./verify.sh k3d
#
# Per cluster:
#   cluster   API, 3 Ready nodes, system pods, version, DNS from a pod, (k3d) no Traefik
#   registry  127.0.0.1:5001 answers, the cluster announces it (local-registry-hosting)
#   gateway   GatewayClass, Gateway and HTTPRoute conditions; hello.local answers through the
#             host port, other hosts get 404, both replicas serve; a route from a namespace
#             without the label is refused
#   skaffold  skaffold run; skaffold dev: a change in app/src reaches every replica without new
#             pods (sync) and with few failed requests under steady traffic, a change in
#             package.json gives new pods (rebuild); Ctrl-C cleans up; skaffold run -p prod:
#             prod image, read-only root filesystem
#   tilt      tilt ci; tilt up: the same two changes; tilt down --delete-namespaces cleans up
#
# Timings go to results/timings-<os>-<arch>.txt.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
# shellcheck source=env.sh
. ./env.sh

SYNC_LIMIT=${SYNC_LIMIT:-8}        # seconds from saving a file in app/src to every replica serving it
SYNC_ERRORS=${SYNC_ERRORS:-25}     # failed requests allowed while node restarts in both replicas
REBUILD_LIMIT=${REBUILD_LIMIT:-90} # seconds from saving package.json to new pods serving it
BUSYBOX=busybox:1.37.0@sha256:5b0da975d434fb4475a57a353c505122dffbe8b066b7414a3a4391e20bc41028

if [ -t 1 ]; then G=$'\e[32m' R=$'\e[31m' Y=$'\e[33m' N=$'\e[0m'; else G='' R='' Y='' N=''; fi
pass=0 fail=0
ok() { echo "${G}PASS${N} $*"; pass=$((pass + 1)); }
bad() { echo "${R}FAIL${N} $*"; fail=$((fail + 1)); }
info() { echo "${Y}....${N} $*"; }
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }

mkdir -p results
TIMINGS=results/timings-$(uname -s | tr '[:upper:]' '[:lower:]')-$(uname -m).txt
note() { echo "$*" >>"$TIMINGS"; info "$*"; }

MSG_FILE=app/src/message.js
PKG_FILE=app/package.json
MSG_ORIG=$(cat "$MSG_FILE")
PKG_ORIG=$(cat "$PKG_FILE")
BG=()
cleanup() {
  printf '%s\n' "$MSG_ORIG" >"$MSG_FILE"
  printf '%s\n' "$PKG_ORIG" >"$PKG_FILE"
  local p
  for p in "${BG[@]+"${BG[@]}"}"; do kill -INT "$p" 2>/dev/null; done
  wait 2>/dev/null
}
trap cleanup EXIT

now() { perl -MTime::HiRes=time -e 'printf "%.1f\n", time'; }
since() { perl -e "printf '%.1f', $(now) - $1"; }

# --- per-cluster settings ------------------------------------------------------------------------
C='' CTX='' PORT=''
use() {
  C=$1
  case $C in
    kind) CTX=kind-advent-day22 PORT=8080 ;;
    k3d) CTX=k3d-advent-day22 PORT=8081 ;;
  esac
}
k() { kubectl --context "$CTX" "$@"; }
get() { curl -s -m 3 -H "Host: ${2:-hello.local}" "http://127.0.0.1:$PORT${1:-/}"; }
code() { curl -s -m 3 -o /dev/null -w '%{http_code}' -H "Host: ${2:-hello.local}" "http://127.0.0.1:$PORT${1:-/}"; }
cond() { k -n "$1" get "$2" -o jsonpath="{.status.conditions[?(@.type==\"$3\")].status}"; }
route_cond() { k -n "$1" get httproute "$2" -o jsonpath="{.status.parents[0].conditions[?(@.type==\"$3\")].status}"; }

# Pod names that answered n requests through the Gateway, sorted and unique.
serving_pods() { local _; for _ in $(seq 1 "${1:-12}"); do get | sed -n 's/^pod: //p'; done | sort -u; }
# True when n requests in a row through the Gateway all contain the text.
all_serve() { local _; for _ in $(seq 1 "${2:-8}"); do grep -qF "$1" <<<"$(get)" || return 1; done; }
wait_serve() { # text timeout -> prints seconds or returns 1
  local t0 t
  t0=$(now)
  while :; do
    all_serve "$1" && { since "$t0"; return 0; }
    t=$(since "$t0"); [ "${t%.*}" -ge "$2" ] && return 1
    sleep 0.2
  done
}
wait_code() { # code timeout
  local _
  for _ in $(seq 1 "$2"); do [ "$(code)" = "$1" ] && return 0; sleep 1; done
  return 1
}
# The rollout is done and NGINX sends requests to both replicas: a Deployment can be ready before
# the Gateway's upstream list has caught up.
settled() {
  local _
  k -n dev rollout status deploy/hello --timeout=120s >/dev/null 2>&1 || return 1
  for _ in $(seq 1 30); do
    [ "$(serving_pods 20 | wc -l | tr -d ' ')" = 2 ] && return 0
    sleep 1
  done
  return 1
}
ready_pods() { k -n dev get pods -l app=hello -o jsonpath='{range .items[?(@.status.phase=="Running")]}{.metadata.name}{"\n"}{end}' | sort; }
wait_log() { # file text timeout
  local _
  for _ in $(seq 1 "$3"); do grep -qF "$2" "$1" 2>/dev/null && return 0; sleep 1; done
  return 1
}
deployed_image() { k -n dev get deploy hello -o jsonpath='{.spec.template.spec.containers[0].image}'; }
gone() { # namespace
  for _ in $(seq 1 60); do k get ns "$1" >/dev/null 2>&1 || return 0; sleep 2; done
  return 1
}

# --- cluster -------------------------------------------------------------------------------------
nodes_ready() {
  local n r
  n=$(k get nodes --no-headers | wc -l | tr -d ' ')
  r=$(k get nodes -o jsonpath='{range .items[*]}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' | grep -c True)
  [ "$n" = 3 ] && [ "$r" = 3 ]
}
system_pods_ok() {
  local bad
  bad=$(k -n kube-system get pods --no-headers | awk '$3 != "Running" && $3 != "Completed"')
  [ -z "$bad" ]
}
version_is() { [ "$(k version -o json | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["serverVersion"]["gitVersion"])')" = "$1" ]; }
dns_from_pod() {
  k -n default delete pod dnscheck --ignore-not-found --wait >/dev/null 2>&1
  k -n default run dnscheck --image="$BUSYBOX" --restart=Never --command -- \
    nslookup kubernetes.default.svc.cluster.local >/dev/null 2>&1
  k -n default wait --for=jsonpath='{.status.phase}'=Succeeded pod/dnscheck --timeout=90s >/dev/null 2>&1
  local rc=$?
  k -n default delete pod dnscheck --wait=false >/dev/null 2>&1
  return $rc
}
no_traefik() { ! grep -qi traefik <<<"$(k -n kube-system get deploy,svc -o name)"; }

# --- gateway -------------------------------------------------------------------------------------
foreign_route_refused() {
  k apply -f - >/dev/null <<'EOF'
apiVersion: v1
kind: Namespace
metadata:
  name: unlabelled
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: sneaky
  namespace: unlabelled
spec:
  parentRefs:
    - name: dev-gateway
      namespace: gateway
  hostnames: ["sneaky.local"]
  rules:
    - backendRefs:
        - name: hello
          port: 80
EOF
  local s reason
  for _ in $(seq 1 30); do
    s=$(route_cond unlabelled sneaky Accepted)
    [ -n "$s" ] && break
    sleep 1
  done
  reason=$(k -n unlabelled get httproute sneaky -o jsonpath='{.status.parents[0].conditions[?(@.type=="Accepted")].reason}')
  k delete ns unlabelled --wait=false >/dev/null
  [ "$s" = False ] && [ "$reason" = NotAllowedByListeners ]
}

# --- dev loop --------------------------------------------------------------------------------------
# Edits app/src/message.js and waits until every replica answers with it, through the Gateway.
# Meanwhile a loop sends requests without pause, like a browser tab that polls the app: a sync
# restarts node in both replicas at once, and NGINX must not take both out of rotation.
measure_sync() { # tool
  local token before after t codes lp failed total
  token="sync-$1-$C-$RANDOM"
  before=$(ready_pods)
  codes=$(mktemp)
  ( while :; do curl -s -m 2 -o /dev/null -w '%{http_code}\n' -H 'Host: hello.local' "http://127.0.0.1:$PORT/"; done >"$codes" ) &
  lp=$!
  sleep 1
  printf "export const message = 'Hello from Day 22 (%s)';\n" "$token" >"$MSG_FILE"
  if t=$(wait_serve "$token" "$SYNC_LIMIT"); then
    after=$(ready_pods)
    note "$C $1 sync: ${t}s"
    ok "$C $1: a change in app/src reaches every replica in ${t}s (limit ${SYNC_LIMIT}s)"
    if [ "$before" = "$after" ]; then ok "$C $1: ... without new pods (synced, not rebuilt)"
    else bad "$C $1: ... but with new pods: $(echo "$after" | tr '\n' ' ')"; fi
  else
    bad "$C $1: a change in app/src didn't reach every replica within ${SYNC_LIMIT}s"
    bad "$C $1: ... (pods not compared)"
  fi
  sleep 2
  kill "$lp" 2>/dev/null
  wait "$lp" 2>/dev/null
  failed=$(grep -vc '^200$' "$codes")
  total=$(wc -l <"$codes" | tr -d ' ')
  rm -f "$codes"
  note "$C $1 sync: $failed of $total requests failed"
  if [ "$failed" -le "$SYNC_ERRORS" ]; then
    ok "$C $1: $failed of $total requests failed during the sync (limit $SYNC_ERRORS)"
  else
    bad "$C $1: $failed of $total requests failed during the sync (limit $SYNC_ERRORS)"
  fi
}
# Edits app/package.json (not synced) and waits until new pods answer.
measure_rebuild() { # tool
  local before after t t0 token
  token="rebuild-$1-$C-$RANDOM"
  before=$(ready_pods)
  t0=$(now)
  python3 -I - "$PKG_FILE" "$token" <<'EOF'
import json, sys
p, token = sys.argv[1], sys.argv[2]
d = json.load(open(p))
d["description"] = token
open(p, "w").write(json.dumps(d, indent=2) + "\n")
EOF
  while :; do
    after=$(serving_pods 8)
    if [ -n "$after" ] && ! grep -qxF -f <(printf '%s\n' "$before") <<<"$after"; then
      t=$(since "$t0")
      note "$C $1 rebuild: ${t}s"
      ok "$C $1: a change in package.json gives new pods serving in ${t}s (limit ${REBUILD_LIMIT}s)"
      break
    fi
    t=$(since "$t0")
    if [ "${t%.*}" -ge "$REBUILD_LIMIT" ]; then
      bad "$C $1: no new pods within ${REBUILD_LIMIT}s after a change in package.json"
      break
    fi
    sleep 0.5
  done
  printf '%s\n' "$PKG_ORIG" >"$PKG_FILE"
}

skaffold_checks() {
  local t0 t log pid
  info "$C: skaffold run"
  t0=$(now)
  if skaffold run --kube-context "$CTX" >"results/skaffold-run-$C.log" 2>&1; then
    t=$(since "$t0"); note "$C skaffold run: ${t}s"
    ok "$C skaffold run: build, push, deploy in ${t}s"
  else
    bad "$C skaffold run failed (results/skaffold-run-$C.log)"
  fi
  check "$C skaffold: the pods run the image from localhost:5001" grep -q '^localhost:5001/hello:' <<<"$(deployed_image)"
  check "$C gateway: HTTPRoute Accepted" test "$(route_cond dev hello Accepted)" = True
  check "$C gateway: HTTPRoute ResolvedRefs" test "$(route_cond dev hello ResolvedRefs)" = True
  # Deployment ready isn't route programmed: NGINX gets the new config a moment later.
  check "$C gateway: hello.local answers 200 on 127.0.0.1:$PORT" wait_code 200 30
  check "$C gateway: the answer is the app's" grep -q '^Hello from Day 22' <<<"$(get)"
  check "$C gateway: other.local gets 404 (no route)" test "$(code / other.local)" = 404
  check "$C gateway: both replicas serve" settled
  check "$C gateway: a route from a namespace without the label is refused" foreign_route_refused

  info "$C: skaffold dev"
  log=results/skaffold-dev-$C.log
  skaffold dev --kube-context "$CTX" --port-forward=off >"$log" 2>&1 &
  pid=$!
  BG+=("$pid")
  # Measure only once skaffold watches the files and the app answers.
  if wait_log "$log" 'Watching for changes' 180 && wait_serve 'Hello from Day 22' 60 >/dev/null && settled; then
    measure_sync skaffold
    measure_rebuild skaffold
  else
    bad "$C skaffold dev didn't come up ($log)"
  fi
  kill -INT "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  check "$C skaffold dev: Ctrl-C deletes what it deployed" gone dev

  info "$C: skaffold run -p prod"
  if skaffold run -p prod --kube-context "$CTX" >"results/skaffold-prod-$C.log" 2>&1; then
    ok "$C skaffold run -p prod: the prod image with k8s/base"
  else
    bad "$C skaffold run -p prod failed (results/skaffold-prod-$C.log)"
  fi
  check "$C prod: read-only root filesystem" test "$(k -n dev get deploy hello -o jsonpath='{.spec.template.spec.containers[0].securityContext.readOnlyRootFilesystem}')" = true
  check "$C prod: node runs without --watch" prod_cmdline
  check "$C prod: hello.local answers through the Gateway" wait_serve 'Hello from Day 22' 30
  skaffold delete -p prod --kube-context "$CTX" >/dev/null 2>&1
  check "$C skaffold delete: removes it again" gone dev
}
# PID 1 of a prod pod is plain node, no --watch.
prod_cmdline() {
  local c
  c=$(k -n dev exec deploy/hello -- cat /proc/1/cmdline | tr '\0' ' ')
  grep -q '^node src/server.js' <<<"$c" && ! grep -q -- '--watch' <<<"$c"
}

tilt_checks() {
  local t0 t log pid
  info "$C: tilt ci"
  t0=$(now)
  if tilt ci --context "$CTX" --port 0 >"results/tilt-ci-$C.log" 2>&1; then
    t=$(since "$t0"); note "$C tilt ci: ${t}s"
    ok "$C tilt ci: build, push, deploy, healthy in ${t}s"
  else
    bad "$C tilt ci failed (results/tilt-ci-$C.log)"
  fi
  check "$C tilt: hello.local answers through the Gateway" wait_serve 'Hello from Day 22' 30
  # Without --delete-namespaces, tilt down leaves the namespaces from k8s_yaml behind.
  tilt down --context "$CTX" --delete-namespaces >/dev/null 2>&1
  check "$C tilt down --delete-namespaces deletes what tilt ci deployed" gone dev

  info "$C: tilt up"
  log=results/tilt-up-$C.log
  tilt up --context "$CTX" --port 0 --stream >"$log" 2>&1 &
  pid=$!
  BG+=("$pid")
  # Tilt prints DONE IN after its first build and deploy; the file watcher runs from then on.
  if wait_log "$log" 'DONE IN' 180 && wait_serve 'Hello from Day 22' 120 >/dev/null && settled; then
    measure_sync tilt
    measure_rebuild tilt
  else
    bad "$C tilt up didn't come up ($log)"
  fi
  kill -INT "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  tilt down --context "$CTX" --delete-namespaces >/dev/null 2>&1
  check "$C tilt down --delete-namespaces deletes what tilt up deployed" gone dev
}

verify_cluster() {
  use "$1"
  echo "=== $C ($CTX, Gateway on 127.0.0.1:$PORT)"
  if ! k cluster-info >/dev/null 2>&1; then
    bad "$C: no cluster at context $CTX (run ./setup.sh $C)"
    return
  fi
  ok "$C: API server answers"
  check "$C: 3 nodes, all Ready" nodes_ready
  check "$C: kube-system pods Running or Completed" system_pods_ok
  case $C in
    kind) check "$C: Kubernetes v1.37.0" version_is v1.37.0 ;;
    k3d) check "$C: Kubernetes v1.37.4+k3s1" version_is v1.37.4+k3s1
         check "$C: Traefik is disabled" no_traefik ;;
  esac
  check "$C: DNS works from a pod" dns_from_pod

  check "$C registry: 127.0.0.1:5001 answers" curl -fsS -m 3 http://127.0.0.1:5001/v2/
  check "$C registry: announced in kube-public/local-registry-hosting" \
    grep -q 'localhost:5001' <<<"$(k -n kube-public get cm local-registry-hosting -o jsonpath='{.data}')"

  check "$C gateway: GatewayClass nginx Accepted" test "$(k get gatewayclass nginx -o jsonpath='{.status.conditions[?(@.type=="Accepted")].status}')" = True
  check "$C gateway: Gateway Programmed" test "$(cond gateway gateway/dev-gateway Programmed)" = True

  skaffold_checks
  tilt_checks
}

clusters=${1:-both}
[ "$clusters" = both ] && clusters="kind k3d"
echo "# $(date -u +%FT%TZ) $(uname -sm)" >>"$TIMINGS"
for c in $clusters; do verify_cluster "$c"; done

echo
echo "passed: $pass  failed: $fail"
[ "$fail" -eq 0 ]
