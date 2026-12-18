#!/usr/bin/env bash
# Day 24: a kind cluster with the hardened app, or tear it down.
#
#   ./setup.sh        kind (pinned), cluster, local CA and server certificate, admin token,
#                     both images, the manifests; waits until both Deployments are ready
#   ./setup.sh down   delete the cluster (the CA, certificate and token in .state stay)
#
# Open https://localhost:9443 with the CA in .state/tls/ca.crt, for example:
#   curl --cacert .state/tls/ca.crt https://localhost:9443/api/hello
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$PWD/.bin:$PATH"

CLUSTER=advent-day24
CTX=kind-$CLUSTER
k() { kubectl --context "$CTX" "$@"; }

if [ "${1:-}" = down ]; then
  kind delete cluster --name "$CLUSTER"
  exit 0
fi

./tools.sh >/dev/null

# kind create cluster switches your current kubectl context; switch it back afterwards.
if ! grep -qx "$CLUSTER" <<<"$(kind get clusters 2>/dev/null)"; then
  previous=$(kubectl config current-context 2>/dev/null || true)
  kind create cluster --config kind-config.yaml --wait 120s
  if [ -n "$previous" ]; then kubectl config use-context "$previous" >/dev/null; fi
fi

# Pods with hostUsers: false mount a new sysfs inside their user namespace, and the kernel only
# allows that if nothing in the node's /sys is covered by another mount. On hosts with DMI data
# (most Linux machines, GitHub's runners) kind mounts its own product_name and product_uuid over
# the files in /sys/devices/virtual/dmi/id, and every such pod fails with "error mounting sysfs:
# operation not permitted". They only give each node a unique id for joining the cluster.
for node in $(kind get nodes --name "$CLUSTER"); do
  docker exec "$node" sh -c 'for f in /sys/devices/virtual/dmi/id/product_name /sys/devices/virtual/dmi/id/product_uuid; do
    while umount "$f" 2>/dev/null; do :; done
  done'
done

# --- secrets: generated here, kept in .state (ignored by git), never in the manifests --------
mkdir -p .state/tls
chmod 700 .state
if [ ! -s .state/tls/ca.crt ]; then
  # A local CA (ECDSA P-256, 1 year) and a server certificate it signs (90 days) for the names
  # the site is reached by: from your machine and from inside the cluster.
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 365 \
    -subj "/CN=Day 24 local CA" -keyout .state/tls/ca.key -out .state/tls/ca.crt \
    -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" 2>/dev/null
  openssl req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
    -subj "/CN=localhost" -keyout .state/tls/tls.key -out .state/tls/tls.csr 2>/dev/null
  printf '%s\n' "basicConstraints=critical,CA:FALSE" "keyUsage=critical,digitalSignature" \
    "extendedKeyUsage=serverAuth" \
    "subjectAltName=DNS:localhost,IP:127.0.0.1,DNS:web,DNS:web.production,DNS:web.production.svc" \
    >.state/tls/ext.cnf
  openssl x509 -req -in .state/tls/tls.csr -CA .state/tls/ca.crt -CAkey .state/tls/ca.key \
    -CAcreateserial -days 90 -sha256 -extfile .state/tls/ext.cnf -out .state/tls/tls.crt 2>/dev/null
  rm -f .state/tls/tls.csr .state/tls/ext.cnf .state/tls/ca.srl
  chmod 600 .state/tls/*.key
  echo "created a local CA and a server certificate in .state/tls"
fi
if [ ! -s .state/admin-token ]; then
  (umask 077 && head -c 48 /dev/urandom | base64 | tr -d '/+=\n' >.state/admin-token)
  echo "created .state/admin-token"
fi

# --- images -------------------------------------------------------------------------------------
docker build -q -t day24-app:1 app >/dev/null
docker build -q -t day24-web:1 web >/dev/null
kind load docker-image --name "$CLUSTER" day24-app:1 day24-web:1 >/dev/null

# --- manifests ----------------------------------------------------------------------------------
k apply -f k8s/namespace.yaml -f k8s/admission-policy.yaml >/dev/null
k -n production create secret tls web-tls --cert .state/tls/tls.crt --key .state/tls/tls.key \
  --dry-run=client -o yaml | k apply -f - >/dev/null
k -n production create secret generic app-admin-token --from-file=admin-token=.state/admin-token \
  --dry-run=client -o yaml | k apply -f - >/dev/null
k apply -f k8s/networkpolicies.yaml -f k8s/app.yaml -f k8s/web.yaml >/dev/null
# New images under the same tag: restart, so the pods run what was just built.
k -n production rollout restart deploy/app deploy/web >/dev/null
k -n production rollout status deploy/app --timeout=120s
k -n production rollout status deploy/web --timeout=120s
echo "open https://localhost:9443 (CA: .state/tls/ca.crt)"
