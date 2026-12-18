#!/usr/bin/env bash
# Checks the hardening at runtime, on the cluster setup.sh builds. About 2 minutes.
# scan.sh runs the scanners (hadolint, gitleaks, Trivy, kubesec, testssl.sh, npm audit).
#
#   images      non-root users, no shell, app files read-only for the app, no default token
#   cluster     Pod Security "restricted" enforced; every container non-root, read-only,
#               no capabilities, no privilege escalation; no service account tokens; the admin
#               token is a mounted file, not an environment variable
#   network     from another namespace: web yes, app no; inside production: default deny;
#               from the app's and web's own network namespace: no internet, no Kubernetes API,
#               DNS yes; web -> app yes
#   tls         the certificate verifies against the local CA; TLS 1.2 and 1.3 only; forward-
#               secret AEAD ciphers only; HTTP redirects to HTTPS
#   http        security headers on every kind of response (200, 301, 401, 404, 405, 413,
#               429); no version, no CORS, no directory listing, no dot files; GET and HEAD only;
#               rate limits; large headers still work
#   admin       no token, wrong token: 401; the generated token: 200
set -uo pipefail
cd "$(dirname "$0")" || exit 1
export PATH="$PWD/.bin:$PATH"

CTX=kind-advent-day24
NS=production
BASE=https://localhost:9443
HTTP=http://localhost:9080
BUSYBOX=busybox:1.37.0@sha256:5b0da975d434fb4475a57a353c505122dffbe8b066b7414a3a4391e20bc41028
CA=.state/tls/ca.crt

if [ -t 1 ]; then G=$'\e[32m' R=$'\e[31m' Y=$'\e[33m' N=$'\e[0m'; else G='' R='' Y='' N=''; fi
pass=0 fail=0
ok() { echo "${G}PASS${N} $*"; pass=$((pass + 1)); }
bad() { echo "${R}FAIL${N} $*"; fail=$((fail + 1)); }
info() { echo "${Y}....${N} $*"; }
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
fails() { ! "$@"; }
has() { grep -qi -- "$1" <<<"$2"; }
k() { kubectl --context "$CTX" "$@"; }

# curl against the site: verified with the local CA, localhost pinned to 127.0.0.1.
c() { curl -sS -m 10 --cacert "$CA" --resolve localhost:9443:127.0.0.1 --resolve localhost:9080:127.0.0.1 "$@"; }
code() { c -o /dev/null -w '%{http_code}' "$@"; }

# --- images -----------------------------------------------------------------------------------
check "images: app runs as 65532:65532" test "$(docker image inspect -f '{{.Config.User}}' day24-app:1)" = "65532:65532"
check "images: web runs as 65532:65532" test "$(docker image inspect -f '{{.Config.User}}' day24-web:1)" = "65532:65532"
check "images: app has no shell" fails docker run --rm --entrypoint /bin/sh day24-app:1 -c true
check "images: web has no shell" fails docker run --rm --entrypoint /bin/sh day24-web:1 -c true
check "images: the app can't change its own code (files belong to root)" \
  fails docker run --rm --entrypoint /nodejs/bin/node day24-app:1 -e "require('fs').accessSync('/app/src/server.js', require('fs').constants.W_OK)"
out=$(docker run --rm day24-app:1 2>&1); rc=$?
check "images: without a token file the app refuses to start" test "$rc" -ne 0 -a -n "$(grep 'admin token: cannot read' <<<"$out")"
TOKDIR=$(mktemp -d)
trap 'rm -rf "$TOKDIR"' EXIT
# mktemp -d is mode 700; the app runs as uid 65532 and must be able to read the file, or it
# fails on "cannot read" instead of the length (on Linux; OrbStack's file sharing let it read).
chmod 755 "$TOKDIR"
printf 'password123\n' >"$TOKDIR/admin-token"; chmod 644 "$TOKDIR/admin-token"
out=$(docker run --rm -v "$TOKDIR:/run/secrets/app:ro" day24-app:1 2>&1); rc=$?
check "images: with a short (default-style) token the app refuses to start" test "$rc" -ne 0 -a -n "$(grep 'at least 32 required' <<<"$out")"

