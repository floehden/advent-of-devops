#!/usr/bin/env bash
# Checks the Day 18 deployment on LocalStack (./setup.sh first).
#
#   ./verify.sh
#
# Bucket: private, ACLs off, encrypted, versioned, old versions expire, no website hosting, a policy
# that grants nobody public read. Content: exactly the build, the right content types and cache
# headers, fingerprinted assets the HTML points to, generated metadata, no inline code (CSP).
# Redeploy: a changed stylesheet gets a new name and the old one is removed; the sources stay
# untouched. Last, no drift.
#
# CloudFront isn't here: LocalStack's free edition has no CloudFront (see terraform/tests/).
set -uo pipefail
cd "$(dirname "$0")" || exit 1

ENDPOINT=${ENDPOINT:-http://localhost:4566}
export ENDPOINT AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=us-east-1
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

B=$(tf output -raw bucket_name 2>/dev/null) || { echo "No tofu outputs: run ./setup.sh first"; exit 1; }
info "bucket $B"

# --- bucket -------------------------------------------------------------------------------------
echo "== Bucket"
check "public access fully blocked" jq -e '.PublicAccessBlockConfiguration | [.BlockPublicAcls, .IgnorePublicAcls, .BlockPublicPolicy, .RestrictPublicBuckets] | all' \
  <<<"$(a s3api get-public-access-block --bucket "$B")"
check "ACLs disabled (BucketOwnerEnforced)" jq -e '.OwnershipControls.Rules[0].ObjectOwnership == "BucketOwnerEnforced"' \
  <<<"$(a s3api get-bucket-ownership-controls --bucket "$B")"
check "encrypted at rest" jq -e '.ServerSideEncryptionConfiguration.Rules[0].ApplyServerSideEncryptionByDefault.SSEAlgorithm == "AES256"' \
  <<<"$(a s3api get-bucket-encryption --bucket "$B")"
check "versioning on" jq -e '.Status == "Enabled"' <<<"$(a s3api get-bucket-versioning --bucket "$B")"
check "old versions expire, incomplete uploads are aborted" jq -e '[.Rules[] | select(.Status == "Enabled")] |
  (any(.NoncurrentVersionExpiration.NoncurrentDays > 0)) and (any(.AbortIncompleteMultipartUpload.DaysAfterInitiation > 0))' \
  <<<"$(a s3api get-bucket-lifecycle-configuration --bucket "$B")"
# The REST endpoint behind OAC, not the public website endpoint.
no_website() { ! a s3api get-bucket-website --bucket "$B" >/dev/null 2>&1; }
check "no static website hosting (public endpoint)" no_website
policy=$(a s3api get-bucket-policy --bucket "$B" --query Policy --output text)
check "policy denies plain HTTP" jq -e 'any(.Statement[]; .Sid == "DenyInsecureTransport" and .Effect == "Deny")' <<<"$policy"
check "policy grants nobody public access" jq -e 'all(.Statement[]; .Effect == "Deny" or (.Principal != "*" and .Principal.AWS != "*"))' <<<"$policy"

# --- content ------------------------------------------------------------------------------------
echo; echo "== Content"
keys=$(a s3api list-objects-v2 --bucket "$B" --query 'Contents[].Key' --output text | tr '\t' '\n' | sort)
built=$(cd build && find . -type f | sed 's#^\./##' | sort)
if [ -n "$keys" ] && [ "$keys" = "$built" ]; then ok "the bucket holds exactly the build ($(wc -l <<<"$keys" | tr -d ' ') files)"
else bad "bucket and build differ: $(diff <(echo "$built") <(echo "$keys") | grep '^[<>]' | tr '\n' ' ')"; fi
if grep -qvE '^(assets/[a-z0-9_-]+\.[0-9a-f]{10}\.(css|js)|[a-z0-9_-]+\.(html|json))$' <<<"$keys"; then
  bad "unexpected objects: $(grep -vE '^(assets/[a-z0-9_-]+\.[0-9a-f]{10}\.(css|js)|[a-z0-9_-]+\.(html|json))$' <<<"$keys" | tr '\n' ' ')"
else ok "nothing but HTML, metadata and fingerprinted assets (no scripts, docs, Terraform)"; fi

head_of() { a s3api head-object --bucket "$B" --key "$1" --query '[ContentType, CacheControl]' --output text; }
headers_ok=1
for k in $keys; do
  case $k in
    *.html) want=$'text/html; charset=utf-8\tno-cache' ;;
    *.json) want=$'application/json\tno-cache' ;;
    *.css) want=$'text/css; charset=utf-8\tpublic, max-age=31536000, immutable' ;;
    *.js) want=$'text/javascript; charset=utf-8\tpublic, max-age=31536000, immutable' ;;
    *) want=unknown ;;
  esac
  got=$(head_of "$k")
  [ "$got" = "$want" ] || { bad "$k: '$got', expected '$want'"; headers_ok=0; }
done
[ "$headers_ok" = 1 ] && ok "content types and Cache-Control: HTML and metadata no-cache, assets a year and immutable"

