#!/usr/bin/env bash
# Analyze JSON-lines logs (one JSON object per line). Invalid lines are counted, not fatal.
#   ./parse_json_logs.sh samples/application-json.log
#   ./parse_json_logs.sh --records samples/application-json.log | awk -F'\t' '$3 == "request"'
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
command -v jq >/dev/null || { echo "parse_json_logs.sh needs jq" >&2; exit 2; }
parse() { jq -R -r -f "$LIB/parse_json.jq"; }
run "$@"