# --- cluster ----------------------------------------------------------------------------------
check "cluster: namespace $NS enforces Pod Security 'restricted'" \
  test "$(k get ns "$NS" -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/enforce}')" = restricted
out=$(k -n "$NS" run psa-privileged --image="$BUSYBOX" --dry-run=server --overrides='{"spec":{"containers":[{"name":"p","image":"'"$BUSYBOX"'","securityContext":{"privileged":true}}]}}' 2>&1)
check "cluster: a privileged pod is rejected by the API server" has 'violates PodSecurity "restricted' "$out"
out=$(k -n "$NS" run psa-root --image="$BUSYBOX" --dry-run=server --overrides='{"spec":{"securityContext":{"runAsUser":0,"seccompProfile":{"type":"RuntimeDefault"}},"containers":[{"name":"p","image":"'"$BUSYBOX"'","securityContext":{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]}}}]}}' 2>&1)
check "cluster: a pod running as root is rejected" has 'runAsUser=0' "$out"
# With hostUsers: false, Pod Security admits root; k8s/admission-policy.yaml doesn't.
out=$(k -n "$NS" run psa-root-userns --image="$BUSYBOX" --dry-run=server --overrides='{"spec":{"hostUsers":false,"securityContext":{"runAsUser":0,"seccompProfile":{"type":"RuntimeDefault"}},"containers":[{"name":"p","image":"'"$BUSYBOX"'","securityContext":{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]}}}]}}' 2>&1)
check "cluster: a root pod in its own user namespace is rejected too (admission policy)" has 'require-run-as-non-root' "$out"
# kubectl debug adds containers through their own subresource; the policy covers it too.
ROOT_DBG=$(mktemp)
echo '{"securityContext":{"runAsUser":0,"runAsNonRoot":false}}' >"$ROOT_DBG"
pod=$(k -n "$NS" get pods -l app=app -o json |
  jq -r '[.items[] | select(.status.phase == "Running" and .metadata.deletionTimestamp == null)][0].metadata.name')
out=$(k -n "$NS" debug "$pod" -q --image="$BUSYBOX" --container=root-debug --profile=restricted --custom="$ROOT_DBG" -- sleep 60 2>&1)
rm -f "$ROOT_DBG"
check "cluster: a root debug container (kubectl debug) is rejected (admission policy)" has 'require-run-as-non-root' "$out"

for d in app web; do
  check "cluster: $d has 2 ready replicas" test "$(k -n "$NS" get deploy "$d" -o jsonpath='{.status.readyReplicas}')" = 2
  # Old pods keep running when new ones are rejected or crash; only a finished rollout means
  # the pods run what the Deployment says.
  check "cluster: $d's rollout is complete" k -n "$NS" rollout status "deploy/$d" --timeout=30s