get() { curl -sf "$ENDPOINT/$B/$1"; }
# Every asset's name carries the hash of its content.
fp_ok=1
while read -r k; do
  h=${k%.*}; h=${h##*.}
  [ "$(get "$k" | shasum -a 256 | cut -c1-10)" = "$h" ] || { bad "$k: content doesn't match its hash"; fp_ok=0; }
done < <(grep '^assets/' <<<"$keys")
[ "$fp_ok" = 1 ] && ok "each asset's name is the hash of its content"
refs_ok=1
for page in index.html 404.html; do
  html=$(get "$page") || { bad "$page not readable"; refs_ok=0; continue; }
  while read -r ref; do
    [ -z "$ref" ] && continue
    grep -qxF "${ref#/}" <<<"$keys" || { bad "$page points to $ref, which isn't in the bucket"; refs_ok=0; }
  done < <(grep -oE '(href|src)="/assets/[^"]+"' <<<"$html" | sed -E 's/.*="(.*)"/\1/')
  if grep -qE '(href|src)="[^"/:#][^":]*\.(css|js)"' <<<"$html"; then bad "$page has a relative CSS/JS reference"; refs_ok=0; fi
  if grep -qiE '<script>|<script [^>]*>[^<]|<style|style="| on[a-z]+="' <<<"$html"; then bad "$page has inline code or styles (blocked by the CSP)"; refs_ok=0; fi
done
[ "$refs_ok" = 1 ] && ok "index.html and 404.html point only to assets in the bucket, by absolute path, no inline code"
loads_both() { local h; h=$(get index.html); grep -qE 'href="/assets/styles\.[0-9a-f]{10}\.css"' <<<"$h" && grep -qE 'src="/assets/app\.[0-9a-f]{10}\.js"' <<<"$h"; }
check "index.html loads the stylesheet and the script" loads_both

meta=$(get metadata.json)
# shellcheck disable=SC2016 # $env is a jq variable
check "metadata.json: build id, deploy time, commit, version filled in" jq -e --arg env "$(tf output -raw environment)" '
  (.buildId | test("PLACEHOLDER") | not) and (.deployedAt | fromdateiso8601 > 0)
  and (.commit | length > 0) and .version == "1.0.0" and .environment == $env' <<<"$meta"
check "the sources still have their placeholders (the build doesn't edit site/)" grep -q BUILD_ID_PLACEHOLDER site/metadata.json

# --- redeploy -----------------------------------------------------------------------------------
echo; echo "== Redeploy"
old_css=$(grep '^assets/styles\.' <<<"$keys")
old_id=$(jq -r .buildId <<<"$meta")
cp -R site "$TMP/site"
printf '\n/* verify %s */\n' "$RANDOM" >>"$TMP/site/styles.css"
if SITE_DIR="$TMP/site" BUILD_ID=verify-1 ENVIRONMENT=$(tf output -raw environment) ./deploy.sh "$B" >"$TMP/deploy1" 2>&1; then
  keys2=$(a s3api list-objects-v2 --bucket "$B" --query 'Contents[].Key' --output text | tr '\t' '\n' | sort)
  new_css=$(grep '^assets/styles\.' <<<"$keys2")
  if [ -n "$new_css" ] && [ "$new_css" != "$old_css" ] && ! grep -qxF "$old_css" <<<"$keys2" && grep -qF "/$new_css" <<<"$(get index.html)"; then
    ok "changed CSS: new name $new_css, index.html points to it, the old file is gone"
  else bad "changed CSS: old $old_css, now $(tr '\n' ' ' <<<"$keys2")"; fi
  if [ "$(get metadata.json | jq -r .buildId)" = verify-1 ] && [ "$old_id" != verify-1 ]; then ok "metadata.json has the new build id"
  else bad "metadata.json still has build id $(get metadata.json | jq -r .buildId)"; fi
else bad "redeploy failed: $(tail -3 "$TMP/deploy1")"; fi
# And back to the real sources.
if BUILD_ID=verify-2 ENVIRONMENT=$(tf output -raw environment) ./deploy.sh "$B" >"$TMP/deploy2" 2>&1 \
  && [ "$(a s3api list-objects-v2 --bucket "$B" --query 'Contents[].Key' --output text | tr '\t' '\n' | sort)" = "$(cd build && find . -type f | sed 's#^\./##' | sort)" ]; then
  ok "deploying the sources again restores the original files"
else bad "redeploy of the sources: $(tail -3 "$TMP/deploy2")"; fi

# --- drift --------------------------------------------------------------------------------------
echo; echo "== Drift"
tf plan -detailed-exitcode -input=false -lock=false -no-color -var-file=localstack.tfvars >"$TMP/plan" 2>&1
rc=$?
if [ "$rc" = 0 ]; then ok "tofu plan: no changes"; else bad "tofu plan exit $rc (2 = changes, 1 = error)"; grep -E '^ +[~+-] (resource|[a-z_]+ += )|Error' "$TMP/plan" | head -10; fi

echo; echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
