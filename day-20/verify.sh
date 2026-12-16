#!/usr/bin/env bash
# Checks Day 20 (./setup.sh first). No secret value is printed; values are compared by hash.
#
#   ./verify.sh
#
#   1. No hardcoded secrets: gitleaks finds the page's, not mine; none in the OpenTofu state.
#   2. Stored securely: KMS key per secret, encrypted in etcd, least privilege (IAM and RBAC).
#   3. Synced: External Secrets Operator's Kubernetes Secrets match Secrets Manager.
#   4. Rotation: enabled, alternating users, the app follows without a failed request; the page's
#      env-var app fails after the second rotation; no drift in OpenTofu afterwards.
#   5. Audit: the API server logs who read which Secret, without the values.
#   6. The page's code: its Terraform, .gitignore, checklist and rotation function, tested.
set -uo pipefail
cd "$(dirname "$0")" || exit 1

CTX=kind-advent-day20
ENDPOINT=http://localhost:4566
GITLEAKS_IMAGE=zricethezav/gitleaks:v8.30.1
export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=us-east-1
export AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null
k() { kubectl --context "$CTX" "$@"; }
a() { aws --endpoint-url "$ENDPOINT" --output json "$@"; }
tf() { tofu -chdir=terraform "$@"; }

if [ -t 1 ]; then G=$'\e[32m' R=$'\e[31m' Y=$'\e[33m' N=$'\e[0m'; else G='' R='' Y='' N=''; fi
pass=0 fail=0
ok()  { echo "${G}PASS${N} $*"; pass=$((pass + 1)); }
bad() { echo "${R}FAIL${N} $*"; fail=$((fail + 1)); }
info() { echo "${Y}....${N} $*"; }
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"; k -n day20 delete pod prober --ignore-not-found --wait=false >/dev/null 2>&1' EXIT

secret() { a secretsmanager get-secret-value --secret-id "$1" --query SecretString --output text; }
sha() { printf '%s' "$1" | shasum -a 256 | cut -c1-16; }
k8s_value() { k -n day20 get secret "$1" -o jsonpath="{.data.$2}" | base64 -d; }

k get ns day20 >/dev/null 2>&1 || { echo "No cluster: run ./setup.sh first"; exit 1; }
app_json=$(secret day20/database/app) || { echo "No secrets in LocalStack: run ./setup.sh first"; exit 1; }

# --- 1. no hardcoded secrets --------------------------------------------------------------------
echo "== No hardcoded secrets"
gitleaks() { # <absolute dir>: findings as JSON in $TMP/gitleaks.json, prints the count
  docker run --rm -v "$1:/scan:ro" -v "$TMP:/out" "$GITLEAKS_IMAGE" dir /scan --no-banner \
    --redact --report-format json --report-path /out/gitleaks.json --exit-code 0 >/dev/null 2>&1
  jq length "$TMP/gitleaks.json"
}
n=$(gitleaks "$PWD/page")
files=$(jq -r '[.[].File | sub("^/scan/"; "")] | unique | join(", ")' "$TMP/gitleaks.json")
if [ "${n:-0}" -ge 1 ]; then ok "gitleaks finds $n secrets in the page's code ($files)"
else bad "gitleaks found nothing in the page's code"; fi

# Everything of mine that would be committed: the same files git sees, without page/.
mkdir -p "$TMP/mine"
git ls-files -co --exclude-standard . | grep -v '^page/' | while read -r f; do
  mkdir -p "$TMP/mine/$(dirname "$f")" && cp "$f" "$TMP/mine/$f"
done
n=$(gitleaks "$TMP/mine")
if [ "$n" = 0 ]; then ok "gitleaks finds nothing in my files ($(find "$TMP/mine" -type f | wc -l | tr -d ' ') files)"
else bad "gitleaks finds $n secrets in my files: $(jq -c '[.[] | {File, RuleID}]' "$TMP/gitleaks.json")"; fi

# The values Secrets Manager holds must not be in the state: write-only arguments.
state=$(tf show -json 2>/dev/null; cat terraform/terraform.tfstate 2>/dev/null)
leaks=0
for v in "$(jq -r .password <<<"$app_json")" "$(secret day20/database/rotator | jq -r .password)" \
         "$(secret day20/api/key | jq -r .api_key)" "$(secret day20/api/key | jq -r .api_secret)"; do
  grep -qF -- "$v" <<<"$state" && leaks=$((leaks + 1))
