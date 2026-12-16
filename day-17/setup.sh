#!/usr/bin/env bash
# Deploys Day 17 to LocalStack: no AWS account, no costs.
#
#   ./setup.sh               # start LocalStack, tofu init + apply
#   ./setup.sh down          # tofu destroy, stop LocalStack
#   ./setup.sh -var x=y ...  # extra arguments go to tofu apply
#
# Dummy credentials only, and the AWS CLI config files are not read: nothing here can reach a real
# AWS account by accident.
set -euo pipefail
cd "$(dirname "$0")"

export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=us-east-1
export AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null
tf() { tofu -chdir=terraform "$@"; }

if [ "${1:-}" = down ]; then
  if [ -n "$(docker compose ps --status running -q)" ]; then
    tf destroy -auto-approve -input=false -var-file=localstack.tfvars
  fi
  docker compose down
  exit 0
fi

docker compose up -d --wait
tf init -input=false >/dev/null
tf apply -auto-approve -input=false -var-file=localstack.tfvars "$@"
echo
echo "API: $(tf output -raw local_api_url)"
