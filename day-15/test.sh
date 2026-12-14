#!/usr/bin/env bash
# Tests for deploy.sh, check-health.sh and backup.sh against the local kind cluster and registry.
#
#   ./cluster.sh up && ./test.sh
#
# Uses the dev, staging and prod namespaces of the cluster (deletes them first) and test versions
# with a unique suffix, so it can run again against the same registry.
set -uo pipefail

cd "$(dirname "$0")" || exit 1
CTX=kind-advent-day15
STAMP=$(date +%Y%m%d%H%M%S)
V1="1.0.0-test.$STAMP" V2="1.1.0-test.$STAMP" V3="1.2.0-test.$STAMP" V4="1.3.0-test.$STAMP"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/day15-test.XXXXXX")
export LOG_DIR="$TMP/logs" NO_COLOR=1
trap 'rm -rf "$TMP"' EXIT

pass=0 fail=0
ok() { printf '  PASS %s\n' "$*"; pass=$((pass + 1)); }
nok() { printf '  FAIL %s\n' "$*"; fail=$((fail + 1)); }
check() { local what=$1; shift; if "$@" >/dev/null 2>&1; then ok "$what"; else nok "$what"; fi; }
# expect_exit CODE DESCRIPTION CMD...: runs CMD (output in $TMP/out), checks its exit code
expect_exit() {
  local want=$1 what=$2 rc=0; shift 2
  "$@" >"$TMP/out" 2>&1 </dev/null || rc=$?
  if [ "$rc" -eq "$want" ]; then ok "$what (exit $rc)"; else nok "$what: exit $rc, expected $want"; sed 's/^/       /' "$TMP/out" | tail -n 15; fi
}
out_has() { grep -qE -- "$1" "$TMP/out"; }
# out_says PATTERN DESCRIPTION: the last command's output matches PATTERN
out_says() { if out_has "$1"; then ok "$2"; else nok "$2"; fi; }
# newest file matching a glob (names sort by time)
newest() { local f last=''; for f in "$@"; do [ -e "$f" ] && last=$f; done; echo "$last"; }
count() { local f n=0; for f in "$@"; do [ -e "$f" ] && n=$((n + 1)); done; echo "$n"; }
k() { kubectl --context "$CTX" "$@"; }
template_version() { k -n "myapp-$1" get deployment myapp -o jsonpath='{.spec.template.metadata.labels.app\.kubernetes\.io/version}' 2>/dev/null; }
latest_log() { newest "$LOG_DIR"/deploy-"$1"-*.log; }
# What the app in environment $1 reports, asked through its Service from inside the cluster.
# Not `kubectl run --rm -i`: attach can miss the output of a short command (Day 9). Run, wait, logs.
app_version() {
  local pod="probe-$RANDOM"
  k -n "myapp-$1" run "$pod" --image=curlimages/curl:8.24.0 --restart=Never \
    -- curl -s -m 5 --retry 3 --retry-all-errors http://myapp/version >/dev/null 2>&1
  k -n "myapp-$1" wait --for=jsonpath='{.status.phase}'=Succeeded "pod/$pod" --timeout=60s >/dev/null 2>&1
  k -n "myapp-$1" logs "$pod" 2>/dev/null | sed -n 's/.*"version":"\([^"]*\)".*/\1/p'
  k -n "myapp-$1" delete pod "$pod" --now >/dev/null 2>&1
}

# A config like dev.env with some keys replaced: write_config FILE KEY=VALUE...
write_config() {
  local file=$1 line kv; shift
  while IFS= read -r line; do
    for kv in "$@"; do
      [ "${kv%%=*}" != "${line%%=*}" ] || line=$kv
    done
    printf '%s\n' "$line"
  done <config/dev.env >"$file"
}

echo "Static checks"
if command -v shellcheck >/dev/null; then
  check "shellcheck" shellcheck -x deploy.sh check-health.sh backup.sh cluster.sh test.sh lib/common.sh
else
  echo "  SKIP shellcheck (not installed)"