done
PODS=$(k -n "$NS" get pods -l 'app in (app,web)' -o json)
bad_ctx=$(jq -r '.items[] | .metadata.name as $p | .spec as $s | .spec.containers[] |
  select((.securityContext.runAsNonRoot // $s.securityContext.runAsNonRoot) != true
    or .securityContext.readOnlyRootFilesystem != true
    or .securityContext.allowPrivilegeEscalation != false
    or (.securityContext.capabilities.drop // [] | index("ALL")) == null
    or ((.securityContext.capabilities.add // []) | length) > 0
    or ($s.securityContext.seccompProfile.type // "") != "RuntimeDefault") | "\($p)/\(.name)"' <<<"$PODS")
check "cluster: every container: non-root, read-only root, no capabilities, no escalation, seccomp${bad_ctx:+ (not: $bad_ctx)}" test -z "$bad_ctx"
check "cluster: every pod in its own user namespace (hostUsers: false)" \
  test -z "$(jq -r '.items[] | select(.spec.hostUsers != false) | .metadata.name' <<<"$PODS")"
check "cluster: no service account token in any pod" \
  test -z "$(jq -r '.items[] | select(.spec.automountServiceAccountToken != false or ([.spec.volumes[]? | select(.projected.sources[]?.serviceAccountToken)] | length) > 0) | .metadata.name' <<<"$PODS")"
check "cluster: no secret in any environment variable" \
  test -z "$(jq -r '.items[].spec.containers[] | (.env[]? | select(.valueFrom.secretKeyRef)), (.envFrom[]? | select(.secretRef)) | tostring' <<<"$PODS")"
check "cluster: no service links (no other services' addresses in the environment)" \
  test -z "$(jq -r '.items[] | select(.spec.enableServiceLinks != false) | .metadata.name' <<<"$PODS")"
check "cluster: the admin token is mounted read-only as a file" \
  test "$(jq -r '[.items[] | select(.metadata.labels.app == "app") | .spec.containers[0].volumeMounts[] | select(.mountPath == "/run/secrets/app") | .readOnly] | unique | join(",")' <<<"$PODS")" = true

# --- network ----------------------------------------------------------------------------------
# Probes are busybox pods that meet the "restricted" profile themselves.
PROBE_OV='{"spec":{"securityContext":{"runAsNonRoot":true,"runAsUser":65534,"runAsGroup":65534,"seccompProfile":{"type":"RuntimeDefault"}},"containers":[{"name":"p","image":"'"$BUSYBOX"'","command":["sleep","600"],"securityContext":{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]}}}]}}'
start_probe() {  # start_probe NAMESPACE NAME
  k -n "$1" delete pod "$2" --now --ignore-not-found >/dev/null 2>&1
  k -n "$1" run "$2" --image="$BUSYBOX" --restart=Never --overrides="$PROBE_OV" >/dev/null &&
    k -n "$1" wait --for=condition=Ready "pod/$2" --timeout=60s >/dev/null &&
    sleep 5  # kindnet enforces policies for a new pod a moment after it's ready
}
tcp() { k -n "$1" exec "$2" ${3:+-c "$3"} -- nc -z -w 3 "$4" "$5" >/dev/null 2>&1; }
dns() { k -n "$1" exec "$2" ${3:+-c "$3"} -- nslookup -timeout=3 "$4" >/dev/null 2>&1; }

# A probe namespace left from an earlier run may still be terminating.
k delete namespace probe --ignore-not-found --wait=true --timeout=120s >/dev/null 2>&1
k create namespace probe --dry-run=client -o yaml | k apply -f - >/dev/null
k label namespace probe pod-security.kubernetes.io/enforce=restricted --overwrite >/dev/null
start_probe probe outside
check "network: from another namespace, web:8443 answers (control)" tcp probe outside "" web.$NS 8443
check "network: from another namespace, app:3000 is blocked" fails tcp probe outside "" app.$NS 3000
start_probe "$NS" stranger
check "network: inside $NS, a pod without a policy of its own resolves names (control)" dns "$NS" stranger "" app.$NS.svc.cluster.local
check "network: ... but reaches neither app nor web (default deny)" \
  fails sh -c "kubectl --context $CTX -n $NS exec stranger -- nc -z -w 3 app 3000 || kubectl --context $CTX -n $NS exec stranger -- nc -z -w 3 web 8443"

# The app and web images have no tools, so probe from an ephemeral container in their pods:
# same network namespace, same policies.
debug_in() {  # debug_in DEPLOYMENT -> sets POD, DBG
  POD=$(k -n "$NS" get pods -l "app=$1" -o json |
    jq -r '[.items[] | select(.status.phase == "Running" and .metadata.deletionTimestamp == null)][0].metadata.name')
  DBG=probe-$RANDOM
  k -n "$NS" debug "$POD" -q --image="$BUSYBOX" --container="$DBG" --profile=restricted -- sleep 300 >/dev/null 2>&1
  local _
  for _ in $(seq 1 30); do
    [ "$(k -n "$NS" get pod "$POD" -o jsonpath="{.status.ephemeralContainerStatuses[?(@.name==\"$DBG\")].state.running}")" != "" ] && return 0
    sleep 1
  done
  return 1
}
if debug_in app; then
  check "network: the app resolves names (control)" dns "$NS" "$POD" "$DBG" web.$NS.svc.cluster.local
  check "network: the app can't reach the internet (1.1.1.1:443)" fails tcp "$NS" "$POD" "$DBG" 1.1.1.1 443
  check "network: the app can't reach the Kubernetes API" fails tcp "$NS" "$POD" "$DBG" kubernetes.default.svc 443
  check "network: the app can't reach web" fails tcp "$NS" "$POD" "$DBG" web 8443
else
  bad "network: an ephemeral probe container in an app pod"
fi
if debug_in web; then
  check "network: web reaches the app (control)" tcp "$NS" "$POD" "$DBG" app 3000
  check "network: web can't reach the internet (1.1.1.1:443)" fails tcp "$NS" "$POD" "$DBG" 1.1.1.1 443
  check "network: web can't reach the Kubernetes API" fails tcp "$NS" "$POD" "$DBG" kubernetes.default.svc 443
else
  bad "network: an ephemeral probe container in a web pod"
fi

# --- tls --------------------------------------------------------------------------------------
check "tls: the certificate verifies against the local CA, for localhost" c -o /dev/null "$BASE/"
tls() {  # tls ARGS...: handshake succeeds? (client allows everything, so a refusal is the server's)
  grep -q '^New, TLS' <<<"$(openssl s_client -connect 127.0.0.1:9443 -servername localhost "$@" </dev/null 2>/dev/null)"
}
check "tls: TLS 1.3 accepted" tls -tls1_3
check "tls: TLS 1.2 accepted" tls -tls1_2
check "tls: TLS 1.1 refused" fails tls -tls1_1 -cipher 'DEFAULT:@SECLEVEL=0'
check "tls: TLS 1.0 refused" fails tls -tls1 -cipher 'DEFAULT:@SECLEVEL=0'
check "tls: TLS 1.2 with a forward-secret AEAD cipher (ECDHE-ECDSA-AES128-GCM-SHA256) accepted (control)" tls -tls1_2 -cipher ECDHE-ECDSA-AES128-GCM-SHA256
check "tls: TLS 1.2 with CBC and SHA-1 (ECDHE-ECDSA-AES128-SHA) refused" fails tls -tls1_2 -cipher 'ECDHE-ECDSA-AES128-SHA:@SECLEVEL=0'
check "tls: TLS 1.2 with CBC and SHA-256 (ECDHE-ECDSA-AES128-SHA256) refused" fails tls -tls1_2 -cipher ECDHE-ECDSA-AES128-SHA256
check "tls: TLS 1.2 without forward secrecy (AES128-GCM-SHA256) refused" fails tls -tls1_2 -cipher 'AES128-GCM-SHA256:@SECLEVEL=0'
loc=$(c -o /dev/null -w '%{http_code} %{redirect_url}' "$HTTP/some/path?q=1")
check "tls: http:// redirects to https:// ($loc)" test "$loc" = "301 https://localhost/some/path?q=1"

# --- http -------------------------------------------------------------------------------------
HEADERS="strict-transport-security content-security-policy x-content-type-options x-frame-options referrer-policy permissions-policy cross-origin-opener-policy cross-origin-resource-policy"
headers_ok() {  # headers_ok WANT_CODE CURL_ARGS... : status and all security headers
  local want=$1 out status h missing=""
  shift
  out=$(c -o /dev/null -D - "$@")
  status=$(awk 'NR==1{print $2}' <<<"$out")
  for h in $HEADERS; do grep -qi "^$h:" <<<"$out" || missing+=" $h"; done
  LAST="status $status${missing:+, missing:$missing}"
  [ "$status" = "$want" ] && [ -z "$missing" ]
}
for t in "200 $BASE/" "200 $BASE/assets/app.js" "200 $BASE/api/hello" "401 $BASE/api/admin" "404 $BASE/nope" "301 $HTTP/" "405 -X POST $BASE/" "405 -X PUT $BASE/api/hello"; do
  # shellcheck disable=SC2086  # the curl arguments are meant to split
  if headers_ok $t; then ok "http: security headers on ${t#* } (${t%% *})"; else bad "http: security headers on ${t#* } (want ${t%% *}, $LAST)"; fi
done
big=$(head -c 2048 /dev/zero | tr '\0' a)
if headers_ok 413 -X GET --data "$big" "$BASE/"; then ok "http: security headers on a 2 KiB body (413)"; else bad "http: a 2 KiB body gets 413 with headers ($LAST)"; fi

hdrs=$(c -o /dev/null -D - "$BASE/api/hello")
check "http: Server header without a version" grep -qix 'server: nginx.\{0,1\}' <<<"$(grep -i '^server:' <<<"$hdrs" | tr -d '\r')"
check "http: no X-Powered-By, no Access-Control-Allow-Origin" fails grep -qiE '^(x-powered-by|access-control-allow-origin):' <<<"$hdrs"
check "http: no directory listing (/assets/ is 404)" test "$(code "$BASE/assets/")" = 404
for p in /.git/config /.env /.htaccess /index.html.bak /nginx.conf; do
  check "http: $p is 404" test "$(code "$BASE$p")" = 404
done
check "http: TRACE is refused (405)" test "$(code -X TRACE "$BASE/")" = 405
check "http: a 6 KiB cookie still works (200)" test "$(code -H "Cookie: c=$(head -c 6144 /dev/zero | tr '\0' b)" "$BASE/")" = 200

# Rate limit: /api/ allows 5 requests/s with a burst of 10 per client.
# Keep asking until the first 429, and check that response's headers.
sent=0 limited=""
while [ "$sent" -lt 60 ]; do
  sent=$((sent + 1))
  if headers_ok 429 "$BASE/api/hello"; then limited=yes; break; fi
  case $LAST in "status 429"*) limited=missing; break ;; esac
done
info "http: the first 429 came with request $sent to /api/hello"
check "http: /api/ is rate limited (429 after the burst)" test -n "$limited"
if [ "$limited" = yes ]; then ok "http: security headers on 429"; else bad "http: security headers on 429 ($LAST)"; fi
sleep 3

# --- admin ------------------------------------------------------------------------------------
check "admin: no token: 401" test "$(code "$BASE/api/admin")" = 401
check "admin: a default-style token (password123): 401" test "$(code -H 'Authorization: Bearer password123' "$BASE/api/admin")" = 401
check "admin: the generated token: 200" test "$(code -H "Authorization: Bearer $(cat .state/admin-token)" "$BASE/api/admin")" = 200

# --- clean up ---------------------------------------------------------------------------------
k delete namespace probe --wait=true --timeout=120s >/dev/null 2>&1
k -n "$NS" delete pod stranger --now --ignore-not-found >/dev/null 2>&1
# Ephemeral containers can't be removed from a pod; new pods drop them.
k -n "$NS" rollout restart deploy/app deploy/web >/dev/null 2>&1
k -n "$NS" rollout status deploy/app --timeout=120s >/dev/null 2>&1
k -n "$NS" rollout status deploy/web --timeout=120s >/dev/null 2>&1

echo
echo "passed: $pass  failed: $fail"
[ "$fail" -eq 0 ]
