#!/usr/bin/env bash
# Deploys the chart to dev, staging and prod (one namespace each) and verifies them, then runs
# the page's upgrade/rollback steps against dev. Idempotent: run it as often as you like.
#
#   ./verify.sh
#   KUBE_CONTEXT=my-cluster ./verify.sh
set -euo pipefail
cd "$(dirname "$0")"

KUBE_CONTEXT="${KUBE_CONTEXT:-kind-advent-day10}"
CHART=demo-app
RELEASE=demo-app

k() { kubectl --context "$KUBE_CONTEXT" "$@"; }
h() { helm --kube-context "$KUBE_CONTEXT" "$@"; }
pass() { printf '  \033[32mPASS\033[0m %s\n' "$*"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$*"; exit 1; }
check() { local what=$1; shift; if "$@"; then pass "$what"; else fail "$what"; fi; }
step() { printf '\n== %s\n' "$*"; }
ready() { k -n "$1" get deployment "$RELEASE" -o jsonpath='{.status.readyReplicas}'; }
revision() { h -n "$1" status "$RELEASE" -o json | jq -r .version; }
# GET / from inside a pod (the image has BusyBox wget): {"app": ..., "version": ...}
app_info() { k -n "$1" exec "deploy/$RELEASE" -- wget -qO- "http://localhost:3000/" | jq -r '"\(.app) \(.version)"'; }
pods() { k -n "$1" get pods -l "app.kubernetes.io/instance=$RELEASE,app.kubernetes.io/component!=test" -o jsonpath='{.items[*].metadata.name}'; }
# helm upgrade --install with --wait (Helm 4 doesn't wait for pods by default), then wait until
# the old pods of a rollout are gone too.
deploy() {
  local ns=$1; shift
  h upgrade --install "$RELEASE" "$CHART" -n "$ns" --wait --timeout 3m "$@" >/dev/null
  settle "$ns"
}
settle() {
  local ns=$1
  k -n "$ns" rollout status "deployment/$RELEASE" --timeout=120s >/dev/null
  local deadline=$((SECONDS + 60))
  while [[ $(k -n "$ns" get pods -l "app.kubernetes.io/instance=$RELEASE,app.kubernetes.io/component!=test" --no-headers | wc -l | tr -d ' ') != "$(ready "$ns")" ]]; do
    ((SECONDS < deadline)) || fail "old pods in $ns still terminating after 60 s"
    sleep 1
  done
}

step "Deploy every environment"
for env in dev staging prod; do
  ns="demo-$env"
  # The namespace enforces Pod Security "restricted": the chart's pods must meet it.
  k create namespace "$ns" --dry-run=client -o yaml \
    | k label --local -f - -o yaml pod-security.kubernetes.io/enforce=restricted pod-security.kubernetes.io/warn=restricted \
    | k apply --server-side -f - >/dev/null
  deploy "$ns" -f "$CHART/values-$env.yaml"
  check "$env: release deployed (revision $(revision "$ns"))" test "$(h -n "$ns" status "$RELEASE" -o json | jq -r .info.status)" = deployed
done

step "Each environment gets its own values"
declare_expected() { case $1 in dev) echo "1 Advent Demo App (dev)" ;; staging) echo "2 Advent Demo App (staging)" ;; prod) echo "3 Advent Demo App" ;; esac; }
for env in dev staging prod; do
  ns="demo-$env"
  read -r replicas name <<<"$(declare_expected "$env")"
  check "$env: $(ready "$ns") of $replicas pods ready" test "$(ready "$ns")" = "$replicas"
  info=$(app_info "$ns")
  check "$env: GET / answers \"$info\"" test "$info" = "$name 1.0.0"
  check "$env: helm test (GET /ready through the Service)" h -n "$ns" test "$RELEASE" --timeout 2m >/dev/null
done
check "prod: replicas come from the HPA (3-10), not from the Deployment" \
  test "$(k -n demo-prod get hpa "$RELEASE" -o jsonpath='{.spec.minReplicas}-{.spec.maxReplicas} {.status.currentReplicas}')" = "3-10 3"
check "staging: Ingress for demo-staging.example.com, PodDisruptionBudget" \
  test "$(k -n demo-staging get ingress,pdb -o name | wc -l | tr -d ' ')" = 2
check "dev: neither Ingress nor PodDisruptionBudget nor HPA" \
  test -z "$(k -n demo-dev get ingress,pdb,hpa -o name)"

step "Upgrade and rollback (dev)"
ns=demo-dev
rev=$(revision "$ns")
before=$(pods "$ns")
deploy "$ns" -f "$CHART/values-dev.yaml" --set replicaCount=3
check "upgrade to 3 replicas: revision $((rev + 1)), $(ready "$ns") pods ready" test "$(revision "$ns")/$(ready "$ns")" = "$((rev + 1))/3"
check "replica change only: the existing pod kept running (no config change, same checksum)" \
  grep -qw "$before" <<<"$(pods "$ns")"
h -n "$ns" rollback "$RELEASE" --wait --timeout 3m >/dev/null
settle "$ns"
check "rollback: revision $((rev + 2)) is revision $rev again, $(ready "$ns") pod ready" test "$(revision "$ns")/$(ready "$ns")" = "$((rev + 2))/1"
h -n "$ns" history "$RELEASE" --max 3 | sed 's/^/       /'

step "The page's 'helm upgrade --set replicaCount=2' without -f (dev)"
before=$(pods "$ns")
deploy "$ns" --set replicaCount=2
info=$(app_info "$ns")
check "the dev values are gone: GET / answers \"$info\", not \"Advent Demo App (dev)\"" test "$info" = "Advent Demo App 1.0.0"
check "helm get values: only replicaCount is left" test "$(h -n "$ns" get values "$RELEASE" -o json | jq -c .)" = '{"replicaCount":2}'
check "APP_NAME changed, so checksum/config changed and all pods were replaced" \
  test -z "$(comm -12 <(tr ' ' '\n' <<<"$before" | sort) <(pods "$ns" | tr ' ' '\n' | sort))"
deploy "$ns" -f "$CHART/values-dev.yaml"
check "back to the dev values: \"$(app_info "$ns")\", $(ready "$ns") pod" test "$(app_info "$ns")/$(ready "$ns")" = "Advent Demo App (dev) 1.0.0/1"

printf '\nAll checks passed.\n'
