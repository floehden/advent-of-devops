#!/usr/bin/env bash
# Runs the page's own setup on kind and on k3d and checks what it does. Each check states what
# the page's code actually did when I ran it; a PASS means it still behaves that way.
#
#   ./setup.sh down && ./verify-page.sh     # about 6 minutes
#
# Needs 127.0.0.1:80 and :8080 free (the page's kind cluster and k3d load balancer bind them),
# so my own clusters must be down. Works in a temporary copy of page/ plus page-app/, the
# smallest app that fits the page's skaffold.yaml and Tiltfile (the page has none).
set -uo pipefail
cd "$(dirname "$0")" || exit 1
# shellcheck source=env.sh
. ./env.sh

if [ -t 1 ]; then G=$'\e[32m' R=$'\e[31m' Y=$'\e[33m' N=$'\e[0m'; else G='' R='' Y='' N=''; fi
pass=0 fail=0
ok() { echo "${G}PASS${N} $*"; pass=$((pass + 1)); }
bad() { echo "${R}FAIL${N} $*"; fail=$((fail + 1)); }
info() { echo "${Y}....${N} $*"; }
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
fails() { local d=$1; shift; if "$@" >/dev/null 2>&1; then bad "$d"; else ok "$d"; fi; }

DAY=$PWD
WORK=$(mktemp -d)
mkdir -p results
LOG=$DAY/results/page.log
: >"$LOG"
PREV_CTX=$(kubectl config current-context 2>/dev/null || true)
OWN_REGISTRY=0

cleanup() {
  cd "$WORK" 2>/dev/null && {
    ./stop-cluster.sh dev kind >>"$LOG" 2>&1
    ./stop-cluster.sh dev k3d >>"$LOG" 2>&1
  }
  [ "$OWN_REGISTRY" = 1 ] && docker rm -f registry >/dev/null 2>&1
  [ -n "$PREV_CTX" ] && kubectl config use-context "$PREV_CTX" >/dev/null 2>&1
  rm -rf "$WORK"
}
trap cleanup EXIT

