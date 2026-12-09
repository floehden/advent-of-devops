#!/usr/bin/env bash
# Scans a container image and the code next to it (Dockerfile, npm lock file, Terraform,
# Kubernetes manifests, secrets), writes the reports and a summary to an output directory, and
# fails if a gate is violated.
#
#   ./security-scan.sh [options] [IMAGE]
#
#   ./security-scan.sh --dir fixed day13-fixed:1.0.0           # everything
#   ./security-scan.sh --dir fixed --steps terraform,k8s        # only these steps, no image
#
# Options:
#   --dir DIR       code to scan (default .): DIR/Dockerfile, DIR/package-lock.json,
#                   DIR/terraform/, DIR/k8s/; a step whose input doesn't exist is reported as skipped
#   --out DIR       reports (default security-reports)
#   --steps LIST    comma-separated: image,deps,dockerfile,terraform,k8s,secrets (default: all;
#                   image needs IMAGE)
#   -h, --help
#
# Exit code: 0 all gates passed, 1 a gate failed, 2 a tool failed or is missing (a scanner that
# crashed or couldn't read its input must not look like a clean result).
#
# Gates (see README.md for why each one exists):
#   image       no CRITICAL (Trivy, Grype); no HIGH with a fix available (Trivy); no HIGH/CRITICAL
#               misconfiguration or secret in the image config (ENV, USER)
#   deps        npm audit: no high or critical advisory in production dependencies
#   dockerfile  hadolint: no warning or error; Trivy: no HIGH/CRITICAL; Checkov: no failed check
#   terraform   tofu validate and tofu test pass; Trivy: no HIGH/CRITICAL; Checkov: no failed check
#   k8s         kubeconform: valid and at least one resource; Trivy: no HIGH/CRITICAL; Checkov: none failed
#   secrets     gitleaks, Trivy and Checkov find no secret
set -euo pipefail

TRIVY_VERSION=0.77.0      # local binary, checked
GRYPE_IMAGE=anchore/grype:v0.122.1
HADOLINT_IMAGE=hadolint/hadolint:v2.16.1
GITLEAKS_IMAGE=zricethezav/gitleaks:v8.30.1
CHECKOV_VERSION=3.4.14    # local, or run with uvx / pipx at this version

here=$(cd "$(dirname "$0")" && pwd)
usage() { sed -n '2,/^set -euo/{/^set -euo/d;s/^# \{0,1\}//;p;}' "$0"; }

dir=. out=security-reports steps=image,deps,dockerfile,terraform,k8s,secrets image=
while [ $# -gt 0 ]; do
  case $1 in
    --dir) dir=${2:?--dir needs a value}; shift 2 ;;
    --out) out=${2:?--out needs a value}; shift 2 ;;
    --steps) steps=${2:?--steps needs a value}; shift 2 ;;
    -h | --help) usage; exit 0 ;;
    -*) echo "unknown option: $1 (see --help)" >&2; exit 2 ;;
    *) [ -z "$image" ] || { echo "only one image" >&2; exit 2; }; image=$1; shift ;;
  esac
done
for s in ${steps//,/ }; do
  case $s in image | deps | dockerfile | terraform | k8s | secrets) ;; *) echo "unknown step: $s" >&2; exit 2 ;; esac