done
prev=$(a secretsmanager get-secret-value --secret-id day20/database/app --version-stage AWSPREVIOUS \
  --query SecretString --output text 2>/dev/null | jq -r .password)
[ -n "$prev" ] && grep -qF -- "$prev" <<<"$state" && leaks=$((leaks + 1))
if [ "$leaks" = 0 ] && grep -q secret_string_wo_version <<<"$state"; then
  ok "no secret value in the OpenTofu state or plan output (write-only arguments)"
else bad "$leaks secret values found in the OpenTofu state"; fi

# --- 2. stored securely -------------------------------------------------------------------------
echo; echo "== Stored securely"
key=$(tf output -raw kms_key_arn)
kms_ok() {
  for s in day20/database/app day20/database/rotator day20/api/key; do
    [ "$(a secretsmanager describe-secret --secret-id "$s" --query KmsKeyId --output text)" = "$key" ] || return 1
  done
  [ "$(a kms get-key-rotation-status --key-id "$key" --query KeyRotationEnabled)" = true ]
}
check "each secret is encrypted with the customer-managed KMS key; key rotation on" kms_ok

etcd() {
  k -n kube-system exec "$(k -n kube-system get pod -l component=etcd -o name)" -- etcdctl \
    --cacert /etc/kubernetes/pki/etcd/ca.crt --cert /etc/kubernetes/pki/etcd/server.crt \
    --key /etc/kubernetes/pki/etcd/server.key get "/registry/secrets/day20/$1" --print-value-only
}
etcd db-credentials >"$TMP/etcd" 2>/dev/null
pw=$(k8s_value db-credentials password)
if [[ "$(head -c 21 "$TMP/etcd")" == k8s:enc:secretbox:v1: ]] && ! grep -qF -- "$pw" "$TMP/etcd" \
   && ! grep -qF -- "$(base64 <<<"$pw" | tr -d '\n' | cut -c1-20)" "$TMP/etcd"; then
  ok "Kubernetes Secrets are encrypted in etcd (k8s:enc:secretbox), the password isn't in it"
else bad "db-credentials is stored readable in etcd"; fi

rbac_ok() {
  [ "$(k auth can-i get secrets -n day20 --as system:serviceaccount:day20:app)" = no ] &&
  [ "$(k auth can-i list secrets -n day20 --as system:serviceaccount:day20:app)" = no ] &&
  [ -z "$(k -n day20 get pods -l 'app in (app, app-env)' -o jsonpath='{.items[*].spec.containers[*].volumeMounts[?(@.mountPath=="/var/run/secrets/kubernetes.io/serviceaccount")].name}')" ]
}
check "the app can't read Secrets through the API and has no service account token" rbac_ok

iam_ok() {
  local eso rot
  eso=$(a iam get-role-policy --role-name day20-external-secrets --policy-name read-app-secrets --query PolicyDocument)
  rot=$(a iam get-role-policy --role-name day20-rotate-db --policy-name rotate-db --query PolicyDocument)
  # The operator reads exactly the app's secret and the API key (no wildcard, so not the
  # rotator's), and writes nothing.
  jq -e --arg app "$(tf output -raw app_secret_arn)" --arg api "$(a secretsmanager describe-secret --secret-id day20/api/key --query ARN --output text)" \
    '[.Statement[] | select(.Action | tostring | test("secretsmanager"))] |
    (map(.Resource) | flatten | sort) == ([$app, $api] | sort) and
    (map(.Action) | flatten | all(. == "secretsmanager:GetSecretValue" or . == "secretsmanager:DescribeSecret"))' <<<"$eso" &&
  # The rotation function may write only the app's secret; the rotator's is read-only.
  jq -e '[.Statement[] | select(.Action | tostring | test("PutSecretValue"))] | map(.Resource) | flatten
    | length == 1 and (.[0] | test("database/app"))' <<<"$rot"
}
check "IAM: the operator reads exactly two secrets, not the rotator's; only the rotation function writes, one secret" iam_ok

