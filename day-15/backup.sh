#!/usr/bin/env bash
# backup.sh: export the Kubernetes resources of the app's namespaces into a tar.gz, with a checksum
# and retention. Run ./backup.sh --help for usage.
set -Eeuo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"
setup_colors

readonly CONFIG_KEYS="KUBE_CONTEXT NAMESPACE REGISTRY IMAGE_NAME APP_NAME REPLICAS ROLLOUT_TIMEOUT CONFIRM APP_DIR MANIFEST"
# What a namespace's app consists of. Not exported: Secrets (a backup file is not a safe place for
# them: they come from a secret store), and objects Kubernetes creates by itself (ReplicaSets, Pods,
# Endpoints, EndpointSlices, Events).
readonly KINDS="deployments statefulsets daemonsets services configmaps serviceaccounts ingresses networkpolicies horizontalpodautoscalers poddisruptionbudgets roles rolebindings persistentvolumeclaims"

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Exports the resources of one or more namespaces as JSON (cleaned so they can be applied again),
packs them into backups/backup-<timestamp>.tar.gz, writes a .sha256 next to it, checks that the
archive can be read, and deletes the oldest archives beyond --keep.

Without --namespace, it backs up the namespace of every environment in config/ that exists.

Options:
  -n, --namespace NS   back up NS (repeatable) in the current or --context context
      --context CTX    kubectl context for --namespace (default: the current one)
  -d, --dest DIR       where archives go (default: backups/ next to this script)
  -k, --keep N         keep the N newest archives (default: 7)
  -h, --help           show this help

Restore:
  tar -xzf backups/backup-<timestamp>.tar.gz -C /tmp/restore
  kubectl --context <context> apply -f /tmp/restore/backup-<timestamp>/<context>/<namespace>/

Exported kinds: $KINDS
Secrets are not included.

Exit codes: 0 backup written, 1 failed, 2 usage error, 3 a prerequisite is missing.
EOF
}

dest="$SCRIPT_DIR/backups" keep=7 context='' targets=() tmp=''
cleanup() { [ -z "$tmp" ] || rm -rf "$tmp"; }
trap cleanup EXIT
trap 'echo "Interrupted" >&2; exit 130' INT
trap 'echo "Terminated" >&2; exit 143' TERM