done
selected() { case ",$steps," in *",$1,"*) return 0 ;; *) return 1 ;; esac; }
if selected image && [ -z "$image" ]; then echo "the image step needs an IMAGE (or leave it out with --steps)" >&2; exit 2; fi
[ -d "$dir" ] || { echo "not a directory: $dir" >&2; exit 2; }
dir=$(cd "$dir" && pwd)
mkdir -p "$out"
out=$(cd "$out" && pwd)
rm -rf "$out"/*.json "$out"/*.sarif "$out"/*.txt "$out"/summary.md "$out/.terraform-data"
ROWS=$out/.rows FINDINGS=$out/.findings
: >"$ROWS"; : >"$FINDINGS"
trap 'rm -f "$ROWS" "$FINDINGS"' EXIT

FAILED=0 ERRORS=0
C_RED=$'\033[31m' C_GREEN=$'\033[32m' C_YELLOW=$'\033[33m' C_OFF=$'\033[0m'
[ -t 1 ] || { C_RED=''; C_GREEN=''; C_YELLOW=''; C_OFF=''; }

# record <step> <tool> <findings> <gate> <ok|fail|skip|error>
record() {
  local mark
  case $5 in
    ok) mark="✅ pass"; printf '  %s✓%s %-12s %s\n' "$C_GREEN" "$C_OFF" "$2" "$3" ;;
    fail) mark="❌ fail"; FAILED=1; printf '  %s✗%s %-12s %s  (gate: %s)\n' "$C_RED" "$C_OFF" "$2" "$3" "$4" ;;
    skip) mark="– skipped"; printf '  %s-%s %-12s %s\n' "$C_YELLOW" "$C_OFF" "$2" "$3" ;;
    error) mark="⚠️ error"; ERRORS=1; printf '  %s!%s %-12s %s\n' "$C_RED" "$C_OFF" "$2" "$3" ;;
  esac
  printf '| %s | %s | %s | %s | %s |\n' "$1" "$2" "$3" "$4" "$mark" >>"$ROWS"
}
gate() { if [ "$1" = 0 ]; then echo ok; else echo fail; fi; }
# Lines for the "findings that fail a gate" list: <step>\t<tool>\t<severity>\t<id>\t<what>
finding_lines() { cat >>"$FINDINGS"; }

need() { command -v "$1" >/dev/null 2>&1 || { echo "missing tool: $1" >&2; exit 2; }; }
need jq
need docker
need trivy
trivy_version=$(trivy --version 2>/dev/null | awk '/^Version:/ { print $2; exit }')
[ "$trivy_version" = "$TRIVY_VERSION" ] || echo "${C_YELLOW}note: trivy $trivy_version, the gates were tuned with $TRIVY_VERSION${C_OFF}" >&2

# type -P: only a binary on the PATH. command -v would find this function itself (Day 11).
checkov() {
  if type -P checkov >/dev/null 2>&1; then command checkov "$@"
  elif command -v uvx >/dev/null 2>&1; then uvx -q "checkov==$CHECKOV_VERSION" "$@"
  elif command -v pipx >/dev/null 2>&1; then pipx run --spec "checkov==$CHECKOV_VERSION" checkov "$@"
  else echo "missing tool: checkov (or uvx/pipx to run it)" >&2; return 127
  fi
}
# Containers run as the calling user, so the reports they write belong to us (Day 11).
docker_tool() { docker run --rm --user "$(id -u):$(id -g)" "$@"; }

# Trivy severity counts of a JSON report: "C0 H0 M0 L0" (vulnerabilities or misconfigurations)
sev_counts() {
  jq -r --arg kind "$2" '
    [.Results[]? | (if $kind == "vuln" then .Vulnerabilities elif $kind == "secret" then .Secrets else .Misconfigurations end)[]?
      | select(.Status? != "PASS") | .Severity] as $s
    | "C\([$s[] | select(. == "CRITICAL")] | length) H\([$s[] | select(. == "HIGH")] | length) M\([$s[] | select(. == "MEDIUM")] | length) L\([$s[] | select(. == "LOW")] | length)"' "$1"
}
count_of() { sed -E "s/.*$1([0-9]+).*/\\1/" <<<"$2"; }

