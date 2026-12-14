#!/usr/bin/env bash
# deploy.sh: build, push and deploy myapp to Kubernetes, verify it, roll back on failure.
# Run ./deploy.sh --help for usage. Works with bash 3.2 (macOS) and later.
set -Eeuo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

readonly EXIT_OK=0 EXIT_FAILED=1 EXIT_USAGE=2 EXIT_PREREQ=3 EXIT_ROLLBACK_FAILED=4
readonly CONFIG_KEYS="KUBE_CONTEXT NAMESPACE REGISTRY IMAGE_NAME APP_NAME REPLICAS ROLLOUT_TIMEOUT CONFIRM APP_DIR MANIFEST"

usage() {
  cat <<EOF
Usage: $(basename "$0") [options] <environment> <version>

Builds the image for <version> (unless the registry already has it), pushes it, deploys it to the
environment's namespace, waits for the rollout, and verifies that every pod runs the new image and
that the app reports <version>. If anything fails after the deployment has started, it rolls back
to the previous revision.

Arguments:
  environment   an environment with a config file in config/: $(list_environments)
  version       semantic version, e.g. 1.2.3 or 1.2.3-rc.1 (no "latest": tags are never reused)

Options:
  -n, --dry-run        change nothing: check prerequisites and config, render the manifest,
                       validate it against the cluster (server-side dry run) and show the diff
  -y, --yes            don't ask for confirmation (environments with CONFIRM=true)
  -c, --config FILE    use FILE instead of config/<environment>.env
      --no-color       no colors (also: NO_COLOR=1)
  -h, --help           show this help

Environment variables:
  LOG_DIR   where log files go (default: logs/ next to this script)
  NO_COLOR  disable colors; FORCE_COLOR enables them even without a terminal

Exit codes:
  0  deployed and verified (or dry run passed)
  1  deployment failed and was rolled back
  2  usage or configuration error, or confirmation refused
  3  a prerequisite is missing
  4  deployment failed and the rollback failed too: the environment needs attention
  130/143  interrupted (SIGINT/SIGTERM); a started deployment is rolled back first

Examples:
  $(basename "$0") --dry-run dev 1.0.0
  $(basename "$0") dev 1.0.0
  $(basename "$0") --yes prod 1.0.0
EOF
}

list_environments() {
  local f names=''
  for f in "$SCRIPT_DIR"/config/*.env; do
    [ -e "$f" ] || continue
    f=${f##*/}
    names="$names${names:+, }${f%.env}"
  done
  echo "${names:-none}"
}

die_usage() { log_error "$*"; echo "Run $(basename "$0") --help for usage." >&2; exit "$EXIT_USAGE"; }

# ---------------------------------------------------------------------------------------------
# State. EXIT is the single place that decides about rollback: whatever ends the script after the
# manifest was applied (a failed step, an unexpected error, a signal) rolls back, unless the
# deployment was verified.
# ---------------------------------------------------------------------------------------------
COMMIT='' IMAGE_TAG='' ENVIRONMENT='' VERSION='' DRY_RUN=false ASSUME_YES=false CONFIG_FILE=''
STATE=init            # init -> applied -> verified
PREV_REVISION=''      # deployment revision before this run ('' = first deployment)
PREV_VERSION=''
IMAGE_REF=''          # registry/name@sha256:... once known
LOCK_DIR='' PF_PID='' PF_LOG='' RENDERED='' INTERRUPTED=''

