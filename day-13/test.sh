#!/usr/bin/env bash
# Tests for Day 13: the scan passes the fixed code and fails the vulnerable code for the right
# reasons, the page's validation commands, the fixed image at runtime, and mutation tests: break
# one thing in a copy of the fixed code and check that the matching gate fails.
#
#   ./test.sh                          # builds both images, about 4 minutes
#   REPORTS=security-reports ./test.sh # keep every scan's reports there (CI uploads them)
set -euo pipefail
cd "$(dirname "$0")"

pass() { printf '  \033[32mPASS\033[0m %s\n' "$*"; PASSED=$((PASSED + 1)); }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$*"; exit 1; }
check() { local what=$1; shift; if "$@"; then pass "$what"; else fail "$what"; fi; }
PASSED=0

FIXED_IMAGE=day13-fixed:1.0.0
VULN_IMAGE=day13-vulnerable:1.0.0
tmp=$(mktemp -d)
cid=
cleanup() { [ -z "$cid" ] || docker rm -f "$cid" >/dev/null 2>&1; rm -rf "$tmp"; }
trap cleanup EXIT

reports=${REPORTS:-$tmp}
mkdir -p "$reports"
reports=$(cd "$reports" && pwd)
# scan <name> <args...>: runs security-scan.sh into $reports/<name>, keeps its exit code and output
scan() {
  local name=$1; shift
  SCAN_RC=0
  ./security-scan.sh --out "$reports/$name" "$@" >"$reports/$name.log" 2>&1 || SCAN_RC=$?
  SUMMARY=$reports/$name/summary.md
}
# step_row <step> <tool> <result>
step_row() { grep -Eq "^\| $1 \| $2 \| .* \| [^|]*$3 \|$" "$SUMMARY"; }
rc_is() { [ "$SCAN_RC" = "$1" ]; }
quiet() { "$@" >/dev/null 2>&1; }

echo "Build"
check "fixed image builds" quiet docker build -q -t "$FIXED_IMAGE" fixed
check "vulnerable image builds (the page's Dockerfile, unchanged)" quiet docker build -q -t "$VULN_IMAGE" vulnerable

echo "Scan: fixed"
scan fixed --dir fixed "$FIXED_IMAGE"
check "exit 0, all gates passed" rc_is 0
check "no row failed or errored" test -z "$(grep -E '❌|⚠️' "$SUMMARY" || true)"
check "image: Trivy and Grype gates pass" test "$(step_row image Trivy pass && step_row image Grype pass && echo y)" = y
check "Grype: no CRITICAL; its HIGH findings have no fix yet (busybox)" \
  test "$(jq '[.matches[] | select(.vulnerability.severity == "Critical" or (.vulnerability.severity == "High" and .vulnerability.fix.state == "fixed"))] | length' "$reports/fixed/image-grype.json")" = 0
check "SBOM lists express 5.3.0" test "$(jq -r '.components[] | select(.name == "express") | .version' "$reports/fixed/sbom.cdx.json")" = 5.3.0
check "tofu test: 3 passed" grep -q '3 passed, 0 failed' "$reports/fixed/terraform-test.txt"
check "Checkov evaluated the Day 7 module's resources too (28 resources)" \
  grep -Eq '^\| terraform \| Checkov \| 0 failed, [0-9]+ passed, [0-9]+ skipped \(28 resources\)' "$SUMMARY"
check "SARIF reports for code scanning" test "$(find "$reports/fixed" -name "*.sarif" | wc -l | tr -d ' ')" = 5
check "SARIF: the 9 skipped Checkov checks aren't results (code scanning would open alerts)" \
  test "$(jq '[.runs[].results[]] | length' "$reports/fixed/checkov.sarif")" = 0

