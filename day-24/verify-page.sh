#!/usr/bin/env bash
# Runs the page's own files (page/, unchanged) with the scaffolding in page-app/, and checks what
# they do. About 1½ minutes; creates and deletes its own kind cluster (advent-day24-page).
#
#   insecure    Dockerfile.insecure and nginx.insecure.conf: what the page says is wrong
#   dockerfile  Dockerfile.hardened: build, files, the page's docker run flags, Trivy
#   nginx       nginx.conf: nginx -t, then (without the one unknown directive) headers, header
#               buffers, redirect
#   k8s         hardened-deployment.yaml: namespace, token secret, pod start, NetworkPolicy
#   scripts     security-scan.sh and security-checklist.sh
set -uo pipefail
cd "$(dirname "$0")" || exit 1
export PATH="$PWD/.bin:$PATH"

NGINX=nginx:1.31-alpine@sha256:25a0ee122bb000ec1286aa01f6dd34c8e01fb1a2c730e723398c513093cdc2c8
TRIVY=aquasec/trivy:0.77.0@sha256:6c905f47039ccead7e05e9c452b9a880e02d5a410d7eb6b70fa71fd9f7f54a36
HADOLINT=hadolint/hadolint:v2.17.0@sha256:fcfb13bca1f605f3eb57d6afe57feb3451d1d4cbdfee1d3bdeeb3e7275b0f569
BUSYBOX=busybox:1.37.0@sha256:5b0da975d434fb4475a57a353c505122dffbe8b066b7414a3a4391e20bc41028
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
CLUSTER=advent-day24-page
CTX=kind-$CLUSTER

if [ -t 1 ]; then G=$'\e[32m' R=$'\e[31m' Y=$'\e[33m' N=$'\e[0m'; else G='' R='' Y='' N=''; fi
pass=0 fail=0
ok() { echo "${G}PASS${N} $*"; pass=$((pass + 1)); }
bad() { echo "${R}FAIL${N} $*"; fail=$((fail + 1)); }
info() { echo "${Y}....${N} $*"; }
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
fails() { ! "$@"; }
has() { grep -qi -- "$1" <<<"$2"; }
k() { kubectl --context "$CTX" "$@"; }
trivy_fixable() {  # trivy_fixable IMAGE -> "N fixable HIGH/CRITICAL (packages)"
  docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v day24-trivy-cache:/root/.cache/trivy "$TRIVY" \
    image --quiet --format json "$1" 2>/dev/null |
    jq -r '[.Results[]?.Vulnerabilities[]? | select((.Severity=="HIGH" or .Severity=="CRITICAL") and (.FixedVersion // "") != "")] | "\(length) \([.[].PkgName] | unique | join(","))"'
}

WORK=$(mktemp -d)
cleanup() {
  docker rm -f d24p-insecure-nginx d24p-nginx d24p-backend d24p-app >/dev/null 2>&1
  docker network rm d24p >/dev/null 2>&1
  kind delete cluster --name "$CLUSTER" >/dev/null 2>&1
  docker rmi d24p-insecure d24p-hardened d24p-hardened-nologs myapp:1.0.0 >/dev/null 2>&1
  rm -rf "$WORK"
}
trap cleanup EXIT
info "working in $WORK"

# --- insecure ---------------------------------------------------------------------------------
mkdir -p "$WORK/insecure" && cp page/Dockerfile.insecure "$WORK/insecure/Dockerfile"
if docker build -q -t d24p-insecure "$WORK/insecure" >/dev/null 2>&1; then
  ok "insecure: Dockerfile.insecure builds"
  check "insecure: runs as root" test "$(docker image inspect -f '{{.Config.User}}' d24p-insecure)" = root
  check "insecure: root has a password (password123)" \
    docker run --rm d24p-insecure grep -q '^root:[$]' /etc/shadow
  check "insecure: sshd and sudo are installed" docker run --rm d24p-insecure sh -c 'test -x /usr/sbin/sshd && test -x /usr/bin/sudo'
  check "insecure: EXPOSE 1-65535 declares 65535 ports" \
    test "$(docker image inspect -f '{{len .Config.ExposedPorts}}' d24p-insecure)" = 65535
  read -r n pkgs <<<"$(trivy_fixable d24p-insecure)"
  info "insecure: Trivy: $n fixable HIGH/CRITICAL ($pkgs)"
  hl=$(docker run --rm -i "$HADOLINT" hadolint - <page/Dockerfile.insecure 2>&1)
  info "insecure: hadolint: $(grep -oE 'DL[0-9]+|SC[0-9]+' <<<"$hl" | sort -u | tr '\n' ' ')"
  check "insecure: hadolint finds the :latest tag (DL3007), no --no-install-recommends (DL3015), USER root (DL3002)" \
    test "$(grep -oE 'DL3007|DL3015|DL3002' <<<"$hl" | sort -u | wc -l | tr -d ' ')" = 3