parse_args() {
  local positional=()
  while [ $# -gt 0 ]; do
    case "$1" in
      -h | --help) setup_colors; usage; exit "$EXIT_OK" ;;
      -n | --dry-run) DRY_RUN=true ;;
      -y | --yes) ASSUME_YES=true ;;
      -c | --config)
        [ $# -ge 2 ] || die_usage "$1 needs a file"
        CONFIG_FILE=$2; shift ;;
      --config=*) CONFIG_FILE=${1#*=} ;;
      --no-color) export NO_COLOR=1 ;;
      --) shift; while [ $# -gt 0 ]; do positional+=("$1"); shift; done; break ;;
      -*) die_usage "Unknown option: $1" ;;
      *) positional+=("$1") ;;
    esac
    shift
  done
  setup_colors
  [ "${#positional[@]}" -eq 2 ] || die_usage "Expected <environment> <version>, got ${#positional[@]} argument(s)"
  ENVIRONMENT=${positional[0]}
  VERSION=${positional[1]}
}

validate_inputs() {
  local env_re='^[a-z][a-z0-9-]{0,30}$'
  local semver_re='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[0-9A-Za-z][0-9A-Za-z.-]*)?$'
  [[ $ENVIRONMENT =~ $env_re ]] || die_usage "Invalid environment '$ENVIRONMENT'"
  [[ $VERSION =~ $semver_re ]] || die_usage "Invalid version '$VERSION': use semantic versioning, e.g. 1.2.3"
  [ "${#VERSION}" -le 63 ] || die_usage "Version is longer than 63 characters (Kubernetes label limit)"

  if [ -z "$CONFIG_FILE" ]; then
    CONFIG_FILE="$SCRIPT_DIR/config/$ENVIRONMENT.env"
    [ -f "$CONFIG_FILE" ] || die_usage "Unknown environment '$ENVIRONMENT' (configured: $(list_environments))"
  fi
  [ -f "$CONFIG_FILE" ] || die_usage "Config file not found: $CONFIG_FILE"
  read_config "$CONFIG_KEYS" "$CONFIG_FILE" || die_usage "Invalid config file"

  local k var missing=''
  for k in $CONFIG_KEYS; do
    var=CFG_$k
    [ -n "${!var:-}" ] || missing="$missing $k"
  done
  [ -z "$missing" ] || die_usage "$CONFIG_FILE: missing:$missing"

  [[ $CFG_NAMESPACE =~ ^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$ ]] || die_usage "NAMESPACE '$CFG_NAMESPACE' isn't a valid namespace name"
  [[ $CFG_APP_NAME =~ ^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$ ]] || die_usage "APP_NAME '$CFG_APP_NAME' isn't a valid name"
  [[ $CFG_REPLICAS =~ ^[1-9][0-9]?$ ]] || die_usage "REPLICAS must be 1-99, got '$CFG_REPLICAS'"
  [[ $CFG_ROLLOUT_TIMEOUT =~ ^[1-9][0-9]*s$ ]] || die_usage "ROLLOUT_TIMEOUT must be seconds like 120s, got '$CFG_ROLLOUT_TIMEOUT'"
  case "$CFG_CONFIRM" in true | false) ;; *) die_usage "CONFIRM must be true or false" ;; esac
  [[ $CFG_REGISTRY =~ ^[a-z0-9.-]+(:[0-9]+)?(/[a-z0-9._-]+)*$ ]] || die_usage "Invalid REGISTRY '$CFG_REGISTRY'"
  [[ $CFG_IMAGE_NAME =~ ^[a-z0-9]+([._/-][a-z0-9]+)*$ ]] || die_usage "Invalid IMAGE_NAME '$CFG_IMAGE_NAME'"

  case "$CFG_APP_DIR" in /*) ;; *) CFG_APP_DIR="$SCRIPT_DIR/$CFG_APP_DIR" ;; esac
  case "$CFG_MANIFEST" in /*) ;; *) CFG_MANIFEST="$SCRIPT_DIR/$CFG_MANIFEST" ;; esac
  [ -f "$CFG_APP_DIR/Dockerfile" ] || die_usage "No Dockerfile in APP_DIR $CFG_APP_DIR"
  [ -f "$CFG_MANIFEST" ] || die_usage "MANIFEST not found: $CFG_MANIFEST"

  IMAGE_TAG="$CFG_REGISTRY/$CFG_IMAGE_NAME:$VERSION"
}

setup_logging() {
  local dir=${LOG_DIR:-$SCRIPT_DIR/logs}
  mkdir -p "$dir" || { log_error "Can't create log directory $dir"; exit "$EXIT_USAGE"; }
  LOG_FILE="$dir/deploy-$ENVIRONMENT-$(date +%Y%m%d-%H%M%S).log"
  : >"$LOG_FILE" || { log_error "Can't write $LOG_FILE"; exit "$EXIT_USAGE"; }
}

# kubectl for the environment, always with an explicit context: never the "current" one.
k() { kubectl --context "$CFG_KUBE_CONTEXT" -n "$CFG_NAMESPACE" "$@"; }

# ---------------------------------------------------------------------------------------------
# Steps. Each returns non-zero on failure and main() decides what happens.
# Note: `set -e` is ignored inside a function called as `step || ...`, so every command that can
# fail is checked explicitly here.
# ---------------------------------------------------------------------------------------------
check_prerequisites() {
  log_info "Checking prerequisites..."
  local cmd missing=''
  for cmd in docker kubectl curl git; do
    have "$cmd" || missing="$missing $cmd"
  done
  if [ -n "$missing" ]; then
    log_error "Missing commands:$missing"
    return 1
  fi
  if ! run docker version --format 'client {{.Client.Version}}, server {{.Server.Version}}'; then
    log_error "Docker isn't running or not reachable"
    return 1
  fi
  if ! run docker buildx version; then
    log_error "docker buildx is missing (needed to read image digests from the registry)"
    return 1
  fi
  if ! grep -qx "$CFG_KUBE_CONTEXT" <<<"$(kubectl config get-contexts -o name 2>/dev/null)"; then
    log_error "kubectl context '$CFG_KUBE_CONTEXT' doesn't exist"
    return 1
  fi
  if ! run kubectl --context "$CFG_KUBE_CONTEXT" get --raw /readyz --request-timeout=10s; then
    log_error "Cluster of context '$CFG_KUBE_CONTEXT' isn't reachable or not ready"
    return 1
  fi
  log_success "All prerequisites met"
}

confirm() {
  [ "$CFG_CONFIRM" = true ] || return 0
  [ "$DRY_RUN" = false ] || return 0
  [ "$ASSUME_YES" = false ] || { log_info "Confirmation skipped (--yes)"; return 0; }
  if [ ! -t 0 ]; then
    log_error "'$ENVIRONMENT' needs confirmation, but there's no terminal. Use --yes."
    return 1
  fi
  local reply=''
  read -r -p "Deploy $VERSION to $ENVIRONMENT ($CFG_KUBE_CONTEXT/$CFG_NAMESPACE)? [y/N]: " reply || true
  case "$reply" in
    y | Y | yes | YES) _log_file INFO "Confirmed by $(id -un 2>/dev/null || echo unknown)"; return 0 ;;
  esac
  log_error "Not confirmed"
  return 1
}

# One deployment per environment at a time, on this machine. mkdir is atomic. A lock whose process
# is gone is taken over. (For a team, the lock belongs in CI: one concurrency group per environment.)
acquire_lock() {
  local dir="$SCRIPT_DIR/.locks" pid
  mkdir -p "$dir" || return 1
  LOCK_DIR="$dir/deploy-$ENVIRONMENT"
  if ! mkdir "$LOCK_DIR" 2>/dev/null; then
    pid=$(cat "$LOCK_DIR/pid" 2>/dev/null || true)
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
      log_error "Another deployment to $ENVIRONMENT is running (pid $pid)"
      LOCK_DIR=''
      return 1
    fi
    log_warn "Removing stale lock of pid ${pid:-unknown}"
    rm -rf "$LOCK_DIR"
    mkdir "$LOCK_DIR" 2>/dev/null || { LOCK_DIR=''; log_error "Couldn't take the lock"; return 1; }
  fi
  echo $$ >"$LOCK_DIR/pid"
}

release_lock() {
  if [ -n "$LOCK_DIR" ]; then
    rm -rf "$LOCK_DIR"
    LOCK_DIR=''
  fi
}

# Prints the digest of an image in the registry, or fails if it isn't there.
registry_digest() {
  docker buildx imagetools inspect "$1" --format '{{.Manifest.Digest}}' 2>>"$LOG_FILE"
}

# Versions are immutable: a version that is already in the registry is deployed as it is, never
# rebuilt. The same image goes to dev, then staging, then prod ("build once, deploy many").
build_and_push() {
  local digest commit
  if digest=$(registry_digest "$IMAGE_TAG") && [ -n "$digest" ]; then
    log_info "Image $IMAGE_TAG is already in the registry ($digest): not rebuilding"
    IMAGE_REF="$CFG_REGISTRY/$CFG_IMAGE_NAME@$digest"
    # The commit the image was built from, not the one checked out now
    COMMIT=$(docker buildx imagetools inspect "$IMAGE_REF" \
      --format '{{ index .Image.Config.Labels "org.opencontainers.image.revision" }}' 2>>"$LOG_FILE" || true)
    COMMIT=${COMMIT:-unknown}
    return 0
  fi

  commit=$(git -C "$CFG_APP_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)
  if [ "$commit" != unknown ] && [ -n "$(git -C "$CFG_APP_DIR" status --porcelain -- . 2>/dev/null)" ]; then
    commit="$commit-dirty"
  fi
  COMMIT=$commit

  if [ "$DRY_RUN" = true ]; then
    log_dry "Would build $IMAGE_TAG from $CFG_APP_DIR (commit $COMMIT) and push it"
    IMAGE_REF=$IMAGE_TAG
    return 0
  fi

  log_info "Building Docker image: $IMAGE_TAG"
  if ! run docker build --build-arg "VERSION=$VERSION" --build-arg "COMMIT=$COMMIT" \
      -t "$IMAGE_TAG" "$CFG_APP_DIR"; then
    log_error "Image build failed"
    return 1
  fi
  log_success "Image built successfully"

  log_info "Pushing Docker image: $IMAGE_TAG"
  if ! run docker push "$IMAGE_TAG"; then
    log_error "Push failed"
    return 1
  fi
  if ! digest=$(registry_digest "$IMAGE_TAG") || [ -z "$digest" ]; then
    log_error "Pushed, but the registry doesn't return a digest for $IMAGE_TAG"
    return 1
  fi
  IMAGE_REF="$CFG_REGISTRY/$CFG_IMAGE_NAME@$digest"
  log_success "Image pushed successfully ($digest)"
}

render_manifest() {
  local tpl left
  [ -n "$COMMIT" ] || COMMIT=$(git -C "$CFG_APP_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)
  tpl=$(cat "$CFG_MANIFEST") || return 1
  tpl=${tpl//__APP__/$CFG_APP_NAME}
  tpl=${tpl//__IMAGE__/$IMAGE_REF}
  tpl=${tpl//__REPLICAS__/$CFG_REPLICAS}
  tpl=${tpl//__VERSION__/$VERSION}
  tpl=${tpl//__ENVIRONMENT__/$ENVIRONMENT}
  tpl=${tpl//__COMMIT__/$COMMIT}
  left=$(grep -o '__[A-Z_]*__' <<<"$tpl" | sort -u | tr '\n' ' ' || true)
  if [ -n "$left" ]; then
    log_error "Unreplaced placeholders in $CFG_MANIFEST: $left"
    return 1
  fi
  RENDERED=$(mktemp "${TMPDIR:-/tmp}/deploy-manifest.XXXXXX") || return 1
  printf '%s\n' "$tpl" >"$RENDERED"
  log_detail "Rendered manifest:"
  sed 's/^/    /' "$RENDERED" >>"$LOG_FILE"
}

namespace_exists() { kubectl --context "$CFG_KUBE_CONTEXT" get namespace "$CFG_NAMESPACE" >/dev/null 2>&1; }

record_previous_state() {
  PREV_REVISION=$(k get deployment "$CFG_APP_NAME" -o jsonpath='{.metadata.annotations.deployment\.kubernetes\.io/revision}' 2>/dev/null || true)
  if [ -n "$PREV_REVISION" ]; then
    # From the pod template: `rollout undo` restores only the template, the Deployment's own labels
    # keep the version of the failed rollout.
    PREV_VERSION=$(k get deployment "$CFG_APP_NAME" -o jsonpath='{.spec.template.metadata.labels.app\.kubernetes\.io/version}' 2>/dev/null || true)
    log_info "Current: revision $PREV_REVISION, version ${PREV_VERSION:-unknown}"
  else
    log_info "No current deployment: this is the first one"
  fi
}

dry_run_deploy() {
  if namespace_exists; then
    log_dry "Validating against the cluster (server-side dry run)..."
    if ! run kubectl --context "$CFG_KUBE_CONTEXT" -n "$CFG_NAMESPACE" apply --dry-run=server -f "$RENDERED"; then
      log_error "The cluster rejects the manifest"
      return 1
    fi
    log_dry "Changes kubectl would apply:"
    local diff rc=0
    diff=$(k diff -f "$RENDERED" 2>&1) || rc=$?
    if [ "$rc" -gt 1 ]; then
      printf '%s\n' "$diff" >&2
      log_error "kubectl diff failed"
      return 1
    fi
    if [ -n "$diff" ]; then
      printf '%s\n' "$diff" | sed 's/^/    /'
      printf '%s\n' "$diff" | sed 's/^/    /' >>"$LOG_FILE"
    else
      log_dry "    none: the environment already runs this"
    fi
  else
    log_dry "Namespace $CFG_NAMESPACE doesn't exist yet: would create it; validating client-side only"
    if ! run kubectl --context "$CFG_KUBE_CONTEXT" apply --dry-run=client -n "$CFG_NAMESPACE" -f "$RENDERED"; then
      log_error "The manifest is invalid"
      return 1
    fi
  fi
  log_success "Dry run passed: nothing was changed"
}

deploy() {
  log_info "Deploying to Kubernetes namespace: $CFG_NAMESPACE"
  if ! namespace_exists; then
    if ! run kubectl --context "$CFG_KUBE_CONTEXT" create namespace "$CFG_NAMESPACE"; then
      log_error "Couldn't create namespace $CFG_NAMESPACE"
      return 1
    fi
  fi
  STATE=applied
  if ! run kubectl --context "$CFG_KUBE_CONTEXT" -n "$CFG_NAMESPACE" apply -f "$RENDERED"; then
    log_error "kubectl apply failed"
    return 1
  fi
  log_info "Waiting for rollout to complete (up to $CFG_ROLLOUT_TIMEOUT)..."
  if ! run kubectl --context "$CFG_KUBE_CONTEXT" -n "$CFG_NAMESPACE" rollout status "deployment/$CFG_APP_NAME" --timeout="$CFG_ROLLOUT_TIMEOUT"; then
    log_error "Rollout didn't complete"
    return 1
  fi
  log_success "Deployment successful"
}

# Every running pod must run exactly the image we deployed (by digest), and the app itself must
# report the version: a pod can be Ready and still run something else.
verify() {
  log_info "Verifying deployment..."
  local digest=${IMAGE_REF##*@} lines line name ready image_id deleting bad=0 count=0
  lines=$(k get pods -l "app=$CFG_APP_NAME" -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.containerStatuses[0].ready}{" "}{.status.containerStatuses[0].imageID}{" "}{.metadata.deletionTimestamp}{"\n"}{end}') || {
    log_error "Couldn't list pods"; return 1; }
  while read -r name ready image_id deleting; do
    [ -n "$name" ] || continue
    [ -z "${deleting:-}" ] || continue # terminating pods of the old version
    count=$((count + 1))
    if [ "$ready" != true ]; then
      log_error "Pod $name isn't ready"; bad=1
    elif [ "${image_id##*@}" != "$digest" ]; then
      log_error "Pod $name runs ${image_id##*@}, expected $digest"; bad=1
    fi
  done <<<"$lines"
  if [ "$count" -lt "$CFG_REPLICAS" ]; then
    log_error "$count pod(s) running, expected $CFG_REPLICAS"; bad=1
  fi
  [ "$bad" -eq 0 ] || return 1
  log_info "All $count pod(s) ready and running $digest"

  # Ask the app through its Service (kubectl port-forward to a random local port).
  local port="" body
  PF_LOG=$(mktemp "${TMPDIR:-/tmp}/deploy-pf.XXXXXX") || return 1
  kubectl --context "$CFG_KUBE_CONTEXT" -n "$CFG_NAMESPACE" port-forward "svc/$CFG_APP_NAME" :80 \
    </dev/null >"$PF_LOG" 2>&1 &
  PF_PID=$!
  for _ in $(seq 1 50); do
    port=$(sed -n 's/^Forwarding from 127\.0\.0\.1:\([0-9]*\) .*/\1/p' "$PF_LOG" | head -1)
    [ -z "$port" ] || break
    kill -0 "$PF_PID" 2>/dev/null || break
    sleep 0.2
  done
  if [ -z "$port" ]; then
    log_error "kubectl port-forward didn't start: $(tr '\n' ' ' <"$PF_LOG")"
    return 1
  fi
  log_detail "port-forward svc/$CFG_APP_NAME on 127.0.0.1:$port"

  if ! body=$(curl -fsS -m 5 --retry 3 --retry-all-errors "http://127.0.0.1:$port/health" 2>&1); then
    log_error "Health check failed: $body"
    return 1
  fi
  log_success "Health check passed"
  if ! body=$(curl -fsS -m 5 --retry 3 --retry-all-errors "http://127.0.0.1:$port/version" 2>&1); then
    log_error "GET /version failed: $body"
    return 1
  fi
  log_detail "GET /version: $body"
  if ! grep -qF "\"version\":\"$VERSION\"" <<<"$body"; then
    log_error "The app reports $body, expected version $VERSION"
    return 1
  fi
  stop_port_forward
  STATE=verified
  log_success "Deployment verified: the app reports version $VERSION"
}