echo "Scan: vulnerable"
scan vulnerable --dir vulnerable "$VULN_IMAGE"
check "exit 1, gates failed" rc_is 1
crit=$(jq '[.Results[]?.Vulnerabilities[]? | select(.Severity == "CRITICAL")] | length' "$reports/vulnerable/image-trivy.json")
check "image: $crit CRITICAL vulnerabilities (the page's output says 3)" test "$crit" -gt 3
check "image: Debian 10 is end of life" grep -q 'debian 10.13, END OF LIFE' "$SUMMARY"
check "image config alone shows both ENV secrets (DS-0031): no Dockerfile needed" \
  test "$(jq '[.Results[] | select(.Class == "config") | .Misconfigurations[]? | select(.ID == "DS-0031")] | length' "$reports/vulnerable/image-trivy.json")" = 2
check "COPY . . without .dockerignore put the Dockerfile and the Terraform code into the image" \
  quiet docker run --rm "$VULN_IMAGE" ls /app/Dockerfile /app/terraform/vulnerable.tf
grype_node=$(jq '[.matches[] | select(.artifact.name == "node")] | length' "$reports/vulnerable/image-grype.json")
trivy_node=$(jq '[.Results[]?.Vulnerabilities[]? | select(.PkgName == "node" or .PkgName == "nodejs")] | length' "$reports/vulnerable/image-trivy.json")
check "node 14.21.3 itself (a binary, not a package): Grype $grype_node vulnerabilities, Trivy $trivy_node" \
  test "$grype_node" -gt 0 -a "$trivy_node" = 0
check "npm audit: 5 high (express 4.17.1 and lodash 4.17.15)" grep -q '^| deps | npm audit | C0 H5 ' "$SUMMARY"
check "Terraform: world-open security group and public database (Trivy)" \
  test "$(jq -r '[.Results[].Misconfigurations[]? | select(.ID == "AWS-0107" or .ID == "AWS-0180") | .ID] | sort | join(",")' "$reports/vulnerable/terraform-trivy.json")" = AWS-0107,AWS-0180
check "Terraform: hardcoded password found by gitleaks and Checkov, not by Trivy's secret scan" \
  test "$(jq '[.[] | select(.RuleID == "hashicorp-tf-password")] | length' "$reports/vulnerable/secrets-gitleaks.json")/$(jq '[.[] | select(.check_type == "secrets") | .results.failed_checks[] | select(.file_path | endswith(".tf"))] | length' "$reports/vulnerable/checkov.json")/$(jq '[.Results[]?.Secrets[]?] | length' "$reports/vulnerable/secrets-trivy.json")" = 1/1/0
sarif_paths() { jq -r '.runs[].results[].locations[].physicalLocation.artifactLocation.uri' "$reports"/vulnerable/{checkov,dockerfile-trivy,terraform-trivy,k8s-trivy}.sarif | sort -u; }
check "SARIF: file paths relative to the repository root (day-13/vulnerable/...)" \
  test "$(sarif_paths | grep -vc '^day-13/vulnerable/' || true)/$(sarif_paths | wc -l | tr -d ' ')" = 0/3
check "Kubernetes: literal secrets in env found only by the custom gitleaks rule" \
  test "$(jq '[.[] | select(.RuleID == "k8s-env-literal-secret")] | length' "$reports/vulnerable/secrets-gitleaks.json")" = 2

echo "The page's validation commands"
check "1. trivy image --exit-code 1 --severity CRITICAL: exit 0 for the fixed image" \
  quiet trivy image -q --exit-code 1 --severity CRITICAL "$FIXED_IMAGE"
check "   ... and exit 1 for the vulnerable one" \
  test "$(trivy image -q --exit-code 1 --severity CRITICAL "$VULN_IMAGE" >/dev/null 2>&1; echo $?)" = 1
check "2. trivy config Dockerfile --severity HIGH,CRITICAL --exit-code 1: exit 0" \
  quiet trivy config -q --severity HIGH,CRITICAL --exit-code 1 fixed/Dockerfile