# --- 3. synced ----------------------------------------------------------------------------------
echo; echo "== External Secrets Operator"
synced() {
  [ "$(k -n day20 get externalsecret -o jsonpath='{range .items[*]}{.status.conditions[?(@.type=="Ready")].reason}{" "}{end}')" = "SecretSynced SecretSynced " ]
}
check "both ExternalSecrets are SecretSynced" synced
same_db() {
  local j; j=$(secret day20/database/app)
  for f in host dbname username password; do
    [ "$(sha "$(k8s_value db-credentials "$f")")" = "$(sha "$(jq -r ".$f" <<<"$j")")" ] || return 1
  done
  [ "$(k -n day20 get secret db-credentials -o json | jq -c '.data | keys')" = '["dbname","host","password","port","username"]' ]
}
check "db-credentials equals AWSCURRENT, with only what the app needs (no masterarn, no engine)" same_db
same_api() {
  local j; j=$(secret day20/api/key)
  [ "$(sha "$(k8s_value api-credentials api_key)")" = "$(sha "$(jq -r .api_key <<<"$j")")" ] &&
  [ "$(sha "$(k8s_value api-credentials api_secret)")" = "$(sha "$(jq -r .api_secret <<<"$j")")" ]
}
check "api-credentials equals the API key in Secrets Manager" same_api

# --- 4. rotation --------------------------------------------------------------------------------
echo; echo "== Rotation"
desc=$(a secretsmanager describe-secret --secret-id day20/database/app)
if jq -e --arg f "$(tf output -raw rotation_function)" '.RotationEnabled and .RotationRules.AutomaticallyAfterDays == 30
     and (.RotationLambdaARN | endswith(":function:" + $f))' <<<"$desc" >/dev/null; then
  ok "rotation enabled: every 30 days, by $(tf output -raw rotation_function)"
else bad "rotation not configured: $(jq -c '{RotationEnabled, RotationRules}' <<<"$desc")"; fi

# The page's way (app-env) gets fresh pods, so both apps start with valid credentials.
k -n day20 rollout restart deployment/app-env >/dev/null && k -n day20 rollout status deployment/app-env --timeout=90s >/dev/null
k -n day20 delete pod prober --ignore-not-found >/dev/null
k apply -f k8s/prober.yaml >/dev/null && k -n day20 wait --for=condition=Ready pod/prober --timeout=60s >/dev/null
sleep 5
logs() { k -n day20 logs prober > "$TMP/probe"; }
# count <app> <ok|fail> [from unix time]
count() { logs; awk -v s="$1" -v r="$2" -v t="${3:-0}" '$2 == s && $3 == r && $1 >= t' "$TMP/probe" | wc -l | tr -d ' '; }
# Waits until <app> answers as <user> (up to <seconds>); prints the seconds it took.
follows() {
  local t0=$SECONDS
  while [ $((SECONDS - t0)) -lt "$3" ]; do
    logs; [ "$(tail -4 "$TMP/probe" | awk -v s="$1" -v u="$2" '$2 == s && $4 == u' | wc -l)" -ge 2 ] && { echo $((SECONDS - t0)); return 0; }
    sleep 2
  done
  return 1
}

before=$(jq -r .username <<<"$app_json") before_pw=$(jq -r .password <<<"$app_json")
login() { # <user> <password>: can it log in and read the app's table?
  # Over the network as the app does: the image trusts every connection to localhost.
  printf '%s' "$2" | docker exec -i day20-postgres sh -c \
    'PGPASSWORD=$(cat) psql -h day20-postgres -U "$1" -d app -tAc "SELECT count(*) FROM visits"' _ "$1" >/dev/null 2>&1
}
rotate() {
  a secretsmanager rotate-secret --secret-id day20/database/app >/dev/null || return 1
  for _ in $(seq 1 30); do # rotate-secret returns before the function is done
    [ "$(secret day20/database/app | jq -r .username)" != "$1" ] && return 0; sleep 1
  done; return 1
}

