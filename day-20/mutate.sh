#!/usr/bin/env bash
# Breaks the Day 20 setup on purpose; verify.sh must then fail. ./setup.sh repairs it.
#
#   ./mutate.sh page-env    the app reads its credentials from environment variables, as on the
#                           page, instead of the mounted Secret
#   ./mutate.sh broad-iam   External Secrets Operator may read every secret under day20/,
#                           the rotator's included
set -euo pipefail
cd "$(dirname "$0")"

CTX=kind-advent-day20
export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=us-east-1
export AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null
k() { kubectl --context "$CTX" "$@"; }
a() { aws --endpoint-url http://localhost:4566 "$@"; }

case "${1:-}" in
  page-env)
    # app-env's environment (secretKeyRef per key) on the app's deployment.
    env=$(k -n day20 get deployment app-env -o jsonpath='{.spec.template.spec.containers[0].env}')
    k -n day20 patch deployment app --type json \
      -p "[{\"op\": \"replace\", \"path\": \"/spec/template/spec/containers/0/env\", \"value\": $env}]"
    k -n day20 rollout status deployment/app --timeout=120s
    ;;
  broad-iam)
    a iam put-role-policy --role-name day20-external-secrets --policy-name read-app-secrets \
      --policy-document "$(jq -n '{Version: "2012-10-17", Statement: [{Effect: "Allow",
        Action: ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"],
        Resource: "arn:aws:secretsmanager:us-east-1:000000000000:secret:day20/*"}]}')"
    ;;
  *)
    sed -n '2,8p' "$0" >&2
    exit 2
    ;;
esac
echo "mutated: $1"