# Without a Prisma Cloud API key Checkov has no severities: "--check CRITICAL,HIGH" selects no
# check at all and reports success, even for the vulnerable Terraform.
checkov_by_severity() {
  local json
  if type -P checkov >/dev/null 2>&1; then
    json=$(checkov -d vulnerable/terraform --check CRITICAL,HIGH -o json 2>/dev/null) || return 1
  else
    json=$(uvx -q checkov==3.4.14 -d vulnerable/terraform --check CRITICAL,HIGH -o json 2>/dev/null) || return 1
  fi
  [ "$(jq -r '"\(.passed)/\(.failed)"' <<<"$json")" = 0/0 ]
}
check "3. checkov --check CRITICAL,HIGH: 0 checks run, exit 0, even on the vulnerable Terraform" checkov_by_severity
check "4. no secret in the fixed code (gitleaks with the custom rule, Trivy, Checkov)" \
  test "$(grep -E '^\| secrets ' "$reports/fixed/summary.md" | grep -c '✅ pass')" = 3
check "5. docker inspect: User is 10001:10001" test "$(docker inspect "$FIXED_IMAGE" | jq -r '.[0].Config.User')" = 10001:10001
# // "": the field is "" with Docker Desktop and missing (null) with the Docker on GitHub's runners.
check "   ... and empty for the vulnerable image (root)" test -z "$(docker inspect "$VULN_IMAGE" | jq -r '.[0].Config.User // ""')"
check "6. npm audit: 0 vulnerabilities" grep -q '^| deps | npm audit | C0 H0 M0 L0 ' "$reports/fixed/summary.md"

echo "The fixed image at runtime"
printf 'k3y-for-tests' >"$tmp/api-key"
chmod 644 "$tmp/api-key"
cid=$(docker run -d --read-only --cap-drop ALL --security-opt no-new-privileges \
  -v "$tmp/api-key:/run/secrets/app/api-key:ro" -e API_KEY_FILE=/run/secrets/app/api-key -p 127.0.0.1::3000 "$FIXED_IMAGE")
port=$(docker port "$cid" 3000 | head -1 | sed 's/.*://')
for _ in $(seq 1 20); do curl -fs "localhost:$port/health" >/dev/null 2>&1 && break; sleep 0.5; done
healthy() {
  local got
  got=$(curl -s "localhost:$port/health" || true)
  [ "$got" = '{"status":"healthy"}' ] && return 0
  echo "    got '$got' on port $port; container: $(docker inspect "$cid" --format '{{.State.Status}} {{.State.ExitCode}}')" >&2
  docker logs "$cid" 2>&1 | tail -5 | sed 's/^/    /' >&2
  return 1
}
check "starts with a read-only root filesystem and no capabilities: /health" healthy
check "runs as uid 10001" test "$(docker exec "$cid" id -u)" = 10001
check "npm isn't in the image" test "$(docker exec "$cid" sh -c 'command -v npm || echo none')" = none
check "API key from a file: 401 without it, 200 with it" \
  test "$(curl -s -o /dev/null -w '%{http_code}' "localhost:$port/api/admin")/$(curl -s -o /dev/null -w '%{http_code}' -H 'X-API-Key: k3y-for-tests' "localhost:$port/api/admin")" = 401/200
check "\"__proto__\" in the request body is ignored" \
  test "$(curl -s -X POST -H 'Content-Type: application/json' -d '{"theme":"dark","__proto__":{"admin":true}}' "localhost:$port/api/settings")" = '{"theme":"dark"}'
start=$(date +%s)
docker stop "$cid" >/dev/null
check "docker stop: exits 0 within 2 s (SIGTERM handled)" \
  test "$(docker inspect "$cid" --format '{{.State.ExitCode}}')" = 0 -a $(($(date +%s) - start)) -le 2