port_free() { ! (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }
for p in 80 8080; do
  if ! port_free "$p"; then
    echo "127.0.0.1:$p is in use. Run ./setup.sh down first." >&2
    exit 2
  fi
done

cp page/start-cluster.sh page/stop-cluster.sh page/test-app.yaml page/skaffold.yaml page/Tiltfile "$WORK/"
cp -R page-app/Dockerfile page-app/package.json page-app/src page-app/k8s "$WORK/"
# The kind config is a heredoc inside the page's kind setup block.
sed -n '/^cat <<EOF > kind-config.yaml$/,/^EOF$/p' page/kind-setup.sh | sed '1d;$d' >"$WORK/kind-config.yaml"
chmod +x "$WORK"/*.sh
cd "$WORK" || exit 1

k() { kubectl --context "$CTX" "$@"; }
get() { curl -s -m 3 -H "Host: ${2:-hello.local}" "http://127.0.0.1:$PORT${1:-/}"; }
code() { curl -s -m 3 -o /dev/null -w '%{http_code}' -H "Host: ${2:-hello.local}" "http://127.0.0.1:$PORT${1:-/}"; }
wait_code() { local _; for _ in $(seq 1 "$2"); do [ "$(code)" = "$1" ] && return 0; sleep 1; done; return 1; }
pod_waiting_reason() { # label [namespace]
  k -n "${2:-demo}" get pods -l "app=$1" -o jsonpath='{.items[*].status.containerStatuses[0].state.waiting.reason}'
}
# True when a pod of the deployment that runs the given image waits with the given reason.
wait_pull_error() { # namespace label image timeout
  local _ r
  for _ in $(seq 1 "$4"); do
    r=$(k -n "$1" get pods -l "app=$2" -o jsonpath="{range .items[*]}{.spec.containers[0].image} {.status.containerStatuses[0].state.waiting.reason}{'\\n'}{end}")
    grep -qE "^$3 (ErrImagePull|ImagePullBackOff)\$" <<<"$r" && return 0
    sleep 2
  done
  return 1
}

# Runs a page block line by line, like pasting it into a terminal, and prints
# "rc<TAB>seconds<TAB>command".
run_block() {
  local line rc t0
  while IFS= read -r line; do
    case $line in '' | '#'*) continue ;; esac
    t0=$SECONDS
    bash -c "$line" >>"$LOG" 2>&1 </dev/null
    rc=$?
    printf '%s\t%s\t%s\n' "$rc" "$((SECONDS - t0))" "$line"
  done <"$1"
}

# --- kind --------------------------------------------------------------------------------------
CTX=kind-dev PORT=80
echo "=== the page's start-cluster.sh with kind (Gateway on 127.0.0.1:80)"
check "page kind: start-cluster.sh dev kind creates the cluster and NGINX Gateway Fabric 2.8.0" \
  ./start-cluster.sh dev kind
fails "page kind: running start-cluster.sh a second time fails (cluster exists, not idempotent)" \
  ./start-cluster.sh dev kind
check "page kind: 3 nodes" test "$(k get nodes --no-headers | wc -l | tr -d ' ')" = 3

k apply -f test-app.yaml >>"$LOG" 2>&1
node_arch=$(k get node dev-control-plane -o jsonpath='{.status.nodeInfo.architecture}')
img_arch=$(docker buildx imagetools inspect gcr.io/google-samples/hello-app:1.0 --format '{{json .Image}}' 2>/dev/null |
  python3 -I -c 'import json,sys; print(json.load(sys.stdin).get("architecture",""))')
check "page: hello-app:1.0 is a single-architecture image for amd64" test "$img_arch" = amd64
info "page kind: the nodes are $node_arch"
if k -n demo wait --for=condition=available --timeout=60s deployment/hello >>"$LOG" 2>&1; then
  ok "page kind: hello is available within the page's 60s"
  check "page kind: hello.local answers 200 on 127.0.0.1:80" wait_code 200 30
  check "page kind: ... with hello-app's answer" grep -q 'Hello, world!' <<<"$(get)"
  check "page kind: other.local gets 404" test "$(code / other.local)" = 404
else
  bad "page kind: hello is not available within 60s ($(pod_waiting_reason hello))"
fi

echo "=== the page's health check, line by line"
run_block "$DAY/page/health-check.sh" >"$WORK/health.txt"
while IFS=$'\t' read -r rc s cmd; do info "rc=$rc ${s}s  $cmd"; done <"$WORK/health.txt"
rc_of() { awk -F'\t' -v c="$1" '$3 == c {print $1; exit}' "$WORK/health.txt"; }
check "page health: 'kubectl wait --for=condition=ready pod/test' succeeds" \
  test "$(rc_of 'kubectl wait --for=condition=ready pod/test')" = 0
check "page health: 'curl http://kubernetes.default.svc.cluster.local' fails (the API listens on 443, not 80)" \
  test "$(rc_of 'kubectl exec test -- curl http://kubernetes.default.svc.cluster.local')" != 0
check "page health: 'kubectl exec dnstest -- nslookup' fails right after 'kubectl run' (pod not running yet)" \
  test "$(rc_of 'kubectl exec dnstest -- nslookup kubernetes.default')" != 0
k delete pod test dnstest --ignore-not-found --wait=false >>"$LOG" 2>&1

echo "=== the page's local registry for kind"
# The block runs "kubectl set image deployment/myapp" without a namespace, so it needs a myapp
# Deployment in the default namespace.
sed 's/namespace: demo/namespace: default/' k8s/deployment.yaml | k apply -f - >>"$LOG" 2>&1
if docker inspect registry >/dev/null 2>&1; then
  info "a container named registry exists already; skipping the page's registry block"
else
  OWN_REGISTRY=1
  airplay=0
  port_free 5000 || airplay=1
  run_block "$DAY/page/registry-kind.sh" >"$WORK/registry.txt"
  while IFS=$'\t' read -r rc s cmd; do info "rc=$rc ${s}s  $cmd"; done <"$WORK/registry.txt"
  check "page registry: the push to localhost:5000 works" \
    test "$(awk -F'\t' '$3 ~ /^docker push/ {print $1}' "$WORK/registry.txt")" = 0
  check "page registry: kubectl set image switches myapp to localhost:5000/myapp:latest" \
    test "$(awk -F'\t' '$3 ~ /^kubectl set image/ {print $1}' "$WORK/registry.txt")" = 0
  if [ "$airplay" = 1 ]; then
    # On macOS, Docker (OrbStack, Docker Desktop) pushes from its Linux VM, where localhost:5000
    # is the registry; tools on the Mac itself reach whatever else listens on 5000: the AirPlay
    # Receiver.
    check "page registry: on this machine, curl http://localhost:5000/v2/ reaches something else ($(uname -s))" \
      grep -qi 'AirTunes\|403' <<<"$(curl -s -i -m 3 http://localhost:5000/v2/ | head -3)"
  fi
  check "page registry: the pod can't pull localhost:5000/myapp:latest (inside a node, localhost is the node)" \
    wait_pull_error default myapp localhost:5000/myapp:latest 60
  info "page registry: ...$(k get events -n default --field-selector reason=Failed -o jsonpath='{.items[0].message}' | rev | cut -c1-110 | rev)"
  k -n default delete deployment myapp --ignore-not-found >>"$LOG" 2>&1
fi

echo "=== the page's skaffold.yaml"
k delete deployment myapp -n demo --ignore-not-found >>"$LOG" 2>&1
check "page skaffold: the config is valid for skaffold $(skaffold version)" skaffold diagnose --yaml-only
kubectl config use-context "$CTX" >/dev/null
skaffold dev >"$DAY/results/page-skaffold.log" 2>&1 &
sp=$!
ready=0
for _ in $(seq 1 120); do grep -q 'Watching for changes' "$DAY/results/page-skaffold.log" && { ready=1; break; }; sleep 1; done
if [ "$ready" = 1 ]; then
  ok "page skaffold: skaffold dev builds, loads into kind and deploys"
  printf "export const message = 'synced';\n" >src/message.js
  for _ in $(seq 1 20); do grep -q 'Syncing 1 files' "$DAY/results/page-skaffold.log" && break; sleep 1; done
  sleep 3
  check "page skaffold: the sync puts src/message.js at /app/src/src/message.js" \
    k -n demo exec deploy/myapp -- test -f /app/src/src/message.js
  check "page skaffold: ... and /app/src/message.js keeps the old text" \
    grep -q "page app" <<<"$(k -n demo exec deploy/myapp -- cat /app/src/message.js)"
  check "page skaffold: ... so the app still answers with the old text" \
    grep -q "page app" <<<"$(k -n demo exec deploy/myapp -- wget -qO- http://127.0.0.1:3000/)"
  printf "export const message = 'page app';\n" >src/message.js
else
  bad "page skaffold: skaffold dev didn't start (results/page-skaffold.log)"
fi
kill -INT "$sp" 2>/dev/null
wait "$sp" 2>/dev/null

echo "=== the page's Tiltfile"
tilt ci --port 0 >"$DAY/results/page-tilt.log" 2>&1
tilt_rc=$?
check "page tilt: tilt ci fails" test "$tilt_rc" != 0
check "page tilt: ... because the Tiltfile calls docker_build('myapp') twice" \
  grep -qiE "already|duplicate" "$DAY/results/page-tilt.log"
info "page tilt: $(grep -iE 'already|duplicate' "$DAY/results/page-tilt.log" | head -1)"

check "page kind: stop-cluster.sh dev kind deletes the cluster" ./stop-cluster.sh dev kind
fails "page kind: ... and kind-dev is gone" kind get kubeconfig --name dev

# --- k3d ---------------------------------------------------------------------------------------
CTX=k3d-dev PORT=8080
echo "=== the page's start-cluster.sh with k3d (Gateway on 127.0.0.1:8080)"
check "page k3d: start-cluster.sh dev k3d creates the cluster and NGINX Gateway Fabric 2.8.0" \
  ./start-cluster.sh dev k3d
info "page k3d: Kubernetes $(k version -o json 2>/dev/null | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["serverVersion"]["gitVersion"])')"
check "page k3d: 3 nodes" test "$(k get nodes --no-headers | wc -l | tr -d ' ')" = 3
k apply -f test-app.yaml >>"$LOG" 2>&1
if k -n demo wait --for=condition=available --timeout=60s deployment/hello >>"$LOG" 2>&1; then
  ok "page k3d: hello is available within the page's 60s"
  check "page k3d: hello.local answers 200 on 127.0.0.1:8080" wait_code 200 30
  check "page k3d: ... with hello-app's answer" grep -q 'Hello, world!' <<<"$(get)"
else
  bad "page k3d: hello is not available within 60s ($(pod_waiting_reason hello))"
fi
check "page k3d: stop-cluster.sh dev k3d deletes the cluster" ./stop-cluster.sh dev k3d

echo
echo "passed: $pass  failed: $fail"
[ "$fail" -eq 0 ]
