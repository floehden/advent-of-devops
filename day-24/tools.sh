#!/usr/bin/env bash
# Installs kind v0.33.0 into day-24/.bin, checked against the SHA-256 from its release.
# The scanners (hadolint, gitleaks, Trivy, kubesec, testssl.sh) run as containers pinned by
# digest in scan.sh, so nothing else is installed.
#
#   ./tools.sh
set -euo pipefail
cd "$(dirname "$0")"

KIND=v0.33.0
os=$(uname -s | tr '[:upper:]' '[:lower:]')
case $(uname -m) in
  x86_64 | amd64) arch=amd64 ;;
  arm64 | aarch64) arch=arm64 ;;
  *) echo "unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac
case "$os-$arch" in
  darwin-arm64) want=0c8c7dbe5e23594a198b786c4bc13dacc101fa6196b0cb0b23a1ca44e61f4b4f ;;
  darwin-amd64) want=5a99f26f57246dc9319dd294803313197a0f34d33c525b3ea8b655db5916ece0 ;;
  linux-amd64) want=aee6151561422756b764a4ae28e7f44cda5af5a9eead3cc9985112b1de8d8e0d ;;
  linux-arm64) want=20022bee6cfcd5086cb7234d218e3454e6090022f2a8f55d1fa7fcf42c3867a2 ;;
esac
sha256() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }

if [ -x .bin/kind ] && [ "$(.bin/kind version | awk '{print $2}')" = "$KIND" ]; then
  exit 0
fi
mkdir -p .bin
tmp=$(mktemp)
curl -fsSL --retry 3 -o "$tmp" "https://github.com/kubernetes-sigs/kind/releases/download/$KIND/kind-$os-$arch"
got=$(sha256 "$tmp")
if [ "$got" != "$want" ]; then
  echo "checksum mismatch for kind: want $want, got $got" >&2
  rm -f "$tmp"
  exit 1
fi
install -m 0755 "$tmp" .bin/kind && rm -f "$tmp"
.bin/kind version
