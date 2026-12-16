#!/usr/bin/env bash
# Builds Day 20 locally: kind cluster, LocalStack, PostgreSQL, the secrets and the rotation function
# (OpenTofu), the database roles, External Secrets Operator and the app. Safe to run again.
#
#   ./setup.sh          # everything
#   ./setup.sh down     # delete the cluster, LocalStack and the database
#
# Dummy AWS credentials only, and the AWS CLI config files are not read: nothing here can reach a
# real AWS account by accident. No secret value is printed.
set -euo pipefail
cd "$(dirname "$0")"

CLUSTER=advent-day20
CTX=kind-$CLUSTER
APP_IMAGE=day20-app:1.0.0
ESO_VERSION=2.15.0
ENDPOINT=http://localhost:4566
export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=us-east-1
export AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null
k() { kubectl --context "$CTX" "$@"; }
h() { helm --kube-context "$CTX" "$@"; }
a() { aws --endpoint-url "$ENDPOINT" "$@"; }
tf() { tofu -chdir=terraform "$@"; }
random() { head -c 48 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c "$1"; }

if [ "${1:-}" = down ]; then
  kind delete cluster --name "$CLUSTER"
  [ -f .cluster/pg-superuser-password ] && docker compose down -v
  rm -rf .cluster terraform/terraform.tfstate* terraform/build rotation/build
  exit 0
fi

echo "--- local keys (.cluster/, ignored by git)"
mkdir -p .cluster && chmod 700 .cluster
if [ ! -f .cluster/encryption.yaml ]; then
  # The key that encrypts Secrets in etcd. On a real cluster: a KMS provider, not a file.
  (umask 077; cat >.cluster/encryption.yaml <<EOF
apiVersion: apiserver.config.k8s.io/v1
kind: EncryptionConfiguration
resources:
  - resources: ["secrets"]
    providers:
      - secretbox:
          keys:
            - name: key1
              secret: $(head -c 32 /dev/urandom | base64)
      - identity: {}
EOF
  )
fi
if [ ! -f .cluster/pg-superuser-password ]; then
  # Readable for the postgres user in the container; the directory keeps other local users out.
  random 32 >.cluster/pg-superuser-password && chmod 644 .cluster/pg-superuser-password
fi

echo "--- kind cluster"
grep -qx "$CLUSTER" <<<"$(kind get clusters 2>/dev/null)" || kind create cluster --config cluster/kind-config.yaml
k wait --for=condition=Ready nodes --all --timeout=120s >/dev/null

echo "--- LocalStack and PostgreSQL"
docker compose up -d --wait

echo "--- rotation function"
rm -rf rotation/build && mkdir -p rotation/build
python3 -m pip install -q --disable-pip-version-check --no-compile --target rotation/build \
  -r rotation/requirements.txt
cp rotation/lambda_function.py rotation/build/

echo "--- secrets, KMS key, rotation, IAM (OpenTofu)"
# The API key would come from the API's owner. Here: random values, passed in once, stored nowhere
# but in Secrets Manager.
if ! a secretsmanager describe-secret --secret-id day20/api/key >/dev/null 2>&1; then
  TF_VAR_api_key="demo-$(random 24)" TF_VAR_api_secret=$(random 40)
  export TF_VAR_api_key TF_VAR_api_secret
else
  export TF_VAR_api_key=unchanged TF_VAR_api_secret=unchanged # write-only, sent only on a version bump
fi
tf init -input=false >/dev/null
# A new database has no roles yet: secrets first, rotation after the roles exist (rotation.tf).
db_ready() {
  [ "$(docker exec day20-postgres psql -U postgres -d app -tAc "SELECT 1 FROM pg_roles WHERE rolname = 'rotator'")" = 1 ]
}
if db_ready; then rotation=true; else rotation=false; fi
tf apply -auto-approve -input=false -var-file=localstack.tfvars -var rotation_enabled=$rotation

