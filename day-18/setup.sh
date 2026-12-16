#!/usr/bin/env bash
# Day 18 on LocalStack: the bucket from the Day 7 module, then the site deployed into it.
#
#   ./setup.sh               # start LocalStack, tofu apply, ./deploy.sh
#   ./setup.sh down          # tofu destroy, stop LocalStack
#   ./setup.sh -var x=y ...  # extra arguments go to tofu apply
#
# Dummy credentials only, and the AWS CLI config files are not read: nothing here can reach a real
# AWS account by accident.
set -euo pipefail
cd "$(dirname "$0")"

export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=us-east-1
export AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null
export ENDPOINT=http://localhost:4566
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
ENVIRONMENT=$(tf output -raw environment) ./deploy.sh "$(tf output -raw bucket_name)"
echo
echo "Site: $(tf output -raw site_url)"