fi
check "bash -n on every script" bash -n deploy.sh check-health.sh backup.sh cluster.sh lib/common.sh
if command -v kubeconform >/dev/null; then
  sed -e 's/__APP__/myapp/g' -e 's/__IMAGE__/localhost:5001\/myapp:1.0.0/' -e 's/__REPLICAS__/1/' \
    -e 's/__VERSION__/1.0.0/g' -e 's/__ENVIRONMENT__/dev/g' -e 's/__COMMIT__/abc/' k8s/app.yaml >"$TMP/rendered.yaml"
  check "kubeconform -strict on the rendered manifest" kubeconform -strict -kubernetes-version 1.37.0 "$TMP/rendered.yaml"
fi

echo "Inputs and configuration (no cluster needed)"
check "1. the scripts are executable" test -x deploy.sh -a -x check-health.sh -a -x backup.sh
expect_exit 0 "2. --help" ./deploy.sh --help
out_says '^Usage: deploy.sh' "help shows usage"
out_says '^Exit codes:' "help shows the exit codes"
expect_exit 2 "no arguments" ./deploy.sh
expect_exit 2 "3. invalid environment" ./deploy.sh invalid 1.0.0
expect_exit 2 "environment with a path in it" ./deploy.sh ../config/dev 1.0.0
expect_exit 2 "version 'latest'" ./deploy.sh dev latest
expect_exit 2 "version '1.0'" ./deploy.sh dev 1.0
expect_exit 2 "unknown option" ./deploy.sh --bogus dev 1.0.0
# shellcheck disable=SC2016 # the $(...) must reach the config file unexpanded
write_config "$TMP/inject.env" 'NAMESPACE=$(touch '"$TMP"'/pwned)'
expect_exit 2 "config value with \$(...)" ./deploy.sh --config "$TMP/inject.env" dev 1.0.0
check "the config value didn't run" test ! -e "$TMP/pwned"
write_config "$TMP/unknown.env" && echo "PATH=/tmp" >>"$TMP/unknown.env"
expect_exit 2 "unknown config key" ./deploy.sh --config "$TMP/unknown.env" dev 1.0.0
grep -v '^REPLICAS=' config/dev.env >"$TMP/missing.env"
expect_exit 2 "missing config key" ./deploy.sh --config "$TMP/missing.env" dev 1.0.0
write_config "$TMP/replicas.env" REPLICAS=0
expect_exit 2 "REPLICAS=0" ./deploy.sh --config "$TMP/replicas.env" dev 1.0.0
mkdir -p "$TMP/bin"
for c in bash date mkdir dirname cat sed grep tr id hostname mktemp rm sort head tail; do
  p=$(command -v "$c") && ln -sf "$p" "$TMP/bin/$c"
done
expect_exit 3 "prerequisites: no kubectl, docker, curl, git on PATH" env PATH="$TMP/bin" ./deploy.sh dev 1.0.0
out_says 'Missing commands:.*kubectl' "lists the missing commands"
NO_COLOR=1 ./deploy.sh --help >"$TMP/out" 2>&1
check "no color codes with NO_COLOR" bash -c "! grep -q $'\033' '$TMP/out'"
FORCE_COLOR=1 ./deploy.sh invalid 1.0.0 >"$TMP/out" 2>&1
check "color codes with FORCE_COLOR" grep -q $'\033\[31m' "$TMP/out"

echo "Cluster: $CTX"
if ! k get --raw /readyz >/dev/null 2>&1; then
  echo "  cluster $CTX not reachable: run ./cluster.sh up"
  exit 1
fi
for e in dev staging prod; do k delete namespace "myapp-$e" --ignore-not-found --wait=true >/dev/null; done

echo "Dry run"
expect_exit 0 "4. dry run of $V1 to dev" ./deploy.sh --dry-run dev "$V1"
check "dry run created no namespace" bash -c "! kubectl --context $CTX get namespace myapp-dev"
check "dry run pushed no image" bash -c "! docker buildx imagetools inspect localhost:5001/myapp:$V1"
check "5. log file written" test -f "$(latest_log dev)"