echo "--- database roles and the app's first credentials"
# Only for a new database; after that the rotation function owns the app's password.
#   rotator  may create roles and set passwords of app, app_clone; inherits none of their rights
#   app_rw   the app's privileges; app and app_clone (created by the first rotation) are members
if ! db_ready; then
  rotator_pw=$(a secretsmanager get-secret-value --secret-id day20/database/rotator --query SecretString --output text | jq -r .password)
  # Letters and digits only, as long as the rotation function's: nothing that needs quoting.
  app_pw=$(a secretsmanager get-random-password --password-length 32 --exclude-punctuation \
    --query RandomPassword --output text)
  # Secret values go through stdin and files, not the command line (visible in `ps`).
  jq -n --argjson db "$(tf output -json db)" --arg pw "$app_pw" --arg master "$(tf output -raw rotator_secret_arn)" \
    '$db + {username: "app", password: $pw, masterarn: $master}' >.cluster/app-secret.json
  a secretsmanager put-secret-value --secret-id day20/database/app \
    --secret-string file://.cluster/app-secret.json >/dev/null
  rm -f .cluster/app-secret.json
  docker exec -i day20-postgres psql -q -v ON_ERROR_STOP=1 -U postgres -d app <<EOF
\set rotator_pw '$rotator_pw'
\set app_pw '$app_pw'
CREATE ROLE rotator WITH LOGIN CREATEROLE PASSWORD :'rotator_pw';
CREATE ROLE app_rw NOLOGIN;
CREATE ROLE app WITH LOGIN PASSWORD :'app_pw' IN ROLE app_rw;
GRANT app_rw, app TO rotator WITH ADMIN TRUE, INHERIT FALSE, SET FALSE;
REVOKE CONNECT ON DATABASE app FROM PUBLIC;
GRANT CONNECT ON DATABASE app TO app_rw, rotator;
CREATE TABLE visits (id bigserial PRIMARY KEY, at timestamptz NOT NULL DEFAULT now(),
                     by_user text NOT NULL DEFAULT current_user);
GRANT SELECT, INSERT ON visits TO app_rw;
GRANT USAGE ON SEQUENCE visits_id_seq TO app_rw;
EOF
  unset rotator_pw app_pw
  echo "created rotator, app_rw and app; the app's first credentials are in day20/database/app"
fi
if [ "$rotation" = false ]; then
  echo "--- rotation on (rotates once now)"
  tf apply -auto-approve -input=false -var-file=localstack.tfvars
  # Enabling rotation succeeds even when the function can't run; the user name tells.
  user=$(a secretsmanager get-secret-value --secret-id day20/database/app --query SecretString --output text | jq -r .username)
  if [ "$user" != app_clone ]; then
    echo "The first rotation didn't happen (user: $user). The function's log:" >&2
    a logs tail /aws/lambda/day20-rotate-db --since 10m 2>&1 | tail -20 >&2 || true
    exit 1
  fi
  echo "first rotation done: app -> app_clone"
fi
unset TF_VAR_api_key TF_VAR_api_secret

echo "--- External Secrets Operator $ESO_VERSION"
h repo add external-secrets https://charts.external-secrets.io --force-update >/dev/null
h upgrade --install external-secrets external-secrets/external-secrets --version "$ESO_VERSION" \
  -n external-secrets --create-namespace -f k8s/external-secrets-values.yaml --wait --timeout 5m >/dev/null

echo "--- app"
docker build -q -t "$APP_IMAGE" app/ >/dev/null
kind load docker-image "$APP_IMAGE" --name "$CLUSTER" >/dev/null

k apply -f k8s/namespace.yaml
# LocalStack's dummy keys (see k8s/secret-store.yaml); not a secret, and nothing else is created
# by hand.
k -n day20 create secret generic aws-credentials --from-literal=access-key-id=test \
  --from-literal=secret-access-key=test --dry-run=client -o yaml | k apply -f -
k apply -f k8s/secret-store.yaml -f k8s/external-secrets.yaml
k -n day20 wait --for=condition=Ready externalsecret --all --timeout=120s
k apply -f k8s/app.yaml
k -n day20 rollout status deployment/app --timeout=120s
k -n day20 rollout status deployment/app-env --timeout=120s
k -n day20 get externalsecret,secret,pods