echo "=== Security scan ==="
echo "image: ${image:--}   code: $dir   reports: $out"
total=0
for s in ${steps//,/ }; do total=$((total + 1)); done
n=0
step() { n=$((n + 1)); echo; echo "[$n/$total] $1"; }

# --- Checkov once for every framework (one Python start instead of four) -------------------
checkov_json=$out/checkov.json
checkov_ran=0
run_checkov() {
  [ "$checkov_ran" = 0 ] || return 0
  checkov_ran=1
  local frameworks=() rc=0
  selected dockerfile && [ -f "$dir/Dockerfile" ] && frameworks+=(dockerfile)
  selected terraform && [ -d "$dir/terraform" ] && frameworks+=(terraform)
  selected k8s && [ -d "$dir/k8s" ] && frameworks+=(kubernetes)
  selected secrets && frameworks+=(secrets)
  [ ${#frameworks[@]} -gt 0 ] || return 0
  # Without a Prisma Cloud API key Checkov has no severities (--check HIGH runs nothing at all),
  # so the gate is "no failed check"; accepted findings are skipped in the code with a reason.
  checkov -d "$dir" --framework "${frameworks[@]}" --skip-path '\.terraform' \
    -o cli -o json -o sarif --output-file-path "$out/checkov" --compact --quiet >/dev/null 2>"$out/checkov-stderr.txt" || rc=$?
  # 0: nothing failed, 1: something failed. Anything else is a crash (e.g. a "=" in a skip reason).
  if [ "$rc" -gt 1 ] || [ ! -s "$out/checkov/results_json.json" ]; then
    checkov_json=
    return 0
  fi
  # One framework: an object; several: a list. Always a list here.
  jq 'if type == "array" then . else [.] end' "$out/checkov/results_json.json" >"$checkov_json"
  mv "$out/checkov/results_sarif.sarif" "$out/checkov.sarif"
  mv "$out/checkov/results_cli.txt" "$out/checkov.txt"
  rm -rf "$out/checkov"
}
# checkov_result <step> <check_type>
checkov_result() {
  local summary failed passed skipped resources
  if [ -z "$checkov_json" ]; then
    record "$1" Checkov "crashed, see checkov-stderr.txt" "no failed check" error
    return
  fi
  summary=$(jq -r --arg t "$2" '[.[] | select(.check_type == $t)][0].summary // empty | "\(.passed) \(.failed) \(.skipped) \(.resource_count)"' "$checkov_json")
  if [ -z "$summary" ]; then
    # The secrets framework leaves no entry when it finds nothing; for the others it means the
    # input wasn't scanned.
    if [ "$2" = secrets ]; then record "$1" Checkov "0 found" "none" ok
    else record "$1" Checkov "nothing scanned" "no failed check" error
    fi
    return
  fi
  read -r passed failed skipped resources <<<"$summary"
  jq -r --arg t "$2" --arg step "$1" '.[] | select(.check_type == $t) | .results.failed_checks[]?
    | "\($step)\tCheckov\t-\t\(.check_id)\t\(.resource) (\(.file_path):\(.file_line_range[0])): \(.check_name)"' "$checkov_json" | finding_lines
  record "$1" Checkov "$failed failed, $passed passed, $skipped skipped ($resources resources)" "no failed check" "$(gate "$failed")"
}
# trivy_config <step> <path> <report name>: misconfigurations, gate on HIGH/CRITICAL
trivy_config() {
  local report=$out/$3.json counts c h checks
  if ! trivy config -q --format json -o "$report" "$2" 2>"$out/$3-stderr.txt"; then
    record "$1" Trivy "failed, see $3-stderr.txt" "no HIGH/CRITICAL" error
    return
  fi
  rm -f "$out/$3-stderr.txt"
  trivy convert -q --format sarif -o "$out/$3.sarif" "$report"
  counts=$(sev_counts "$report" misconf)
  c=$(count_of C "$counts") h=$(count_of H "$counts")
  # Checks Trivy evaluated, passed or failed. A file it can't parse is skipped without an error
  # and exit code 0, so "nothing evaluated" must not count as clean.
  checks=$(jq '[.Results[]?.MisconfSummary | (.Successes // 0) + (.Failures // 0)] | add // 0' "$report")
  if [ "$checks" = 0 ]; then
    record "$1" Trivy "no check evaluated (unparseable input?)" "no HIGH/CRITICAL" error
    return
  fi
  jq -r --arg step "$1" '.Results[]? | .Target as $t | .Misconfigurations[]? | select(.Severity == "HIGH" or .Severity == "CRITICAL")
    | "\($step)\tTrivy\t\(.Severity)\t\(.ID)\t\($t):\(.CauseMetadata.StartLine // "-"): \(.Title)"' "$report" | finding_lines
  record "$1" Trivy "$counts ($checks checks evaluated)" "no HIGH/CRITICAL" "$(gate $((c + h)))"
}

# --- 1. Image -------------------------------------------------------------------------------
if selected image; then
  step "Image: $image"
  if ! docker image inspect "$image" >/dev/null 2>&1; then
    record image Trivy "image not found locally (build it first)" "no CRITICAL" error
  else
    rep=$out/image-trivy.json
    # Vulnerabilities and secrets in the filesystem, misconfigurations and secrets in the image
    # config (ENV, USER, history): that catches a secret in ENV even without the Dockerfile.
    if trivy image -q --list-all-pkgs --scanners vuln,secret --image-config-scanners misconfig,secret \
      --format json -o "$rep" "$image" 2>"$out/image-trivy-stderr.txt"; then
      rm -f "$out/image-trivy-stderr.txt"
      trivy convert -q --format sarif -o "$out/image-trivy.sarif" "$rep"
      trivy convert -q --format table -o "$out/image-trivy.txt" "$rep"
      trivy convert -q --format cyclonedx -o "$out/sbom.cdx.json" "$rep"
      vulns=$(sev_counts "$rep" vuln)
      c=$(count_of C "$vulns")
      fixable_high=$(jq '[.Results[]?.Vulnerabilities[]? | select(.Severity == "HIGH" and (.FixedVersion // "") != "")] | length' "$rep")
      os=$(jq -r '.Metadata.OS | if . == null then "-" else "\(.Family) \(.Name)\(if .EOSL then ", END OF LIFE" else "" end)" end' "$rep")
      jq -r '.Results[]?.Vulnerabilities[]? | select(.Severity == "CRITICAL" or (.Severity == "HIGH" and (.FixedVersion // "") != ""))
        | "image\tTrivy\t\(.Severity)\t\(.VulnerabilityID)\t\(.PkgName) \(.InstalledVersion) -> \(.FixedVersion // "no fix")\(if .PkgPath then " (" + .PkgPath + ")" else "" end)"' "$rep" | finding_lines
      record image Trivy "$vulns; $fixable_high HIGH with a fix; OS: $os" "no CRITICAL, no fixable HIGH" "$(gate $((c + fixable_high)))"
      cfg=$(jq -r '[.Results[]? | select(.Class == "config" or .Class == "secret") | (.Misconfigurations // [])[], (.Secrets // [])[] | select(.Severity == "HIGH" or .Severity == "CRITICAL")] | length' "$rep")
      jq -r '.Results[]? | select(.Class == "config" or .Class == "secret") | .Target as $t | (.Misconfigurations // [])[], (.Secrets // [])[]
        | select(.Severity == "HIGH" or .Severity == "CRITICAL") | "image\tTrivy\t\(.Severity)\t\(.ID // .RuleID)\t\($t): \(.Title)"' "$rep" | finding_lines
      record image "Trivy config" "$cfg HIGH/CRITICAL in the image config (ENV, USER) and files" "none" "$(gate "$cfg")"
    else
      record image Trivy "failed, see image-trivy-stderr.txt" "no CRITICAL" error
    fi
    # Second opinion from another database: Grype also recognizes runtimes installed as
    # binaries (Trivy doesn't see node itself) and lists unfixed vulnerabilities in Alpine.
    if docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v day13-grype-db:/.cache/grype \
      -e GRYPE_DB_CACHE_DIR=/.cache/grype "$GRYPE_IMAGE" "docker:$image" -o json -q >"$out/image-grype.json" 2>"$out/image-grype-stderr.txt"; then
      rm -f "$out/image-grype-stderr.txt"
      g=$(jq -r '[.matches[].vulnerability.severity] as $s
        | "C\([$s[] | select(. == "Critical")] | length) H\([$s[] | select(. == "High")] | length) M\([$s[] | select(. == "Medium")] | length) L\([$s[] | select(. == "Low" or . == "Negligible")] | length)"' "$out/image-grype.json")
      g_unfixed_high=$(jq '[.matches[] | select(.vulnerability.severity == "High" and .vulnerability.fix.state != "fixed")] | length' "$out/image-grype.json")
      jq -r '.matches[] | select(.vulnerability.severity == "Critical")
        | "image\tGrype\tCRITICAL\t\(.vulnerability.id)\t\(.artifact.name) \(.artifact.version) [\(.artifact.type)]"' "$out/image-grype.json" | finding_lines
      record image Grype "$g; $g_unfixed_high HIGH without a fix" "no CRITICAL" "$(gate "$(count_of C "$g")")"
    else
      record image Grype "failed, see image-grype-stderr.txt" "no CRITICAL" error
    fi
  fi
fi

# --- 2. Dependencies ------------------------------------------------------------------------
if selected deps; then
  step "Dependencies: npm audit"
  if [ ! -f "$dir/package-lock.json" ]; then
    record deps "npm audit" "no package-lock.json" "-" skip
  else
    need npm
    rc=0
    (cd "$dir" && npm audit --omit=dev --package-lock-only --json) >"$out/npm-audit.json" 2>"$out/npm-audit-stderr.txt" || rc=$?
    # npm audit exits 1 when it finds something; only output that isn't a report is an error.
    if jq -e '.metadata.vulnerabilities' "$out/npm-audit.json" >/dev/null 2>&1; then
      rm -f "$out/npm-audit-stderr.txt"
      a=$(jq -r '.metadata.vulnerabilities | "C\(.critical) H\(.high) M\(.moderate) L\(.low)"' "$out/npm-audit.json")
      jq -r '.vulnerabilities[] | select(.severity == "high" or .severity == "critical")
        | "deps\tnpm audit\t\(.severity | ascii_upcase)\t\(.name)\t\(.range); fix: \(if .fixAvailable == false then "none" elif (.fixAvailable | type) == "object" then "\(.fixAvailable.name) \(.fixAvailable.version)" else "npm audit fix" end)"' "$out/npm-audit.json" | finding_lines
      record deps "npm audit" "$a" "no high/critical" "$(gate $(($(count_of C "$a") + $(count_of H "$a"))))"
    else
      record deps "npm audit" "failed (exit $rc), see npm-audit-stderr.txt" "no high/critical" error
    fi
  fi
fi

# --- 3. Dockerfile --------------------------------------------------------------------------
if selected dockerfile; then
  step "Dockerfile"
  if [ ! -f "$dir/Dockerfile" ]; then
    record dockerfile - "no Dockerfile" "-" skip
  else
    rc=0
    docker run --rm -i "$HADOLINT_IMAGE" hadolint -f json --no-fail - <"$dir/Dockerfile" >"$out/dockerfile-hadolint.json" 2>"$out/dockerfile-hadolint-stderr.txt" || rc=$?
    if [ "$rc" = 0 ] && jq -e 'type == "array"' "$out/dockerfile-hadolint.json" >/dev/null 2>&1; then
      rm -f "$out/dockerfile-hadolint-stderr.txt"
      hl=$(jq -r '"\([.[] | select(.level == "error")] | length) errors, \([.[] | select(.level == "warning")] | length) warnings, \([.[] | select(.level == "info" or .level == "style")] | length) info"' "$out/dockerfile-hadolint.json")
      bad=$(jq '[.[] | select(.level == "error" or .level == "warning")] | length' "$out/dockerfile-hadolint.json")
      jq -r '.[] | select(.level == "error" or .level == "warning") | "dockerfile\thadolint\t\(.level)\t\(.code)\tDockerfile:\(.line): \(.message)"' "$out/dockerfile-hadolint.json" | finding_lines
      record dockerfile hadolint "$hl" "no warning/error" "$(gate "$bad")"
    else
      record dockerfile hadolint "failed, see dockerfile-hadolint-stderr.txt" "no warning/error" error
    fi
    trivy_config dockerfile "$dir/Dockerfile" dockerfile-trivy
    run_checkov
    checkov_result dockerfile dockerfile
  fi
fi

# --- 4. Terraform ---------------------------------------------------------------------------
if selected terraform; then
  step "Terraform"
  tf=$dir/terraform
  if [ ! -d "$tf" ]; then
    record terraform - "no terraform/ directory" "-" skip
  else
    need tofu
    # Providers and modules go to the report directory, not into the scanned code: a 770 MB
    # provider in terraform/.terraform ended up in the next image built with `COPY . .`.
    export TF_DATA_DIR=$out/.terraform-data
    # Scanners skip what they can't resolve (a wrong module path) without an error, so the
    # configuration has to be valid first; tofu test checks evaluated values (see README.md).
    if (cd "$tf" && tofu init -backend=false -input=false -no-color && tofu validate -no-color) >"$out/terraform-validate.txt" 2>&1; then
      record terraform "tofu validate" "valid" "valid" ok
    else
      record terraform "tofu validate" "invalid, see terraform-validate.txt" "valid" fail
      printf 'terraform\ttofu validate\t-\t-\t%s\n' "$(grep -m1 -E 'Error' "$out/terraform-validate.txt" | sed 's/^[│ ]*//' || true)" | finding_lines
    fi
    if ls "$tf"/tests/*.tftest.hcl >/dev/null 2>&1; then
      if (cd "$tf" && tofu test -no-color) >"$out/terraform-test.txt" 2>&1; then
        record terraform "tofu test" "$(grep -E '^Success!' "$out/terraform-test.txt" | sed 's/^Success! //; s/\.$//')" "all pass" ok
      else
        record terraform "tofu test" "$(grep -E '^Failure!' "$out/terraform-test.txt" | sed 's/^Failure! //; s/\.$//' || echo failed), see terraform-test.txt" "all pass" fail
        # || true: under pipefail a grep without a match (or head closing the pipe) would end the script.
        { grep -A2 'Test assertion failed\|^Error' "$out/terraform-test.txt" | grep -vE '^(--|Error|  on )' | sed 's/^[│ ]*//' | grep . | head -5 |
          while IFS= read -r line; do printf 'terraform\ttofu test\t-\t-\t%s\n' "$line"; done | finding_lines; } || true
      fi
    else
      record terraform "tofu test" "no tests/*.tftest.hcl" "-" skip
    fi
    # A working directory, not a report (the provider alone is 770 MB). Set TF_PLUGIN_CACHE_DIR
    # to keep downloaded providers between runs.
    rm -rf "$TF_DATA_DIR"
    trivy_config terraform "$tf" terraform-trivy
    run_checkov
    checkov_result terraform terraform
  fi
fi

# --- 5. Kubernetes --------------------------------------------------------------------------
if selected k8s; then
  step "Kubernetes manifests"
  k8s=$dir/k8s
  if [ ! -d "$k8s" ]; then
    record k8s - "no k8s/ directory" "-" skip
  else
    need kubeconform
    rendered=$out/k8s-rendered.yaml
    if [ -f "$k8s/kustomization.yaml" ]; then
      need kubectl
      kubectl kustomize "$k8s" >"$rendered" 2>"$out/k8s-kubeconform.txt" || true
    else
      cat "$k8s"/*.yaml >"$rendered" 2>/dev/null || true
    fi
    # Trivy and Checkov skip a file that isn't valid YAML without saying so: the schema check
    # is what notices it, and it must have found at least one resource.
    rc=0
    kubeconform -strict -summary -output json -kubernetes-version 1.37.0 "$rendered" >"$out/k8s-kubeconform.json" 2>>"$out/k8s-kubeconform.txt" || rc=$?
    found=$(jq -r '.summary | "\(.valid) valid, \(.invalid) invalid, \(.errors) errors, \(.skipped) skipped"' "$out/k8s-kubeconform.json" 2>/dev/null || echo "no output")
    valid=$(jq -r '.summary.valid // 0' "$out/k8s-kubeconform.json" 2>/dev/null || echo 0)
    if [ "$rc" = 0 ] && [ "$valid" -gt 0 ]; then
      record k8s kubeconform "$found (Kubernetes 1.37)" "valid, > 0 resources" ok
    else
      record k8s kubeconform "$found; see k8s-kubeconform.txt" "valid, > 0 resources" fail
      { jq -r '.resources[]? | select(.status != "statusValid") | "k8s\tkubeconform\t-\t\(.status)\t\(.kind // "-") \(.name // "-"): \(.msg)"' "$out/k8s-kubeconform.json" 2>/dev/null
        sed 's/^/k8s\tkubeconform\t-\t-\t/' "$out/k8s-kubeconform.txt"; } | head -5 | finding_lines || true
    fi
    trivy_config k8s "$k8s" k8s-trivy
    run_checkov
    checkov_result k8s kubernetes
  fi
fi

# --- 6. Secrets -----------------------------------------------------------------------------
if selected secrets; then
  step "Secrets in the code"
  # Three detectors, because each one misses what the others find (README.md, "What the tools found").
  # gitleaks skips files over 5 MB: the Terraform provider binary in .terraform/ isn't source.
  rc=0
  # .gitleaks.toml: the default rules plus one for literal secrets in Kubernetes env values.
  docker_tool -v "$dir:/src:ro" -v "$out:/out" -v "$here/.gitleaks.toml:/config/gitleaks.toml:ro" "$GITLEAKS_IMAGE" \
    dir /src --config /config/gitleaks.toml --no-banner --exit-code 0 --max-target-megabytes 5 \
    --report-format json --report-path /out/secrets-gitleaks.json >/dev/null 2>"$out/secrets-gitleaks-stderr.txt" || rc=$?
  if [ "$rc" = 0 ] && jq -e 'type == "array"' "$out/secrets-gitleaks.json" >/dev/null 2>&1; then
    rm -f "$out/secrets-gitleaks-stderr.txt"
    gl=$(jq length "$out/secrets-gitleaks.json")
    jq -r '.[] | "secrets\tgitleaks\t-\t\(.RuleID)\t\(.File | sub("^/src/"; "")):\(.StartLine)"' "$out/secrets-gitleaks.json" | finding_lines
    record secrets gitleaks "$gl found" "none" "$(gate "$gl")"
  else
    record secrets gitleaks "failed, see secrets-gitleaks-stderr.txt" "none" error
  fi
  if trivy fs -q --scanners secret --skip-dirs '**/.terraform' --format json -o "$out/secrets-trivy.json" "$dir" 2>"$out/secrets-trivy-stderr.txt"; then
    rm -f "$out/secrets-trivy-stderr.txt"
    ts=$(jq '[.Results[]?.Secrets[]?] | length' "$out/secrets-trivy.json")
    jq -r '.Results[]? | .Target as $t | .Secrets[]? | "secrets\tTrivy\t\(.Severity)\t\(.RuleID)\t\($t):\(.StartLine)"' "$out/secrets-trivy.json" | finding_lines
    record secrets Trivy "$ts found" "none" "$(gate "$ts")"
  else
    record secrets Trivy "failed, see secrets-trivy-stderr.txt" "none" error
  fi
  run_checkov
  checkov_result secrets secrets
fi

# --- SARIF for GitHub code scanning ---------------------------------------------------------
# Paths must be relative to the repository root, and skipped checks must not be results:
# Checkov marks them with a SARIF "suppressions" entry, but code scanning opens an alert for
# them anyway (9 alerts for documented exceptions on the first upload).
repo_root=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null || true)
# repo_path <uri>: the file's path relative to the repository root, or the uri unchanged
repo_path() {
  local base f
  # Trivy writes paths relative to what it scanned (k8s/, terraform/), Checkov to its working dir.
  for base in "$dir" "$dir/k8s" "$dir/terraform" "$PWD" "$(dirname "$dir")" "$repo_root"; do
    f=$base/${1#/}
    if [ -f "$f" ]; then
      f=$(cd "$(dirname "$f")" && pwd -P)/$(basename "$f")
      echo "${f#"$(cd "$repo_root" && pwd -P)"/}"
      return
    fi
  done
  echo "$1"
}
for sarif in "$out"/*.sarif; do
  [ -f "$sarif" ] || continue
  map='{}'
  if [ -n "$repo_root" ]; then
    while IFS= read -r uri; do
      [ -n "$uri" ] || continue
      map=$(jq -c --arg k "$uri" --arg v "$(repo_path "$uri")" '. + {($k): $v}' <<<"$map")
    done < <(jq -r '[.runs[].results[]?.locations[]?.physicalLocation.artifactLocation.uri // empty] | unique[]' "$sarif")
  fi
  jq --argjson map "$map" '.runs[] |= (.results |= map(select((.suppressions // []) | length == 0)
    | .locations |= map(.physicalLocation.artifactLocation.uri |= ($map[.] // .))))' "$sarif" >"$sarif.tmp" && mv "$sarif.tmp" "$sarif"
done

# --- Summary --------------------------------------------------------------------------------
if [ "$ERRORS" = 1 ]; then result="⚠️ A tool failed: the result is incomplete"; code=2
elif [ "$FAILED" = 1 ]; then result="❌ Gates failed"; code=1
else result="✅ All gates passed"; code=0
fi
{
  echo "# Security report"
  echo
  echo "- Image: \`${image:--}\`"
  echo "- Code: \`$(basename "$dir")\`"
  echo "- Generated: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "- Tools: Trivy $trivy_version, Grype ${GRYPE_IMAGE#*:}, hadolint ${HADOLINT_IMAGE#*:}, gitleaks ${GITLEAKS_IMAGE#*:}, Checkov $CHECKOV_VERSION"
  echo
  echo "**$result**"
  echo
  echo "Findings: C critical, H high, M medium, L low."
  echo
  echo "| Step | Tool | Findings | Gate | Result |"
  echo "|---|---|---|---|---|"
  cat "$ROWS"
  if [ -s "$FINDINGS" ]; then
    echo
    echo "## Findings that fail a gate"
    echo
    echo "$(wc -l <"$FINDINGS" | tr -d ' ') in total, up to 10 per tool (a vulnerable image alone has hundreds). Full details in the JSON/SARIF reports next to this file."
    echo
    echo "| Step | Tool | Severity | ID | Where / what |"
    echo "|---|---|---|---|---|"
    # The table cell separator can't appear in a cell.
    sed 's/|/\\|/g' "$FINDINGS" | awk -F'\t' '
      { key = $1 FS $2; n[key]++
        if (n[key] <= 10) printf "| %s | %s | %s | %s | %s |\n", $1, $2, $3, $4, $5
        else if (n[key] == 11) order[++keys] = key }
      END { for (i = 1; i <= keys; i++) { split(order[i], k, FS); printf "| %s | %s | | | … and %d more |\n", k[1], k[2], n[order[i]] - 10 } }'
  fi
} >"$out/summary.md"

echo
echo "=== $result ==="
echo "Reports: $out (summary.md, JSON, SARIF, SBOM)"
exit "$code"