echo "Mutation tests: break one thing, the matching gate must fail"
# A copy of the fixed code next to a copy of the Day 7 module (Terraform refers to it by path).
mutant() {
  rm -rf "$tmp/m"
  mkdir -p "$tmp/m/day-13" "$tmp/m/day-07"
  (cd fixed && tar --exclude .terraform -cf - .) | (mkdir -p "$tmp/m/day-13/fixed" && cd "$tmp/m/day-13/fixed" && tar -xf -)
  cp -R ../day-07/terraform-aws-s3-bucket "$tmp/m/day-07/"
  rm -rf "$tmp/m/day-07/terraform-aws-s3-bucket/.terraform"
  M=$tmp/m/day-13/fixed
}
export TF_PLUGIN_CACHE_DIR="$tmp/plugin-cache"
mkdir -p "$TF_PLUGIN_CACHE_DIR"
# perl, not sed: BSD sed (macOS) doesn't understand \n in a replacement.
edit() { perl -pi -e "$2" "$1"; }

mutant
edit "$M/Dockerfile" 's|^ENV NODE_ENV=production|ENV NODE_ENV=production API_KEY=super-secret-key-12345|'
scan m-env --dir "$M" --steps dockerfile
check "ENV API_KEY=... in the Dockerfile: Trivy (DS-0031) and hadolint (DL3064) fail" \
  test "$(step_row dockerfile Trivy fail && step_row dockerfile hadolint fail && grep -c 'DS-0031' "$SUMMARY")" = 1

mutant
edit "$M/terraform/main.tf" 's/publicly_accessible    = false/publicly_accessible    = true/'
scan m-public --dir "$M" --steps terraform
check "publicly_accessible = true: Trivy, Checkov and tofu test fail" \
  test "$(step_row terraform Trivy fail && step_row terraform Checkov fail && step_row terraform 'tofu test' fail && echo y)" = y

mutant
# shellcheck disable=SC2016 # $_ is perl's, not the shell's
edit "$M/terraform/main.tf" '$_ = "" if /kms_key_arn = aws_kms_key.main.arn/'
scan m-kms --dir "$M" --steps terraform
check "data bucket without its KMS key: only tofu test notices (Trivy and Checkov pass)" \
  test "$(step_row terraform Trivy pass && step_row terraform Checkov pass && step_row terraform 'tofu test' fail && echo y)" = y

mutant
edit "$M/terraform/main.tf" 's|"../../../day-07/terraform-aws-s3-bucket"|"../../../day-07/terraform-aws-s3-bucket-typo"|'
scan m-path --dir "$M" --steps terraform
check "module path that doesn't exist: tofu validate fails, Trivy and Checkov skip the module and pass" \
  test "$(step_row terraform 'tofu validate' fail && step_row terraform Trivy pass && step_row terraform Checkov pass && echo y)" = y

mutant
edit "$M/k8s/deployment.yaml" 's|after the image is pushed and scanned|after the image is pushed and scanned (note: a colon)|'
scan m-yaml --dir "$M" --steps k8s
check "invalid YAML in the deployment: kubeconform fails, Trivy and Checkov skip the file and pass" \
  test "$(step_row k8s kubeconform fail && step_row k8s Trivy pass && step_row k8s Checkov pass && echo y)" = y

mutant
edit "$M/k8s/deployment.yaml" 's|allowPrivilegeEscalation: false|allowPrivilegeEscalation: false\n            privileged: true|'
scan m-priv --dir "$M" --steps k8s
check "privileged: true: Trivy and Checkov fail" test "$(step_row k8s Trivy fail && step_row k8s Checkov fail && echo y)" = y

mutant
edit "$M/k8s/deployment.yaml" 's|name: DB_PASSWORD_FILE|name: DB_PASSWORD|; s|value: /run/secrets/app/db-password|value: password123|'
scan m-k8s-secret --dir "$M" --steps k8s,secrets
check "a literal DB_PASSWORD in the env: only the custom gitleaks rule fails" \
  test "$(step_row secrets gitleaks fail && step_row k8s Trivy pass && step_row k8s Checkov pass && echo y)" = y

printf '\nAll %d tests passed.\n' "$PASSED"