echo "Deploy, update, roll back"
expect_exit 0 "first deployment: $V1 to dev" ./deploy.sh dev "$V1"
out_says "No current deployment" "knows it's the first deployment"
check "check-health.sh dev: healthy" ./check-health.sh dev app=myapp
check "the app reports $V1" test "$(app_version dev)" = "$V1"
digest=$(docker buildx imagetools inspect "localhost:5001/myapp:$V1" --format '{{.Manifest.Digest}}')
check "the deployment uses the image by digest" test "$(k -n myapp-dev get deploy myapp -o jsonpath='{.spec.template.spec.containers[0].image}')" = "localhost:5001/myapp@$digest"

expect_exit 0 "dry run of $V2 against the running $V1" ./deploy.sh --dry-run dev "$V2"
out_says "app.kubernetes.io/version: $V2" "dry run shows the diff"
check "dry run changed nothing ($V1 still runs)" test "$(template_version dev)" = "$V1"

expect_exit 0 "update: $V2 to dev" ./deploy.sh dev "$V2"
check "the app reports $V2" test "$(app_version dev)" = "$V2"
check "rollout history has both versions" bash -c "kubectl --context $CTX -n myapp-dev rollout history deploy/myapp | grep -q $V1 && kubectl --context $CTX -n myapp-dev rollout history deploy/myapp | grep -q $V2"

# A version whose /health fails: readiness never passes, the rollout exceeds its progress deadline.
cp -R app "$TMP/broken-app"
perl -0pi -e 's/fmt.Fprintln\(w, "ok"\)/http.Error(w, "broken on purpose", http.StatusInternalServerError)/' "$TMP/broken-app/main.go"
write_config "$TMP/broken.env" "APP_DIR=$TMP/broken-app" "MANIFEST=$PWD/k8s/app.yaml"
expect_exit 1 "6. broken $V3 to dev fails" ./deploy.sh --config "$TMP/broken.env" dev "$V3"
out_says "Rolled back to revision" "it rolled back"
check "dev runs $V2 again (pod template)" test "$(template_version dev)" = "$V2"
check "the app reports $V2" test "$(app_version dev)" = "$V2"
check "check-health.sh dev: healthy after the rollback" ./check-health.sh dev app=myapp
check "diagnostics (events) are in the log" grep -q 'Readiness probe failed' "$(latest_log dev)"

# The cluster rejects the manifest: the apply fails, nothing changes.
perl -pe 's/^  revisionHistoryLimit: 10$/  revisionHistoryLimit: 10\n  bogusField: 1/' k8s/app.yaml >"$TMP/bad-manifest.yaml"
write_config "$TMP/badmanifest.env" "MANIFEST=$TMP/bad-manifest.yaml" "APP_DIR=$PWD/app"
expect_exit 1 "manifest with an unknown field fails" ./deploy.sh --config "$TMP/badmanifest.env" dev "$V2"
check "dev still runs $V2" test "$(template_version dev)" = "$V2"

echo "Promotion, confirmation, lock"
expect_exit 0 "$V2 to staging" ./deploy.sh staging "$V2"
out_says "already in the registry.*not rebuilding" "staging reuses the image from dev (no rebuild)"
check "staging and dev run the same digest" test "$(k -n myapp-staging get deploy myapp -o jsonpath='{.spec.template.spec.containers[0].image}')" = "$(k -n myapp-dev get deploy myapp -o jsonpath='{.spec.template.spec.containers[0].image}')"
expect_exit 2 "prod without --yes and without a terminal is refused" ./deploy.sh prod "$V2"
check "nothing was created in prod" bash -c "! kubectl --context $CTX get namespace myapp-prod"
expect_exit 0 "prod with --yes" ./deploy.sh --yes prod "$V2"
check "check-health.sh prod: 3/3" bash -c "./check-health.sh prod app=myapp | grep -q 'Ready: 3/3'"

sleep 300 & live=$!
mkdir -p .locks/deploy-dev && echo "$live" >.locks/deploy-dev/pid
expect_exit 1 "a second deployment to dev while one runs" ./deploy.sh --dry-run dev "$V2"
out_says "Another deployment to dev is running" "names the running deployment"
kill "$live" 2>/dev/null; wait "$live" 2>/dev/null
expect_exit 0 "a stale lock (process gone) is taken over" ./deploy.sh --dry-run dev "$V2"
out_says "Removing stale lock" "warns about the stale lock"
check "the lock is released afterwards" test ! -e .locks/deploy-dev

