#!/usr/bin/env bash
# Breaks the LocalStack deployment on purpose; ./verify.sh must fail afterwards, ./setup.sh repairs.
#
#   ./mutate.sh page-deploy     # deploy the way the page's workflow does
#   ./mutate.sh public-policy   # a bucket policy that lets anyone read
set -euo pipefail
cd "$(dirname "$0")"

export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=us-east-1
export AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null
a() { aws --endpoint-url "${ENDPOINT:-http://localhost:4566}" "$@"; }
B=$(tofu -chdir=terraform output -raw bucket_name)

case ${1:-} in
  page-deploy)
    # The page's repository layout (site files at the top, next to deploy.sh, README.md,
    # terraform/ and .github/) and the two steps of its workflow, unchanged apart from the endpoint.
    repo=$(mktemp -d); trap 'rm -rf "$repo"' EXIT
    cp site/index.html site/styles.css site/app.js site/metadata.json page/deploy.sh "$repo/"
    echo "# Static site" >"$repo/README.md"
    mkdir -p "$repo/terraform" "$repo/.github/workflows"
    cp page/main.tf page/variables.tf "$repo/terraform/"
    cp page/deploy.yml "$repo/.github/workflows/"
    cd "$repo"
    sed -i.bak "s/BUILD_ID_PLACEHOLDER/42/g" metadata.json
    sed -i.bak "s/DEPLOY_TIME_PLACEHOLDER/$(date -u +%Y-%m-%dT%H:%M:%SZ)/g" metadata.json
    rm -f metadata.json.bak
    a s3 sync . "s3://$B" \
      --exclude ".git/*" \
      --exclude ".github/*" \
      --exclude "README.md" \
      --exclude "terraform/*" \
      --delete --only-show-errors
    a s3 ls "s3://$B" --recursive
    ;;
  public-policy)
    a s3api put-bucket-policy --bucket "$B" --policy "$(jq -nc --arg b "$B" '{
      Version: "2012-10-17",
      Statement: [{Sid: "PublicRead", Effect: "Allow", Principal: "*", Action: "s3:GetObject", Resource: "arn:aws:s3:::\($b)/*"}]}')"
    echo "bucket $B: anyone may read"
    ;;
  *)
    echo "usage: $0 page-deploy|public-policy" >&2
    exit 1
    ;;
esac