stop_port_forward() {
  if [ -n "$PF_PID" ]; then
    kill "$PF_PID" 2>/dev/null || true
    wait "$PF_PID" 2>/dev/null || true
    PF_PID=''
  fi
  if [ -n "$PF_LOG" ]; then rm -f "$PF_LOG"; PF_LOG=''; fi
}

# Writes what Kubernetes knows about the failed rollout into the log, before it's rolled back.
collect_diagnostics() {
  log_detail "--- diagnostics ---"
  {
    k get deployment,replicasets,pods -l "app=$CFG_APP_NAME" -o wide 2>&1
    k get events --sort-by=.lastTimestamp 2>&1 | tail -n 25
    k logs -l "app=$CFG_APP_NAME" --all-containers --tail=20 --prefix 2>&1
  } | sed 's/^/    /' >>"$LOG_FILE" || true
}

# Restores what was there before this run: the previous revision, or nothing for a first deployment.
rollback() {
  log_warn "Rolling back..."
  collect_diagnostics
  if [ -n "$PREV_REVISION" ]; then
    if run kubectl --context "$CFG_KUBE_CONTEXT" -n "$CFG_NAMESPACE" rollout undo "deployment/$CFG_APP_NAME" --to-revision="$PREV_REVISION" \
      && run kubectl --context "$CFG_KUBE_CONTEXT" -n "$CFG_NAMESPACE" rollout status "deployment/$CFG_APP_NAME" --timeout="$CFG_ROLLOUT_TIMEOUT"; then
      log_warn "Rolled back to revision $PREV_REVISION (version ${PREV_VERSION:-unknown})"
      return 0
    fi
  else
    if run kubectl --context "$CFG_KUBE_CONTEXT" -n "$CFG_NAMESPACE" delete deployment "$CFG_APP_NAME" --ignore-not-found; then
      log_warn "First deployment failed: removed it (there was nothing to roll back to)"
      return 0
    fi
  fi
  log_error "ROLLBACK FAILED: $ENVIRONMENT needs attention (kubectl --context $CFG_KUBE_CONTEXT -n $CFG_NAMESPACE get all)"
  return 1
}

