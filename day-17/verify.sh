#!/usr/bin/env bash
# Checks the Day 17 deployment on LocalStack (./setup.sh first).
#
#   ./verify.sh
#
# Resources: runtime, architecture, environment, log retention, table, least-privilege policies,
# throttling. API: every route with its success and error cases, CORS, a DynamoDB round-trip and
# pagination. Logs: the request can be found by its requestId, the user's email can't. Last, no
# drift between the code and what is deployed.
set -uo pipefail
cd "$(dirname "$0")" || exit 1

ENDPOINT=${ENDPOINT:-http://localhost:4566}
LOG_RETENTION=${LOG_RETENTION:-14}
export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=us-east-1
export AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null
# --endpoint-url on every call: AWS CLI versions before 2.13 ignore AWS_ENDPOINT_URL.
a() { aws --endpoint-url "$ENDPOINT" --output json "$@"; }
tf() { tofu -chdir=terraform "$@"; }

if [ -t 1 ]; then G=$'\e[32m' R=$'\e[31m' Y=$'\e[33m' N=$'\e[0m'; else G='' R='' Y='' N=''; fi
pass=0 fail=0
ok()  { echo "${G}PASS${N} $*"; pass=$((pass + 1)); }
bad() { echo "${R}FAIL${N} $*"; fail=$((fail + 1)); }
info() { echo "${Y}....${N} $*"; }
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

out=$(tf output -json 2>/dev/null) || { echo "No tofu outputs: run ./setup.sh first"; exit 1; }
API=$(jq -r .local_api_url.value <<<"$out")
API_ID=$(jq -r .rest_api_id.value <<<"$out")
TABLE=$(jq -r .table_name.value <<<"$out")
STAGE=${TABLE#users-}
[ "$API" != null ] || { echo "local_api_url is null: deployed without localstack.tfvars?"; exit 1; }
info "API $API, stage $STAGE"

# req METHOD PATH [BODY]: sets STATUS, BODY and HEADERS (lowercase names).
req() {
  local args=(-s -m 30 -X "$1" -o "$TMP/body" -D "$TMP/headers" -w '%{http_code}')
  [ $# -ge 3 ] && args+=(-H 'Content-Type: application/json' --data "$3")
  STATUS=$(curl "${args[@]}" "$API$2") || STATUS=000
  BODY=$(cat "$TMP/body" 2>/dev/null)
  HEADERS=$(tr -d '\r' <"$TMP/headers" 2>/dev/null | tr '[:upper:]' '[:lower:]')
}
header() { sed -n "s/^$1: //p" <<<"$HEADERS"; }
field()  { jq -r "$1" <<<"$BODY" 2>/dev/null; }

# --- resources ----------------------------------------------------------------------------------
echo "== Resources"
fn_ok() {
  local c; c=$(a lambda get-function-configuration --function-name "$1-$STAGE") || return 1
  jq -e --arg s "$STAGE" --arg t "$TABLE" '.Runtime == "nodejs24.x" and .Architectures == ["arm64"]
    and .Environment.Variables.STAGE == $s and .Environment.Variables.TABLE_NAME == $t' <<<"$c"
}
retention_ok() {
  [ "$(a logs describe-log-groups --log-group-name-prefix "/aws/lambda/$1-$STAGE" \
    --query 'logGroups[0].retentionInDays' --output text)" = "$LOG_RETENTION" ]
}
# The table actions in the function's inline policy, sorted and comma-separated.
table_actions() {
  a iam get-role-policy --role-name "users-api-$STAGE-$1" --policy-name least-privilege \
    --query PolicyDocument | jq -r '[.Statement[] | .Action | if type == "array" then .[] else . end
      | select(startswith("dynamodb:"))] | sort | join(",")'
}
# API Gateway may invoke the function only for one method and path, not "/*/*".
permission_scoped() {
  a lambda get-policy --function-name "$1-$STAGE" --query Policy --output text \
    | jq -e --arg p "/*/$2" '[.Statement[].Condition.ArnLike."AWS:SourceArn"] | length == 1 and (.[0] | endswith($p))'
}
for f in hello get-user create-user list-users; do
  check "$f-$STAGE: nodejs24.x on arm64, STAGE and TABLE_NAME set" fn_ok "$f"
  check "$f-$STAGE: logs kept for $LOG_RETENTION days" retention_ok "$f"
done
for pair in hello: get-user:dynamodb:GetItem create-user:dynamodb:PutItem list-users:dynamodb:Scan; do
  f=${pair%%:*} want=${pair#*:} got=$(table_actions "${pair%%:*}")
  if [ "$got" = "$want" ]; then ok "$f: table permissions '${want:-none}'"; else bad "$f: table permissions '${got:-none}', expected '${want:-none}'"; fi
done
check "hello: invokable only by GET /hello" permission_scoped hello GET/hello
check "get-user: invokable only by GET /users/*" permission_scoped get-user 'GET/users/*'
check "table $TABLE is on-demand" jq -e '.Table.BillingModeSummary.BillingMode == "PAY_PER_REQUEST"' \
  <<<"$(a dynamodb describe-table --table-name "$TABLE")"
check "stage $STAGE is throttled" jq -e '.methodSettings."*/*" | .throttlingRateLimit > 0 and .throttlingBurstLimit > 0' \
  <<<"$(a apigateway get-stage --rest-api-id "$API_ID" --stage-name "$STAGE")"

# --- API ----------------------------------------------------------------------------------------
echo; echo "== API"
req GET /hello
if [ "$STATUS" = 200 ] && [ "$(field .message)" = "Hello, World!" ] && [ "$(field .stage)" = "$STAGE" ]; then
  ok "GET /hello: 200, Hello, World!, stage $STAGE"; else bad "GET /hello: $STATUS $BODY"; fi
if [ "$(header access-control-allow-origin)" = '*' ] && [[ "$(header content-type)" == application/json* ]]; then
  ok "GET /hello: JSON with a CORS header"; else bad "GET /hello: headers $(header content-type) / $(header access-control-allow-origin)"; fi
req GET '/hello?name=%20Advent%20'
if [ "$(field .message)" = "Hello, Advent!" ]; then ok "GET /hello?name= : trimmed name"; else bad "GET /hello?name= : $BODY"; fi
req GET "/hello?name=$(printf 'x%.0s' {1..101})"
if [ "$STATUS" = 400 ]; then ok "GET /hello with a 101-character name: 400"; else bad "GET /hello with a 101-character name: $STATUS"; fi

# Unique per run, mixed case: the API stores it lowercased.
EMAIL="Verify.$(date +%s).$RANDOM@Example.COM"
email_lc=$(tr '[:upper:]' '[:lower:]' <<<"$EMAIL")
req POST /users "{\"name\":\"Verify\",\"email\":\"$EMAIL\"}"
ID=$(field .id) RID=$(field .requestId)
if [ "$STATUS" = 201 ] && [ "$(header location)" = "/users/$ID" ] && [ "$(field .email)" = "$email_lc" ]; then
  ok "POST /users: 201, Location /users/$ID, email lowercased"; else bad "POST /users: $STATUS $BODY"; fi
req GET "/users/$ID"
if [ "$STATUS" = 200 ] && [ "$(field .id)" = "$ID" ] && [ "$(field .email)" = "$email_lc" ]; then
  ok "GET /users/{id}: the user just created, read back from DynamoDB"; else bad "GET /users/{id}: $STATUS $BODY"; fi

req POST /users "{\"name\":\"Second\",\"email\":\"second.$RANDOM@example.com\"}"
req GET '/users?limit=1'
first=$(field '.items[0].id') token=$(field .nextToken)
if [ "$STATUS" = 200 ] && [ "$(field '.items | length')" = 1 ] && [ "$token" != null ]; then
  req GET "/users?limit=1&nextToken=$token"
  if [ "$STATUS" = 200 ] && [ "$(field '.items[0].id')" != "$first" ] && [ "$(field '.items[0].id')" != null ]; then
    ok "GET /users?limit=1: one item and a nextToken that leads to the next one"; else bad "GET /users second page: $STATUS $BODY"; fi
else bad "GET /users?limit=1: $STATUS $BODY"; fi

expect() { # expect STATUS DESCRIPTION METHOD PATH [BODY]
  local want=$1 d=$2; shift 2; req "$@"
  if [ "$STATUS" = "$want" ] && [ "$(field .error)" != null ] && [ -n "$(field .requestId)" ]; then
    ok "$d: $want with an error and requestId"; else bad "$d: $STATUS $BODY"; fi
}
expect 400 "POST /users with invalid JSON" POST /users '{"name":'
expect 400 "POST /users without email" POST /users '{"name":"No Mail"}'
expect 400 "POST /users with an invalid email" POST /users '{"name":"Bad","email":"not-an-email"}'
expect 400 "GET /users?limit=0" GET '/users?limit=0'
expect 400 "GET /users with a broken nextToken" GET '/users?nextToken=broken'
expect 404 "GET /users/{unknown id}" GET /users/00000000-0000-4000-8000-000000000000
expect 404 "GET /users/{not a uuid}" GET /users/1

req OPTIONS /users
if [[ "$STATUS" == 20[04] ]] && [ "$(header access-control-allow-methods)" = 'get,post,options' ] \
  && [ "$(header access-control-allow-headers)" = content-type ]; then
  ok "OPTIONS /users: preflight allows GET, POST and Content-Type"; else bad "OPTIONS /users: $STATUS $(header access-control-allow-methods)"; fi

invoke_ok() {
  a lambda invoke --function-name "hello-$STAGE" --cli-binary-format raw-in-base64-out \
    --payload '{"queryStringParameters":{"name":"CLI"}}' "$TMP/invoke" >/dev/null &&
    jq -e '.statusCode == 200 and (.body | fromjson | .message == "Hello, CLI!")' "$TMP/invoke"
}
check "aws lambda invoke hello-$STAGE: Hello, CLI!" invoke_ok

# --- logs ---------------------------------------------------------------------------------------
echo; echo "== Logs"
create_logs() { a logs filter-log-events --log-group-name "/aws/lambda/create-user-$STAGE" --query 'events[].message' --output text; }
found=''
for _ in $(seq 1 15); do grep -qF "$RID" <<<"$(create_logs)" && { found=1; break; }; sleep 2; done
if [ -n "$found" ]; then ok "create-user log has the POST's requestId $RID"; else bad "requestId $RID not in /aws/lambda/create-user-$STAGE"; fi
if grep -qiF "$email_lc" <<<"$(create_logs)"; then bad "create-user log contains the user's email (personal data)"; else ok "create-user log has no email address"; fi
check "create-user log lines are JSON with level and msg" jq -e 'select(.msg == "user created") | .level == "info" and .userId != null' \
  <<<"$(create_logs | grep -o '{"level".*}')"

# --- drift --------------------------------------------------------------------------------------
echo; echo "== Drift"
tf plan -detailed-exitcode -input=false -lock=false -no-color -var-file=localstack.tfvars >"$TMP/plan" 2>&1
rc=$?
if [ "$rc" = 0 ]; then ok "tofu plan: no changes"; else bad "tofu plan exit $rc (2 = changes, 1 = error)"; grep -E '^ +[~+-] (resource|[a-z_]+ += )|Error' "$TMP/plan" | head -10; fi

echo; echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
