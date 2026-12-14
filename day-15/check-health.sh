#!/usr/bin/env bash
# check-health.sh: are the pods of an app running and ready?
#
#   ./check-health.sh dev app=myapp                 # an environment from config/ (its context and namespace)
#   ./check-health.sh myapp-dev app=myapp           # or a namespace (current kubectl context)
#   ./check-health.sh --context kind-x ns app=myapp
#
# Exit codes: 0 all pods healthy, 1 not healthy (or no pods), 2 usage error, 3 kubectl failed or
# the namespace doesn't exist.
set -Eeuo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"
setup_colors

usage() {
  cat <<USAGE
Usage: $(basename "$0") [--context CONTEXT] <environment|namespace> <label-selector>

Lists the pods matching <label-selector> with their phase, readiness and restarts, and exits 0
only if there is at least one pod and every one is Running and ready. Terminating pods are shown
but not counted.

<environment> is a config file in config/ (its KUBE_CONTEXT and NAMESPACE are used); anything
else is taken as a namespace in the current (or --context) kubectl context.

Options:
  --context CONTEXT   kubectl context (default: the environment's, or the current one)
  -h, --help          show this help
USAGE
}

context=''
args=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h | --help) usage; exit 0 ;;
    --context) [ $# -ge 2 ] || { usage >&2; exit 2; }; context=$2; shift ;;
    -*) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    *) args+=("$1") ;;
  esac
  shift
done
[ "${#args[@]}" -eq 2 ] || { usage >&2; exit 2; }
target=${args[0]}
selector=${args[1]}

namespace=$target
if [[ $target =~ ^[a-z][a-z0-9-]*$ ]] && [ -f "$SCRIPT_DIR/config/$target.env" ]; then
  read_config "KUBE_CONTEXT NAMESPACE REGISTRY IMAGE_NAME APP_NAME REPLICAS ROLLOUT_TIMEOUT CONFIRM APP_DIR MANIFEST" \
    "$SCRIPT_DIR/config/$target.env" || exit 2
  namespace=$CFG_NAMESPACE
  context=${context:-$CFG_KUBE_CONTEXT}
fi

kube=(kubectl)
[ -z "$context" ] || kube+=(--context "$context")

# One line per pod: name|phase|deletionTimestamp|ready,ready,|restarts,restarts,|waiting reasons,
jsonpath='{range .items[*]}{.metadata.name}{"|"}{.status.phase}{"|"}{.metadata.deletionTimestamp}{"|"}'
jsonpath+='{range .status.containerStatuses[*]}{.ready}{","}{end}{"|"}'
jsonpath+='{range .status.containerStatuses[*]}{.restartCount}{","}{end}{"|"}'
jsonpath+='{range .status.containerStatuses[*]}{.state.waiting.reason}{","}{end}{"\n"}{end}'

if ! err=$("${kube[@]}" get namespace "$namespace" -o name 2>&1); then
  echo "${C_RED}Namespace $namespace not found:${C_RESET} $err" >&2
  exit 3
fi
if ! pods=$("${kube[@]}" -n "$namespace" get pods -l "$selector" -o jsonpath="$jsonpath" 2>&1); then
  echo "${C_RED}kubectl failed:${C_RESET} $pods" >&2
  exit 3
fi

total=0 healthy=0
while IFS='|' read -r name phase deleting readies restarts reasons; do
  [ -n "$name" ] || continue
  restart_sum=0
  for n in ${restarts//,/ }; do restart_sum=$((restart_sum + n)); done
  why=''
  for r in ${reasons//,/ }; do why="$why${why:+ }$r"; done
  if [ -n "$deleting" ]; then
    echo "$name: Terminating (not counted)"
    continue
  fi
  total=$((total + 1))
  ready=true
  case ",$readies" in *,false,* | ',') ready=false ;; esac
  line="$name: $phase - Ready: $ready"
  [ "$restart_sum" -eq 0 ] || line="$line - Restarts: $restart_sum"
  [ -z "$why" ] || line="$line - $why"
  if [ "$phase" = Running ] && [ "$ready" = true ]; then
    healthy=$((healthy + 1))
    echo "$line"
  else
    echo "${C_RED}${line}${C_RESET}"
  fi
done <<<"$pods"

echo "Ready: $healthy/$total"
if [ "$total" -eq 0 ]; then
  echo "${C_RED}✗ No pods match '$selector' in namespace $namespace${C_RESET}"
  exit 1
fi
if [ "$healthy" -eq "$total" ]; then
  echo "${C_GREEN}✓ All pods healthy${C_RESET}"
  exit 0
fi
echo "${C_RED}✗ $((total - healthy)) pod(s) not healthy${C_RESET}"
exit 1