# ---------------------------------------------------------------------------------------------
# Traps
# ---------------------------------------------------------------------------------------------
on_error() {
  # Only reached by a command that failed outside an if/||: a bug, not a failed step.
  log_error "Unexpected error (exit $1) at line $2: $3"
}

on_signal() {
  INTERRUPTED=$1
  log_warn "Received SIG$1"
  kill_child
  case "$1" in INT) exit 130 ;; *) exit 143 ;; esac
}

on_exit() {
  local rc=$?
  trap - ERR INT TERM
  set +e
  kill_child
  stop_port_forward
  if [ "$STATE" = applied ] && [ "$DRY_RUN" = false ]; then
    if rollback; then
      [ -n "$INTERRUPTED" ] || rc=$EXIT_FAILED
    else
      rc=$EXIT_ROLLBACK_FAILED
    fi
    [ "$rc" -ne 0 ] || rc=$EXIT_FAILED
  fi
  [ -z "$RENDERED" ] || rm -f "$RENDERED"
  release_lock
  if [ -n "$LOG_FILE" ]; then
    if [ "$rc" -eq 0 ]; then
      _log_file INFO "exit code 0"
    else
      log_error "=== Deployment failed (exit code $rc) === Log: $LOG_FILE"
    fi
  fi
  exit "$rc"
}