echo "Signals"
./deploy.sh --config "$TMP/broken.env" dev "$V4" >"$TMP/term.out" 2>&1 </dev/null &
pid=$!
for _ in $(seq 1 120); do grep -q "Waiting for rollout" "$TMP/term.out" 2>/dev/null && break; sleep 1; done
sleep 3
start=$(date +%s)
kill -TERM "$pid"
rc=0; wait "$pid" || rc=$?
took=$(($(date +%s) - start))
cp "$TMP/term.out" "$TMP/out"
check "SIGTERM during the rollout: exit 143 (got $rc)" test "$rc" -eq 143
out_says "Received SIGTERM" "the signal is logged"
out_says "Rolled back to revision" "rolled back after SIGTERM (in ${took}s)"
# Foreground commands (no background + wait in run) delay the trap until the rollout gives up:
# measured 58s instead of 1s. The limit must be well below the 60s progress deadline.
check "SIGTERM handled right away, not after the rollout gives up (<15s)" test "$took" -lt 15
check "dev runs $V2 again" test "$(template_version dev)" = "$V2"

echo "Logs"
check "no color codes in any log file" bash -c "! grep -l $'\033' '$LOG_DIR'/*.log"
check "every deployment command is in the log" grep -q 'DETAIL\] \$ kubectl --context' "$(latest_log staging)"
# The ERR trap is for bugs: a handled failure (e.g. "image not in the registry yet") must not show up.
check "no 'Unexpected error' in any log" bash -c "! grep -l 'Unexpected error' '$LOG_DIR'/*.log"

echo "check-health.sh"
k -n myapp-dev create deployment sick --image=localhost:5001/does-not-exist:1 >/dev/null
sleep 10
expect_exit 1 "a pod that can't pull its image" ./check-health.sh dev app=sick
out_says "ErrImagePull|ImagePullBackOff" "shows the reason"
k -n myapp-dev delete deployment sick >/dev/null
expect_exit 1 "no pods match" ./check-health.sh dev app=nothing
expect_exit 3 "namespace doesn't exist" ./check-health.sh --context "$CTX" no-such-namespace app=myapp
expect_exit 2 "usage error" ./check-health.sh dev

echo "backup.sh"
expect_exit 0 "backup of all environments" ./backup.sh --dest "$TMP/backups" --keep 2
archive=$(newest "$TMP"/backups/backup-*.tar.gz)
check "archive and checksum exist" test -f "$archive" -a -f "$archive.sha256"
check "checksum matches" bash -c "cd '$TMP/backups' && { sha256sum -c '$(basename "$archive").sha256' 2>/dev/null || shasum -a 256 -c '$(basename "$archive").sha256'; }"
check "no Secrets in the archive" bash -c "! tar -tzf '$archive' | grep -q secrets"
for e in dev staging prod; do
  out_has "$CTX/myapp-$e: 2 resource" || { nok "backup of $e"; continue; }
  ok "backup has $e (Deployment and Service)"
done
mkdir "$TMP/restore" && tar -xzf "$archive" -C "$TMP/restore"
k -n myapp-dev delete deployment,service myapp --wait=true >/dev/null
k apply -f "$TMP"/restore/backup-*/"$CTX"/myapp-dev/ >/dev/null && k -n myapp-dev rollout status deploy/myapp --timeout=90s >/dev/null
check "restore: dev is healthy again" ./check-health.sh dev app=myapp
check "restore: the app reports $V2" test "$(app_version dev)" = "$V2"
sleep 1; ./backup.sh --dest "$TMP/backups" --keep 2 >/dev/null; sleep 1; ./backup.sh --dest "$TMP/backups" --keep 2 >"$TMP/out" 2>&1
check "retention keeps 2 archives" test "$(count "$TMP"/backups/backup-*.tar.gz)" = 2
expect_exit 1 "backup of a namespace that doesn't exist" ./backup.sh --context "$CTX" -n no-such-namespace --dest "$TMP/backups"

echo
if [ "$fail" -eq 0 ]; then
  echo "All $pass tests passed."
else
  echo "$fail of $((pass + fail)) tests failed."
  exit 1
fi
