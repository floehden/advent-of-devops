#!/usr/bin/env bash
# Builds the site from site/ into build/ and deploys it to the bucket.
#
#   ./deploy.sh <bucket> [<cloudfront-distribution-id>]
#
#   ENDPOINT=http://localhost:4566   send every AWS call there (LocalStack)
#   SITE_DIR=site                    where the sources are
#   BUILD_ID=...                     shown on the page; default: the CI run number or local-<time>
#   ENVIRONMENT=dev                  written to metadata.json (default: what site/metadata.json says)
#
# Build: CSS and JS get the hash of their content in the name (styles.3f2a9c01de.css) and the
# HTML points to them; metadata.json is generated, the sources stay untouched.
# Upload, in this order, so a visitor never gets HTML that points to a missing file:
#   1. assets  Cache-Control: a year, immutable (new content gets a new name)
#   2. metadata.json, then the HTML  Cache-Control: no-cache (always revalidated)
#   3. delete what the new build doesn't have (old assets, files that no longer exist)
#   4. invalidate the HTML and metadata paths in CloudFront, if a distribution is given
set -euo pipefail
cd "$(dirname "$0")"

BUCKET=${1:?usage: ./deploy.sh <bucket> [<cloudfront-distribution-id>]}
DISTRIBUTION=${2:-}
SITE_DIR=${SITE_DIR:-site}
BUILD=build
BUILD_ID=${BUILD_ID:-${GITHUB_RUN_NUMBER:-local-$(date +%s)}}
aws() { command aws ${ENDPOINT:+--endpoint-url "$ENDPOINT"} "$@"; }

# --- build ----------------------------------------------------------------------------------------
rm -rf "$BUILD"
mkdir -p "$BUILD/assets"

rewrites=()
for src in "$SITE_DIR"/*.css "$SITE_DIR"/*.js; do
  [ -e "$src" ] || continue
  file=${src##*/} base=${file%.*} ext=${file##*.}
  hash=$(shasum -a 256 "$src" | cut -c1-10)
  cp "$src" "$BUILD/assets/$base.$hash.$ext"
  # href="styles.css", src="/app.js" -> "/assets/<name>.<hash>.<ext>"
  rewrites+=(-e "s#(href|src)=\"/?${base}\\.${ext}\"#\\1=\"/assets/${base}.${hash}.${ext}\"#g")
done

for src in "$SITE_DIR"/*.html; do
  sed -E "${rewrites[@]}" "$src" >"$BUILD/${src##*/}"
done

commit=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)
jq --arg id "$BUILD_ID" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg commit "$commit" \
  --arg env "${ENVIRONMENT:-}" \
  '.buildId = $id | .deployedAt = $at | .commit = $commit | if $env != "" then .environment = $env else . end' \
  "$SITE_DIR/metadata.json" >"$BUILD/metadata.json"

# Every local reference in the HTML must exist in the build, or the deploy stops here.
missing=0
while read -r ref; do
  [ -f "$BUILD/$ref" ] || { echo "missing in build: $ref" >&2; missing=1; }
done < <(grep -ohE '(href|src)="/assets/[^"]+"' "$BUILD"/*.html | sed -E 's/.*="\/(.*)"/\1/' | sort -u)
if grep -qE '(href|src)="[^"/:#][^":]*\.(css|js)"' "$BUILD"/*.html; then
  echo "an HTML file still points to a CSS or JS file that wasn't fingerprinted" >&2; missing=1
fi
[ "$missing" = 0 ] || exit 1
echo "built $(find "$BUILD" -type f | wc -l | tr -d ' ') files (build $BUILD_ID, commit $commit)"

# --- upload ---------------------------------------------------------------------------------------
s3="s3://$BUCKET"
# Content types set explicitly: guessing differs between systems, and app.js contains UTF-8.
immutable="public, max-age=31536000, immutable"
aws s3 cp "$BUILD/assets" "$s3/assets" --recursive --only-show-errors --exclude "*" --include "*.css" \
  --content-type "text/css; charset=utf-8" --cache-control "$immutable"
aws s3 cp "$BUILD/assets" "$s3/assets" --recursive --only-show-errors --exclude "*" --include "*.js" \
  --content-type "text/javascript; charset=utf-8" --cache-control "$immutable"
aws s3 cp "$BUILD/metadata.json" "$s3/metadata.json" --only-show-errors \
  --content-type "application/json" --cache-control "no-cache"
aws s3 cp "$BUILD" "$s3" --recursive --only-show-errors --exclude "*" --include "*.html" \
  --content-type "text/html; charset=utf-8" --cache-control "no-cache"

# Objects the build doesn't have: old fingerprinted assets, removed pages. Versioning keeps them
# for the bucket's noncurrent-version period.
stale=$(comm -13 <(cd "$BUILD" && find . -type f | sed 's#^\./##' | sort) \
  <(aws s3api list-objects-v2 --bucket "$BUCKET" --query 'Contents[].Key' --output text | tr '\t' '\n' | grep -v '^None$' | sort))
for key in $stale; do
  aws s3 rm "$s3/$key" --only-show-errors
done
echo "uploaded to $s3, removed $(echo "$stale" | grep -c . || true) stale objects"

# --- CDN ------------------------------------------------------------------------------------------
# Fingerprinted assets never change under their name, so only the rest needs invalidating.
if [ -n "$DISTRIBUTION" ]; then
  paths=(/)
  while read -r p; do paths+=("$p"); done < <(cd "$BUILD" && find . -maxdepth 1 -type f | sed 's#^\.##' | sort)
  id=$(aws cloudfront create-invalidation --distribution-id "$DISTRIBUTION" --paths "${paths[@]}" \
    --query Invalidation.Id --output text)
  echo "invalidating ${paths[*]} ($id)"
  aws cloudfront wait invalidation-completed --distribution-id "$DISTRIBUTION" --id "$id"
  echo "invalidation $id completed"
fi