else
  bad "insecure: Dockerfile.insecure builds"
fi

docker network create d24p >/dev/null
docker run -d --name d24p-insecure-nginx --network d24p -p 127.0.0.1:18081:80 \
  -v "$PWD/page/nginx.insecure.conf:/etc/nginx/conf.d/default.conf:ro" \
  -v "$PWD/page-app/html:/usr/share/nginx/html:ro" "$NGINX" >/dev/null
sleep 2
h=$(curl -sS -D - -o /dev/null http://127.0.0.1:18081/)
check "insecure nginx: the Server header shows the version" grep -qiE '^server: nginx/[0-9]' <<<"$h"
check "insecure nginx: CORS for every origin (Access-Control-Allow-Origin: *)" grep -qi '^access-control-allow-origin: \*' <<<"$h"
check "insecure nginx: no security headers" fails grep -qiE '^(x-frame-options|content-security-policy|strict-transport-security):' <<<"$h"
check "insecure nginx: /backup/ lists db-dump.sql" grep -q 'db-dump.sql' <<<"$(curl -sS http://127.0.0.1:18081/backup/)"

# --- dockerfile (hardened) --------------------------------------------------------------------
mkdir -p "$WORK/app" && cp page-app/app/* "$WORK/app/" && cp page/Dockerfile.hardened "$WORK/app/Dockerfile"
out=$(docker build -t d24p-hardened-nologs "$WORK/app" 2>&1); rc=$?
check "dockerfile: without a logs/ directory the build fails at chmod /app/logs" \
  test "$rc" -ne 0 -a -n "$(grep -i "chmod: /app/logs: No such file or directory\|/app/logs.*No such file" <<<"$out")"
mkdir -p "$WORK/app/logs" && touch "$WORK/app/logs/.keep"
out=$(docker build --progress=plain -t d24p-hardened "$WORK/app" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then
  ok "dockerfile: with a logs/ directory it builds"
  check "dockerfile: npm warns that --only=production is deprecated" has "only=production\|--omit=dev\|--include=" "$out"
  # WORKDIR creates /app as root; chmod -R 550 then leaves "others", the app's own user, nothing.
  check "dockerfile: /app belongs to root with mode 550, so the app's user (1001) can't enter it" \
    test "$(docker run --rm --user 0 --entrypoint stat d24p-hardened -c '%u %a' /app)" = "0 550"
  out=$(docker run --rm d24p-hardened 2>&1); rc=$?
  check "dockerfile: so the app doesn't start: Cannot find module '/app/server.js'" \
    test "$rc" -ne 0 -a -n "$(grep "Cannot find module '/app/server.js'" <<<"$out")"
  out=$(docker run --rm --read-only --tmpfs /tmp --tmpfs /app/logs --security-opt=no-new-privileges:true \
    --cap-drop=ALL --cap-add=NET_BIND_SERVICE d24p-hardened 2>&1); rc=$?
  check "dockerfile: ... with the page's docker run flags neither" \
    test "$rc" -ne 0 -a -n "$(grep "Cannot find module" <<<"$out")"
  check "dockerfile: the files inside belong to the app's user (1001), so with /app fixed it could rewrite its code" \
    test "$(docker run --rm --user 0 --entrypoint stat d24p-hardened -c %u /app/server.js)" = 1001
  check "dockerfile: the image has a shell and npm" docker run --rm --entrypoint sh d24p-hardened -c 'command -v npm'
  read -r n pkgs <<<"$(trivy_fixable d24p-hardened)"
  check "dockerfile: Trivy: $n fixable HIGH/CRITICAL ($pkgs), so 'security scans pass' doesn't hold" test "$n" -gt 0
else
  bad "dockerfile: with a logs/ directory it builds"
  tail -5 <<<"$out"
fi

# --- nginx (hardened) -------------------------------------------------------------------------
mkdir -p "$WORK/nginx/ssl"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 -subj /CN=example.com \
  -addext "subjectAltName=DNS:example.com" -keyout "$WORK/nginx/ssl/key.pem" -out "$WORK/nginx/ssl/cert.pem" 2>/dev/null
chmod 644 "$WORK/nginx/ssl/key.pem"
cp page/nginx.conf "$WORK/nginx/nginx.conf"
docker run -d --name d24p-backend --network d24p --network-alias backend "$NGINX" >/dev/null
out=$(docker run --rm --network d24p -v "$WORK/nginx/nginx.conf:/etc/nginx/nginx.conf:ro" -v "$WORK/nginx/ssl:/etc/nginx/ssl:ro" "$NGINX" nginx -t 2>&1)
check "nginx: nginx -t fails: more_clear_headers needs a module the official image doesn't have" has 'unknown directive "more_clear_headers"' "$out"

# The same file without that one line, to see the rest of it work.
grep -v 'more_clear_headers' page/nginx.conf >"$WORK/nginx/nginx-without-more-clear.conf"
out=$(docker run --rm --network d24p -v "$WORK/nginx/nginx-without-more-clear.conf:/etc/nginx/nginx.conf:ro" -v "$WORK/nginx/ssl:/etc/nginx/ssl:ro" "$NGINX" nginx -t 2>&1)
check "nginx: without that line, nginx -t passes" has 'test is successful' "$out"
check "nginx: ... with a warning that 'listen ... http2' is deprecated" has '"listen ... http2" directive is deprecated' "$out"
check "nginx: ... and that OCSP stapling is ignored for this certificate" has 'ssl_stapling" ignored' "$out"
docker run -d --name d24p-nginx --network d24p -p 127.0.0.1:18443:443 -p 127.0.0.1:18080:80 \
  -v "$WORK/nginx/nginx-without-more-clear.conf:/etc/nginx/nginx.conf:ro" -v "$WORK/nginx/ssl:/etc/nginx/ssl:ro" \
  -v "$PWD/page-app/html:/usr/share/nginx/html:ro" "$NGINX" >/dev/null
sleep 2
pc() { curl -sS -m 5 --cacert "$WORK/nginx/ssl/cert.pem" --resolve example.com:18443:127.0.0.1 "$@"; }
h=$(pc -D - -o /dev/null https://example.com:18443/)
info "nginx: response headers: $(grep -iE '^(strict|x-|content-security|referrer|permissions)' <<<"$h" | cut -d: -f1 | tr -d '\r' | tr '\n' ' ')"
check "nginx: HTTPS response has HSTS (set in server {})" grep -qi '^strict-transport-security:' <<<"$h"
check "nginx: ... but none of the six headers from http {}: add_header in server {} replaces them" \
  fails grep -qiE '^(x-frame-options|content-security-policy|x-content-type-options|referrer-policy|permissions-policy|x-xss-protection):' <<<"$h"
COOKIE="Cookie: c=$(head -c 1536 /dev/zero | tr '\0' b)"
check "nginx: a 1.5 KiB cookie gets 400 over HTTP/1.1 (large_client_header_buffers 2 1k)" \
  test "$(pc --http1.1 -o /dev/null -w '%{http_code}' -H "$COOKIE" https://example.com:18443/)" = 400
check "nginx: ... and over HTTP/2, as browsers use it, no response at all (nginx resets the connection)" \
  test "$(pc -o /dev/null -w '%{http_code}' -H "$COOKIE" https://example.com:18443/ 2>/dev/null)" = 000
loc=$(curl -sS -o /dev/null -w '%{redirect_url}' -H 'Host: shop.test' http://127.0.0.1:18080/x)
check "nginx: http:// redirects every host to example.com ($loc)" test "$loc" = "https://example.com/x"

# --- k8s --------------------------------------------------------------------------------------
cat >"$WORK/kind.yaml" <<EOF
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
name: $CLUSTER
nodes:
  - role: control-plane
    image: $NODE_IMAGE
EOF
previous=$(kubectl config current-context 2>/dev/null || true)
kind create cluster --config "$WORK/kind.yaml" --wait 120s >/dev/null 2>&1
if [ -n "$previous" ]; then kubectl config use-context "$previous" >/dev/null; fi
out=$(k apply -f page/hardened-deployment.yaml 2>&1)
check "k8s: apply fails: the namespace production doesn't exist (the page doesn't create it)" has 'namespaces "production" not found' "$out"
k create namespace production >/dev/null
docker tag d24p-hardened myapp:1.0.0 >/dev/null 2>&1 && kind load docker-image --name "$CLUSTER" myapp:1.0.0 >/dev/null 2>&1
check "k8s: with the namespace, apply works" k apply -f page/hardened-deployment.yaml
sleep 5
check "k8s: the token Secret holds a long-lived service account token, despite automountServiceAccountToken: false" \
  test -n "$(k -n production get secret myapp-token -o jsonpath='{.data.token}')"
# A pod that can't start says why in .status.reason (rejected by the kubelet) or in its
# container's waiting reason.
reason() { k -n production get pods -l app=myapp -o json | jq -r '[.items[] | .status.reason // .status.containerStatuses[0]?.state.waiting.reason // empty] | unique | join(" ")'; }
for _ in $(seq 1 30); do r=$(reason); case $r in *AppArmor* | *ErrImagePull* | *ImagePullBackOff*) break ;; esac; sleep 2; done
info "k8s: pods: ${r:-none}, $(k -n production get pods -l app=myapp --no-headers 2>/dev/null | wc -l | tr -d ' ') pods for 3 replicas"
if has AppArmor "$r"; then
  # No AppArmor in the kernel (OrbStack, Docker Desktop): the kubelet rejects each pod, and the
  # ReplicaSet creates the next one, hundreds per minute.
  check "k8s: no pod starts: appArmorProfile RuntimeDefault, and this host has no AppArmor" has AppArmor "$r"
else
  check "k8s: no pod starts: imagePullPolicy Always pulls myapp:1.0.0 from Docker Hub, although the image is on the node" has ImagePull "$r"
fi
k -n production scale deploy myapp --replicas=0 >/dev/null

# The NetworkPolicy applies to every pod labelled app=myapp: a busybox probe with that label.
OV='{"metadata":{"labels":{"app":"myapp"}},"spec":{"containers":[{"name":"p","image":"'"$BUSYBOX"'","command":["sleep","300"]}]}}'
k -n production run netprobe --image="$BUSYBOX" --restart=Never --overrides="$OV" >/dev/null
k -n production wait --for=condition=Ready pod/netprobe --timeout=60s >/dev/null
# kindnet enforces policies for a new pod a moment after it's ready; until then, all is open.
sleep 5
check "k8s: NetworkPolicy: DNS is blocked: kube-system has no label 'name: kube-system'" \
  fails k -n production exec netprobe -- nslookup -timeout=3 kubernetes.default.svc.cluster.local
k label namespace kube-system name=kube-system >/dev/null
sleep 3
check "k8s: ... with that label added, DNS works (control)" k -n production exec netprobe -- nslookup -timeout=3 kubernetes.default.svc.cluster.local
check "k8s: NetworkPolicy: 'Allow external HTTPS' allows no external address (namespaceSelector: {} means pods only)" \
  fails k -n production exec netprobe -- nc -z -w 3 1.1.1.1 443

# --- scripts ----------------------------------------------------------------------------------
mkdir -p "$WORK/scan" && cp page/security-scan.sh "$WORK/scan/"
out=$(cd "$WORK/scan" && PATH=/usr/bin:/bin bash ./security-scan.sh 2>&1); rc=$?
check "security-scan.sh: exits 0 although none of its scanners is installed" test "$rc" -eq 0 -a -n "$(grep 'command not found' <<<"$out")"
check "security-scan.sh: reports 'Default passwords found': its grep finds its own pattern" has "❌ Default passwords found" "$out"
check "security-scan.sh: reports 'World-writable files found' when there are none (find exits 0 anyway)" has "World-writable files found" "$out"

mkdir -p "$WORK/check/k8s" && cp page/security-checklist.sh "$WORK/check/" && cp page/nginx.conf "$WORK/check/" &&
  cp page/hardened-deployment.yaml "$WORK/check/k8s/" && cp page/Dockerfile.hardened "$WORK/check/Dockerfile"
out=$(cd "$WORK/check" && bash ./security-checklist.sh 2>&1); rc=$?
info "security-checklist.sh (hardened files) exits $rc; ❌: $(grep '❌' <<<"$out" | tr -d '\n' | sed 's/❌/ /g')"
check "security-checklist.sh: 'No default credentials' fails on its own grep pattern" has "\[No default credentials\] ❌" "$out"
check "security-checklist.sh: 'Network policy defined' fails: it looks for k8s/networkpolicy.yaml" has "\[Network policy defined\] ❌" "$out"
cp page/Dockerfile.insecure "$WORK/check/Dockerfile"
out=$(cd "$WORK/check" && bash ./security-checklist.sh 2>&1)
check "security-checklist.sh: 'Minimal EXPOSE' passes for EXPOSE 1-65535 (it counts lines)" has "\[Minimal EXPOSE\] ✅" "$out"

echo
echo "passed: $pass  failed: $fail"
[ "$fail" -eq 0 ]