main() {
  setup_colors
  parse_args "$@"
  validate_inputs
  setup_logging
  # Not in subshells: bash 3.2 runs the ERR trap inside $(...) even when the caller checks the
  # result (`if x=$(f)`), which bash 5 doesn't. A real failure there still reaches this shell.
  trap '[ "$BASH_SUBSHELL" -gt 0 ] || on_error $? $LINENO "$BASH_COMMAND"' ERR
  trap 'on_signal INT' INT
  trap 'on_signal TERM' TERM
  trap on_exit EXIT

  log_header "Starting Deployment"
  log_info "Environment: $ENVIRONMENT ($CFG_KUBE_CONTEXT, namespace $CFG_NAMESPACE)"
  log_info "Version: $VERSION"
  log_info "Dry Run: $DRY_RUN"
  log_info "Log file: $LOG_FILE"
  _log_file INFO "Config: $CONFIG_FILE; user: $(id -un 2>/dev/null || echo unknown); host: $(hostname 2>/dev/null || echo unknown)"

  check_prerequisites || exit "$EXIT_PREREQ"
  confirm || exit "$EXIT_USAGE"
  acquire_lock || exit "$EXIT_FAILED"
  build_and_push || exit "$EXIT_FAILED"
  render_manifest || exit "$EXIT_FAILED"

  if [ "$DRY_RUN" = true ]; then
    dry_run_deploy || exit "$EXIT_FAILED"
    log_header "Dry Run Complete"
    exit "$EXIT_OK"
  fi

  record_previous_state
  deploy || exit "$EXIT_FAILED"
  verify || exit "$EXIT_FAILED"
  log_success "=== Deployment Complete: $ENVIRONMENT runs $VERSION ==="
}

main "$@"