while [ $# -gt 0 ]; do
  case "$1" in
    -h | --help) usage; exit 0 ;;
    -n | --namespace) [ $# -ge 2 ] || { usage >&2; exit 2; }; targets+=("|$2"); shift ;;
    --context) [ $# -ge 2 ] || { usage >&2; exit 2; }; context=$2; shift ;;
    -d | --dest) [ $# -ge 2 ] || { usage >&2; exit 2; }; dest=$2; shift ;;
    -k | --keep) [ $# -ge 2 ] || { usage >&2; exit 2; }; keep=$2; shift ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done
[[ $keep =~ ^[1-9][0-9]*$ ]] || { echo "--keep must be a positive number" >&2; exit 2; }

for cmd in kubectl jq tar gzip; do
  have "$cmd" || { log_error "Missing command: $cmd"; exit 3; }
done

# Targets are "context|namespace". --namespace entries get the --context now.
if [ "${#targets[@]}" -gt 0 ]; then
  [ -n "$context" ] || context=$(kubectl config current-context 2>/dev/null) || { log_error "No current kubectl context"; exit 3; }
  for i in "${!targets[@]}"; do targets[i]="$context${targets[i]}"; done
else
  for f in "$SCRIPT_DIR"/config/*.env; do
    [ -e "$f" ] || continue
    read_config "$CONFIG_KEYS" "$f" || exit 2
    targets+=("$CFG_KUBE_CONTEXT|$CFG_NAMESPACE")
  done
fi
[ "${#targets[@]}" -gt 0 ] || { log_error "Nothing to back up"; exit 2; }

# Remove what the API server sets. Necessary: a Service's clusterIP. With it, restoring next to the
# original fails ("provided IP is already allocated"), and so does restoring into a cluster with
# another Service range ("does not match the current range"); both measured. The rest (uid,
# resourceVersion, status, managedFields...) kubectl accepts, but it belongs to the old object.
# shellcheck disable=SC2016
readonly CLEAN='
  .items |= map(
    del(.metadata.resourceVersion, .metadata.uid, .metadata.creationTimestamp,
        .metadata.generation, .metadata.managedFields, .metadata.ownerReferences, .status,
        .metadata.annotations["deployment.kubernetes.io/revision"],
        .spec.clusterIP, .spec.clusterIPs)
  )
  | .items |= map(select(
      (.kind == "ConfigMap" and .metadata.name == "kube-root-ca.crt") or
      (.kind == "ServiceAccount" and .metadata.name == "default") | not))
  | .metadata = {}'

mkdir -p "$dest"
stamp=$(date +%Y%m%d-%H%M%S)
name="backup-$stamp"
archive="$dest/$name.tar.gz"
[ ! -e "$archive" ] || { log_error "$archive exists already"; exit 1; }
tmp=$(mktemp -d "${TMPDIR:-/tmp}/backup.XXXXXX")
mkdir "$tmp/$name"

echo "Creating backup: $archive"
backed_up=0
for target in "${targets[@]}"; do
  ctx=${target%%|*} ns=${target#*|}
  if ! kubectl --context "$ctx" get namespace "$ns" >/dev/null 2>&1; then
    log_warn "Skipping $ctx/$ns: namespace not found"
    continue
  fi
  dir="$tmp/$name/$ctx/$ns"
  mkdir -p "$dir"
  count=0
  for kind in $KINDS; do
    if ! json=$(kubectl --context "$ctx" -n "$ns" get "$kind" -o json 2>"$tmp/err"); then
      log_error "kubectl get $kind in $ctx/$ns failed: $(cat "$tmp/err")"
      exit 1
    fi
    json=$(jq "$CLEAN" <<<"$json") || { log_error "jq failed for $kind"; exit 1; }
    n=$(jq '.items | length' <<<"$json")
    [ "$n" -gt 0 ] || continue
    printf '%s\n' "$json" >"$dir/$kind.json"
    count=$((count + n))
  done
  echo "  $ctx/$ns: $count resource(s)"
  backed_up=$((backed_up + 1))
done
[ "$backed_up" -gt 0 ] || { log_error "None of the namespaces exists: no backup written"; exit 1; }

{
  echo "created: $(date '+%Y-%m-%dT%H:%M:%S%z')"
  echo "kubectl: $(kubectl version --client -o json 2>/dev/null | jq -r '.clientVersion.gitVersion')"
  echo "kinds: $KINDS"
  echo "secrets: not included"
  printf 'target: %s\n' "${targets[@]}"
} >"$tmp/$name/backup-info.txt"

# Write next to the target and rename: an interrupted backup never looks like a complete one.
tar -czf "$archive.partial" -C "$tmp" "$name"
tar -tzf "$archive.partial" >/dev/null || { log_error "The archive can't be read back"; rm -f "$archive.partial"; exit 1; }
mv "$archive.partial" "$archive"
(cd "$dest" && sha256_of "$name.tar.gz" >"$name.tar.gz.sha256")
echo "Backup complete: $archive"

# Retention: archive names sort by time, and the glob returns them sorted. Only our own files.
archives=()
for f in "$dest"/backup-*.tar.gz; do
  [ -e "$f" ] && archives+=("$f")
done
removed=0
if [ "${#archives[@]}" -gt "$keep" ]; then
  for ((i = 0; i < ${#archives[@]} - keep; i++)); do
    rm -f "${archives[i]}" "${archives[i]}.sha256"
    removed=$((removed + 1))
  done
fi
if [ "$removed" -gt 0 ]; then
  echo "Old backups cleaned up: $removed removed, ${keep} kept"
else
  echo "Old backups cleaned up: none to remove (${#archives[@]} of $keep kept)"
fi
