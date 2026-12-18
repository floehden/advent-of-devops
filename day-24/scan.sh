#!/usr/bin/env bash
# The security scans, each one able to fail. About 2½ minutes on an Apple silicon Mac (kubesec and
# testssl.sh only exist for amd64 and run emulated there).
#
#   hadolint    both Dockerfiles, warnings and errors fail
#   gitleaks    the files git would commit from day-24; a control proves it finds the CA key
#   Trivy       both images: no fixable HIGH/CRITICAL; Kubernetes manifests and Dockerfiles: no
#               HIGH/CRITICAL misconfiguration
#   kubesec     both Deployments: no critical finding, score at least KUBESEC_MIN
#   testssl.sh  the running site: no HIGH/CRITICAL finding except the one a local CA can't avoid
#               (no CRL or OCSP address), grade A or better
#   npm audit   the app's dependencies (there are none)
#
# Every scanner runs as a container pinned by digest. Needs the cluster from setup.sh for the
# images and for testssl.sh.
set -uo pipefail
cd "$(dirname "$0")" || exit 1

HADOLINT=hadolint/hadolint:v2.17.0@sha256:fcfb13bca1f605f3eb57d6afe57feb3451d1d4cbdfee1d3bdeeb3e7275b0f569
GITLEAKS=zricethezav/gitleaks:v8.30.1@sha256:c00b6bd0aeb3071cbcb79009cb16a60dd9e0a7c60e2be9ab65d25e6bc8abbb7f
TRIVY=aquasec/trivy:0.77.0@sha256:6c905f47039ccead7e05e9c452b9a880e02d5a410d7eb6b70fa71fd9f7f54a36
KUBESEC=kubesec/kubesec:v2.15.0@sha256:6735b7f3d1c8b3abde5c6e49d260759e90693a70d699f9d44bec9ef4ccc8b995
TESTSSL=drwetter/testssl.sh:3.2@sha256:4d416222ad11e88e16c715e99ebb159a8f535e2f052dd722099e0a3955202e82
NODE=node:24-alpine@sha256:deb5d6677935319519001805859a80efb24b45a7e9e291f574809f3b938eba6f
KUBESEC_MIN=${KUBESEC_MIN:-10}
IMAGES=${IMAGES:-"day24-app:1 day24-web:1"}

if [ -t 1 ]; then G=$'\e[32m' R=$'\e[31m' Y=$'\e[33m' N=$'\e[0m'; else G='' R='' Y='' N=''; fi
pass=0 fail=0
ok() { echo "${G}PASS${N} $*"; pass=$((pass + 1)); }
bad() { echo "${R}FAIL${N} $*"; fail=$((fail + 1)); }
info() { echo "${Y}....${N} $*"; }
indent() { while IFS= read -r line; do echo "       $line"; done; }
mkdir -p results

# --- hadolint ---------------------------------------------------------------------------------
for f in app/Dockerfile web/Dockerfile; do
  out=$(docker run --rm -i "$HADOLINT" hadolint --failure-threshold warning - <"$f" 2>&1); rc=$?
  if [ "$rc" -eq 0 ]; then ok "hadolint: $f${out:+ (info: $(wc -l <<<"$out" | tr -d ' '))}"; else bad "hadolint: $f"; indent <<<"$out"; fi
done

# --- gitleaks ---------------------------------------------------------------------------------
# Scan exactly what git would commit (tracked plus untracked-not-ignored), not .state.
SRC=$(mktemp -d)
trap 'rm -rf "$SRC"' EXIT
git ls-files -co --exclude-standard . | while IFS= read -r f; do
  mkdir -p "$SRC/$(dirname "$f")" && cp "$f" "$SRC/$f"
