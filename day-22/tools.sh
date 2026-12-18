#!/usr/bin/env bash
# Installs pinned versions of the Day 22 CLIs into day-22/.bin, each checked against a SHA-256
# from this file. setup.sh, verify.sh and compare.sh put .bin first in PATH, so a different
# version installed elsewhere on the machine doesn't change the result. env.sh sets that up.
#
#   ./tools.sh          # install what is missing or has the wrong version
#   ./tools.sh --print  # show the versions in use
#
# Needs curl, tar and shasum or sha256sum. kubectl, helm and docker come from the machine.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .bin
# shellcheck source=env.sh
. ./env.sh

KIND=v0.33.0
K3D=v5.9.0
MINIKUBE=v1.39.0
SKAFFOLD=v2.26.0
TILT=0.38.0

os=$(uname -s | tr '[:upper:]' '[:lower:]')
case $(uname -m) in
  x86_64 | amd64) arch=amd64 ;;
  arm64 | aarch64) arch=arm64 ;;
  *) echo "unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac
plat=$os-$arch

# sha256 per tool and platform, from the release's own checksum files.
sum() {
  case "$1:$plat" in
    kind:darwin-arm64) echo 0c8c7dbe5e23594a198b786c4bc13dacc101fa6196b0cb0b23a1ca44e61f4b4f ;;
    kind:darwin-amd64) echo 5a99f26f57246dc9319dd294803313197a0f34d33c525b3ea8b655db5916ece0 ;;
    kind:linux-amd64) echo aee6151561422756b764a4ae28e7f44cda5af5a9eead3cc9985112b1de8d8e0d ;;
    kind:linux-arm64) echo 20022bee6cfcd5086cb7234d218e3454e6090022f2a8f55d1fa7fcf42c3867a2 ;;
    k3d:darwin-arm64) echo fe106541d5d0a3f18debcd4d432a16f8c0ce3e6ddc06f8fbb6f696a122313e00 ;;
    k3d:darwin-amd64) echo b4aabc37534f95b9c764e7823f2df923f50d57600837aa60a06266cce47db732 ;;
    k3d:linux-amd64) echo 06d8f25bc3a971c4eb29e0ff08429b180402db0f4dec838c9eac427e296800a0 ;;
    k3d:linux-arm64) echo 03cde5cf23e6e8e67de5a039ecf26e5b85aca82fba3e5d13dadf904cd218a250 ;;
    minikube:darwin-arm64) echo 78ad8f2f3b35a81e9c2501b1a65961c1521aa4c76fbbe1b5409053db49e29bcd ;;
    minikube:darwin-amd64) echo 12247c653b6f1b58ac7bb634f6d1e31a1d33f7c63a6f99cbdaef160de15d2175 ;;
    minikube:linux-amd64) echo b738496da01be06bbaf80c688f57ce25acd3849fbb518155f3a88e03ef555aa4 ;;
    minikube:linux-arm64) echo 202f331cb677761c5aec81c58472d16d65707358b9f66226210be3fe3275b1c3 ;;
    skaffold:darwin-arm64) echo b366eceeee29646c92949a5609461360cce25b6c1ec99e0a2100d38e2e4fb743 ;;
    skaffold:darwin-amd64) echo 8d8143c2bc525e468e2746b865f157d1593d042c5a892f9f4a998969e6d95a66 ;;
    skaffold:linux-amd64) echo 29ddc9e660d7a244ed8e896391720c0c9ffb30c8a388df0714ff868f58597f8e ;;
    skaffold:linux-arm64) echo 3c5cef74dc734cef7571123d15dab354fa903616ef2af38f451165e885ad942d ;;
    tilt:darwin-arm64) echo 593af4077e82f6bebdce0a4ab2aef6b809f1c4103993b6b0bd561b013be6b7e3 ;;
    tilt:darwin-amd64) echo e27349c32b302988245bf3ab75682566cd1cd51eaa6b2dd507220040e30be1ca ;;
    tilt:linux-amd64) echo 678bb3fbe9fe4ce6a62f67fd7c560cdc661b324a72e82cfd57e2e9b20ff03261 ;;
    tilt:linux-arm64) echo 73d77eb5f1a3e7677006c2e624c0373585840d306c4c0f84d5d054c174306952 ;;
    *) echo "no checksum for $1 on $plat" >&2; return 1 ;;
  esac
}

sha256() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }

fetch() { # tool url
  local tmp want got
  tmp=$(mktemp)
  curl -fsSL --retry 3 -o "$tmp" "$2"
  want=$(sum "$1")
  got=$(sha256 "$tmp")
  if [ "$want" != "$got" ]; then
    echo "checksum mismatch for $1: want $want, got $got" >&2
    rm -f "$tmp"
    exit 1
  fi
  echo "$tmp"
}

# Prints the installed version of a tool in .bin, or nothing.
have() {
  [ -x ".bin/$1" ] || return 0
  case $1 in
    kind) .bin/kind version | awk '{print $2}' ;;
    k3d) .bin/k3d version | awk 'NR==1{print $3}' ;;
    minikube) .bin/minikube version --short ;;
    skaffold) .bin/skaffold version ;;
    tilt) .bin/tilt version | sed -E 's/^v([0-9.]+),.*/\1/' ;;
  esac
}

if [ "${1:-}" = --print ]; then
  for t in kind k3d minikube skaffold tilt; do printf '%-9s %s\n' "$t" "$(have "$t")"; done
  exit 0
fi

mkdir -p .bin
gh=https://github.com

if [ "$(have kind)" != "$KIND" ]; then
  f=$(fetch kind "$gh/kubernetes-sigs/kind/releases/download/$KIND/kind-$plat")
  install -m 0755 "$f" .bin/kind && rm -f "$f"
fi
if [ "$(have k3d)" != "$K3D" ]; then
  f=$(fetch k3d "$gh/k3d-io/k3d/releases/download/$K3D/k3d-$plat")
  install -m 0755 "$f" .bin/k3d && rm -f "$f"
fi
if [ "$(have minikube)" != "$MINIKUBE" ]; then
  f=$(fetch minikube "$gh/kubernetes/minikube/releases/download/$MINIKUBE/minikube-$plat")
  install -m 0755 "$f" .bin/minikube && rm -f "$f"
fi
if [ "$(have skaffold)" != "$SKAFFOLD" ]; then
  f=$(fetch skaffold "$gh/GoogleContainerTools/skaffold/releases/download/$SKAFFOLD/skaffold-$plat")
  install -m 0755 "$f" .bin/skaffold && rm -f "$f"
fi
if [ "$(have tilt)" != "$TILT" ]; then
  case $os in darwin) tos=mac ;; *) tos=linux ;; esac
  case $arch in amd64) tarch=x86_64 ;; *) tarch=arm64 ;; esac
  f=$(fetch tilt "$gh/tilt-dev/tilt/releases/download/v$TILT/tilt.$TILT.$tos.$tarch.tar.gz")
  tar -xzf "$f" -C .bin tilt && rm -f "$f"
fi

for t in kind k3d minikube skaffold tilt; do printf '%-9s %s\n' "$t" "$(have "$t")"; done
