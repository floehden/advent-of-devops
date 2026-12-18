#!/usr/bin/env bash
# Breaks the Day 22 setup on purpose, so verify.sh can show it notices.
#
#   ./mutate.sh no-upstream-policy   # Skaffold and Tilt deploy without the UpstreamSettingsPolicy
#   ./mutate.sh page-sync-dest       # skaffold.yaml syncs to /app/src like the page's config
#   ./mutate.sh open-gateway         # the Gateway accepts routes from every namespace
#   ./mutate.sh no-registry-mirror   # kind nodes lose hosts.toml for localhost:5001
#   ./mutate.sh restore              # undo all of them
#
# File changes are backed up in .mutated/; cluster changes are undone by setup.sh and kubectl.
set -euo pipefail
cd "$(dirname "$0")"
# shellcheck source=env.sh
. ./env.sh

backup() { mkdir -p .mutated; [ -f ".mutated/$(basename "$1")" ] || cp "$1" .mutated/; }
contexts() {
  grep -qx advent-day22 <<<"$(kind get clusters 2>/dev/null)" && echo kind-advent-day22
  k3d cluster get advent-day22 >/dev/null 2>&1 && echo k3d-advent-day22
  return 0
}

case "${1:-}" in
  no-upstream-policy)
    backup k8s/base/kustomization.yaml
    backup Tiltfile
    sed -i.bak '/upstream-policy.yaml/d' k8s/base/kustomization.yaml
    sed -i.bak "s/, 'hello:upstreamsettingspolicy'//" Tiltfile
    rm -f k8s/base/kustomization.yaml.bak Tiltfile.bak
    for c in $(contexts); do kubectl --context "$c" -n dev delete upstreamsettingspolicy hello --ignore-not-found >/dev/null; done
    ;;
  page-sync-dest)
    backup skaffold.yaml
    sed -i.bak 's#^            dest: \.$#            dest: /app/src#' skaffold.yaml && rm -f skaffold.yaml.bak
    ;;
  open-gateway)
    backup platform/gateway.yaml
    python3 -I - platform/gateway.yaml <<'EOF'
import re, sys
p = sys.argv[1]
t = open(p).read()
t = re.sub(r"from: Selector\n\s+selector:\n\s+matchLabels:\n\s+day22.dev/gateway-routes: allowed", "from: All", t)
open(p, "w").write(t)
EOF
    for c in $(contexts); do kubectl --context "$c" apply -f platform/gateway.yaml >/dev/null; done
    ;;
  no-registry-mirror)
    for node in $(kind get nodes --name advent-day22); do
      docker exec "$node" rm -rf /etc/containerd/certs.d/localhost:5001
    done
    ;;
  restore)
    if [ -d .mutated ]; then
      [ -f .mutated/skaffold.yaml ] && cp .mutated/skaffold.yaml skaffold.yaml
      [ -f .mutated/Tiltfile ] && cp .mutated/Tiltfile Tiltfile
      [ -f .mutated/gateway.yaml ] && cp .mutated/gateway.yaml platform/gateway.yaml
      [ -f .mutated/kustomization.yaml ] && cp .mutated/kustomization.yaml k8s/base/kustomization.yaml
      rm -rf .mutated
    fi
    for c in $(contexts); do kubectl --context "$c" apply -f platform/gateway.yaml >/dev/null; done
    grep -qx advent-day22 <<<"$(kind get clusters 2>/dev/null)" && ./setup.sh kind >/dev/null
    ;;
  *)
    sed -n '2,10p' "$0" >&2
    exit 2
    ;;
esac
echo "mutation: ${1}"
