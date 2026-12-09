#!/usr/bin/env bash
# Analyze plain-text logs ("<ISO timestamp> <LEVEL> <message>", multi-line stack traces).
#   ./parse_logs.sh samples/application.log
#   ./parse_logs.sh --since 2025-12-12T10:00:15Z --until 2025-12-12T10:00:25Z samples/application.log
#   kubectl logs deploy/app | ./parse_logs.sh
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
parse() { "$AWK" -f "$LIB/parse_text.awk"; }
run "$@"