done
out=$(docker run --rm -v "$SRC:/src:ro" "$GITLEAKS" dir /src --no-banner --redact 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then ok "gitleaks: no secrets in the $(find "$SRC" -type f | wc -l | tr -d ' ') files git would commit"; else bad "gitleaks: secrets in the committed files"; tail -20 <<<"$out" | indent; fi
out=$(docker run --rm -v "$PWD/.state/tls:/src:ro" "$GITLEAKS" dir /src --no-banner --redact 2>&1); rc=$?
if [ "$rc" -ne 0 ]; then ok "gitleaks: finds the CA's private key in .state (control)"; else bad "gitleaks: finds the CA's private key in .state (control)"; fi

# --- Trivy ------------------------------------------------------------------------------------
trivy() { docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v day24-trivy-cache:/root/.cache/trivy -v "$PWD:/src:ro" "$TRIVY" "$@"; }
for img in $IMAGES; do
  json=$(trivy image --quiet --format json "$img" 2>/dev/null)
  summary=$(jq -r '[.Results[]?.Vulnerabilities[]?] | "\(length) findings, \(map(select(.Severity=="HIGH" or .Severity=="CRITICAL")) | length) HIGH/CRITICAL, \(map(select((.Severity=="HIGH" or .Severity=="CRITICAL") and (.FixedVersion // "") != "")) | length) of them fixable"' <<<"$json")
  fixable=$(jq -r '[.Results[]?.Vulnerabilities[]? | select((.Severity=="HIGH" or .Severity=="CRITICAL") and (.FixedVersion // "") != "") | "\(.PkgName) \(.VulnerabilityID)"] | unique | join(", ")' <<<"$json")
  if [ -n "$json" ] && [ -z "$fixable" ]; then ok "trivy: $img: $summary"; else bad "trivy: $img: ${summary:-no result}${fixable:+ ($fixable)}"; fi
done
out=$(trivy config --quiet --severity HIGH,CRITICAL --exit-code 1 \
  --skip-dirs /src/page --skip-dirs /src/page-app --skip-dirs /src/.state --skip-dirs /src/.bin /src 2>&1); rc=$?
targets=$(grep -cE '(Dockerfile|\.yaml) +│ +(dockerfile|kubernetes)' <<<"$out")
if [ "$rc" -eq 0 ]; then ok "trivy: no HIGH/CRITICAL misconfiguration in $targets Dockerfiles and manifests"; else bad "trivy: misconfigurations"; tail -30 <<<"$out" | indent; fi

# --- kubesec ----------------------------------------------------------------------------------
for f in k8s/app.yaml k8s/web.yaml; do
  res=$(docker run --rm --platform linux/amd64 -v "$PWD/k8s:/k8s:ro" "$KUBESEC" scan "/$f" 2>/dev/null | jq -c '.[] | select(.object | startswith("Deployment/"))')
  score=$(jq -r .score <<<"$res"); crit=$(jq -r '[.scoring.critical[]?.id] | join(",")' <<<"$res"); adv=$(jq -r '[.scoring.advise[]?.id] | join(",")' <<<"$res")
  if [ -n "$res" ] && [ -z "$crit" ] && [ "$score" -ge "$KUBESEC_MIN" ]; then
    ok "kubesec: $f: score $score, no critical${adv:+ (advice left: $adv)}"
  else
    bad "kubesec: $f: score ${score:-?}${crit:+, critical: $crit}"
  fi
done

# --- testssl.sh -------------------------------------------------------------------------------
# From inside kind's Docker network, to the node's NodePort, with SNI "localhost" so the name
# in the certificate matches, and the local CA added to testssl's trust stores.
NODE_IP=$(docker inspect -f '{{(index .NetworkSettings.Networks "kind").IPAddress}}' advent-day24-control-plane 2>/dev/null)
# testssl.sh runs as its own user; on Linux it can't write to a directory of ours, so it gets
# a temporary one anyone can write to.
rm -f results/testssl.json
OUT=$(mktemp -d)
chmod 777 "$OUT"
log=$(docker run --rm --platform linux/amd64 --network kind -v "$PWD/.state/tls/ca.crt:/ca.crt:ro" -v "$OUT:/out" \
  "$TESTSSL" --quiet --warnings off --add-ca /ca.crt --ip "$NODE_IP" --jsonfile /out/testssl.json --overwrite \
  https://localhost:30443 2>&1)
cp "$OUT/testssl.json" results/testssl.json 2>/dev/null
rm -rf "$OUT"
if [ -s results/testssl.json ]; then
  grade=$(jq -r '.[] | select(.id=="overall_grade") | .finding' results/testssl.json)
  score=$(jq -r '.[] | select(.id=="final_score") | .finding' results/testssl.json)
  # cert_revocation: a local CA publishes no CRL or OCSP responder; a public CA would.
  high=$(jq -r '[.[] | select((.severity=="HIGH" or .severity=="CRITICAL") and .id != "cert_revocation") | "\(.id): \(.finding)"] | join("; ")' results/testssl.json)
  allowed=$(jq -r '[.[] | select((.severity=="HIGH" or .severity=="CRITICAL") and .id == "cert_revocation") | .id] | join(",")' results/testssl.json)
  if [ -z "$high" ]; then ok "testssl.sh: no HIGH/CRITICAL finding${allowed:+ (allowed: $allowed, a local CA has no CRL/OCSP)}"; else bad "testssl.sh: $high"; fi
  case $grade in A*) ok "testssl.sh: grade $grade (score $score)" ;; *) bad "testssl.sh: grade ${grade:-?} (score ${score:-?})" ;; esac
else
  bad "testssl.sh: no result (is the cluster up?)"
  tail -10 <<<"$log" | indent
fi

# --- npm audit --------------------------------------------------------------------------------
out=$(docker run --rm -v "$PWD/app:/app:ro" -w /app "$NODE" npm audit --omit=dev --audit-level=low 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then ok "npm audit: $(tail -1 <<<"$out")"; else bad "npm audit"; tail -10 <<<"$out" | indent; fi

echo
echo "passed: $pass  failed: $fail"
[ "$fail" -eq 0 ]