t1=$(date +%s)
rotate "$before"
r1=$(secret day20/database/app)
u1=$(jq -r .username <<<"$r1")
if [ "$u1" != "$before" ] && login "$u1" "$(jq -r .password <<<"$r1")" && login "$before" "$before_pw" &&
   [ "$(jq -c 'del(.username, .password)' <<<"$r1")" = "$(jq -c 'del(.username, .password)' <<<"$app_json")" ]; then
  ok "rotation 1: $before -> $u1; both log in, host/port/dbname/masterarn kept"
else bad "rotation 1: $before -> $u1, or a login failed, or fields were lost"; fi

if s=$(follows app "$u1" 120); then ok "the app (files) uses $u1 after ${s} s, no restart"
else bad "the app still doesn't use $u1 after 120 s"; fi
if [ "$(count app-env ok "$t1")" -gt 0 ] && [ "$(count app-env fail "$t1")" = 0 ]; then
  ok "the page's way (env vars) still works after rotation 1: $before keeps its password"
else bad "app-env failed after rotation 1: $(count app-env fail "$t1") requests"; fi

t2=$(date +%s)
rotate "$u1"
u2=$(secret day20/database/app | jq -r .username)
if [ "$u2" = "$before" ] && ! login "$before" "$before_pw"; then
  ok "rotation 2: $u1 -> $u2 with a new password; the old one no longer logs in"
else bad "rotation 2: $u1 -> $u2, or the old password still logs in"; fi
if s=$(follows app "$u2" 120); then ok "the app (files) uses $u2 after ${s} s"
else bad "the app doesn't use $u2 after 120 s"; fi

# app-env keeps the password it started with. Its connections are renewed every 60 s
# (server.js), which is when it notices.
for _ in $(seq 1 45); do [ "$(count app-env fail "$t2")" -gt 10 ] && break; sleep 2; done
n_env=$(count app-env fail "$t2")
if [ "$n_env" -gt 10 ]; then ok "the page's way (env vars) fails after rotation 2: $n_env failed requests and counting, until its pods are replaced"
else bad "expected app-env to fail after rotation 2; $n_env failed"; fi

n_app=$(count app fail) n_ok=$(count app ok)
if [ "$n_app" = 0 ] && [ "$n_ok" -gt 100 ]; then ok "the app (files): $n_ok requests through two rotations, 0 failed"
else bad "the app (files): $n_app of $((n_app + n_ok)) requests failed"; fi

# Rotation moved AWSCURRENT away from OpenTofu's version: that must not look like drift.
tf plan -detailed-exitcode -input=false -var-file=localstack.tfvars -var api_key=x -var api_secret=x >"$TMP/plan" 2>&1
rc=$?
if [ "$rc" = 0 ]; then ok "tofu plan after two rotations: no changes"
else bad "tofu plan after rotation: exit $rc, $(grep -E 'Plan:|must be replaced|will be' "$TMP/plan" | head -3 | tr '\n' ' ')"; fi

# --- 5. audit -----------------------------------------------------------------------------------
echo; echo "== Audit"
docker exec advent-day20-control-plane cat /var/log/kubernetes/audit/audit.log >"$TMP/audit" 2>/dev/null
eso_writes=$(jq -c 'select(.objectRef.resource == "secrets" and .objectRef.name == "db-credentials"
  and (.verb | test("update|patch|create")) and (.user.username | startswith("system:serviceaccount:external-secrets:")))' "$TMP/audit" | wc -l | tr -d ' ')
if [ "$eso_writes" -ge 2 ]; then ok "audit log: $eso_writes writes to db-credentials by the operator, with time and user"
else bad "audit log: $eso_writes writes to db-credentials by the operator"; fi
cur_pw=$(k8s_value db-credentials password)
if ! grep -qF -- "$cur_pw" "$TMP/audit" && ! grep -qF -- "$(printf '%s' "$cur_pw" | base64)" "$TMP/audit" &&
   [ "$(jq -r 'select(.objectRef.resource == "secrets") | .level' "$TMP/audit" | sort -u)" = Metadata ]; then
  ok "audit log: Secrets at Metadata level only, the password isn't in it ($(wc -l <"$TMP/audit" | tr -d ' ') entries)"
else bad "audit log contains Secret contents"; fi
lad=$(a secretsmanager describe-secret --secret-id day20/database/app --query LastAccessedDate --output text)
info "the page's audit check: LastAccessedDate = $lad (a date, not a log: no who, no what)"

# --- 6. the page's code -------------------------------------------------------------------------
echo; echo "== The page's code"
mkdir -p "$TMP/page-tf" && cp page/secrets.tf "$TMP/page-tf/"
cp terraform/versions.tf "$TMP/page-tf/"
tofu -chdir="$TMP/page-tf" init -input=false -backend=false \
  -plugin-dir="$PWD/terraform/.terraform/providers" >/dev/null 2>&1
tofu -chdir="$TMP/page-tf" validate -no-color >"$TMP/page-validate" 2>&1
if grep -q 'Blocks of type "rotation_rules" are not expected here' "$TMP/page-validate"; then
  ok "page's secrets.tf doesn't validate: rotation_rules isn't a block of aws_secretsmanager_secret"
else bad "page's secrets.tf: $(grep Error "$TMP/page-validate" | head -2 | tr '\n' ' ')"; fi

ignored=$(cd page && git -c core.excludesFile="$PWD/page.gitignore" check-ignore --no-index \
  secrets.tf secret-store.yaml external-secret.yaml ../k8s/secret-store.yaml ../k8s/external-secrets.yaml \
  ../terraform/secrets.tf 2>/dev/null | wc -l | tr -d ' ')
if [ "$ignored" = 6 ]; then ok "page's .gitignore (*secret*) ignores 6 of 6 files that define secrets, its own included"
else bad "page's .gitignore ignores $ignored of 6 secret definitions"; fi

grep_page() { (cd "$1" && grep -riE "password|secret|api.key" --include='*.js' --include='*.py' --exclude-dir=node_modules . | grep -vc "process.env"); }
n_page=$(grep_page page) n_mine=$(grep_page app)
if [ "$n_page" -gt 0 ] && [ "$n_mine" -gt 0 ]; then
  ok "page's checklist grep is never empty: $n_page lines in the page's code, $n_mine in my app (variable names, not secrets)"
else bad "page's checklist grep: $n_page / $n_mine lines"; fi

# The page's rotation function writes {username, password} only. What that does to its own
# ExternalSecret, which maps `host`:
python3 -I - page/rotation_lambda.py >"$TMP/page-keys" <<'EOF'
import ast, sys
tree = ast.parse(open(sys.argv[1]).read())
for node in ast.walk(tree):
    if isinstance(node, ast.Call) and getattr(node.func, "attr", "") == "put_secret_value":
        for kw in node.keywords:
            if kw.arg == "SecretString":
                print(",".join(sorted(k.value for k in kw.value.args[0].keys)))
EOF
if [ "$(cat "$TMP/page-keys")" = "password,username" ]; then
  printf '{"username":"dbadmin","password":"x"}' >"$TMP/rotated"
  a secretsmanager create-secret --name day20/page-rotated --secret-string "file://$TMP/rotated" >/dev/null 2>&1 ||
    a secretsmanager put-secret-value --secret-id day20/page-rotated --secret-string "file://$TMP/rotated" >/dev/null
  sed -e 's/namespace: production/namespace: day20/' -e 's/name: database-credentials/name: page-rotated/' \
      -e 's#key: prod/database/credentials#key: day20/page-rotated#' -e 's/refreshInterval: 1h/refreshInterval: 10s/' \
      page/external-secret.yaml | k apply -f - >/dev/null
  for _ in $(seq 1 30); do
    msg=$(k -n day20 get externalsecret page-rotated -o jsonpath='{.status.conditions[?(@.type=="Ready")].reason}: {.status.conditions[?(@.type=="Ready")].message}')
    [[ "$msg" == SecretSynced* ]] && break; sleep 1
  done
  k -n day20 delete externalsecret page-rotated >/dev/null
  a secretsmanager delete-secret --secret-id day20/page-rotated --force-delete-without-recovery >/dev/null
  if [[ "$msg" == SecretSyncedError* ]]; then
    ok "page's rotation writes only username and password: its own ExternalSecret then fails ($msg)"
  else bad "page's rotated secret without host: ExternalSecret says '$msg'"; fi
else bad "page's rotation function writes: $(cat "$TMP/page-keys")"; fi

echo; echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
