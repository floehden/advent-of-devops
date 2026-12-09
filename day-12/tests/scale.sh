#!/usr/bin/env bash
# Scale test: N generated entries in both formats (same content). Both reports must agree with
# each other and with independent counts (grep/wc), and the run times are printed.
#
#   tests/scale.sh 1000000
set -euo pipefail
cd "$(dirname "$0")/.."
n=${1:-200000}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

pass() { printf '  \033[32mPASS\033[0m %s\n' "$*"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$*"; exit 1; }
check() { local what=$1; shift; if "$@"; then pass "$what"; else fail "$what"; fi; }
timed() { local start=$SECONDS; "$@"; echo "$((SECONDS - start))" >"$work/seconds"; }

tests/gen_logs.sh "$n" "$work/big"
echo "Generated $n entries: $(wc -c <"$work/big.log" | tr -d ' ') bytes text, $(wc -c <"$work/big-json.log" | tr -d ' ') bytes JSON (awk: ${AWK:-awk})"
timed ./parse_logs.sh "$work/big.log" >"$work/text.txt"
text_s=$(cat "$work/seconds")
timed ./parse_json_logs.sh "$work/big-json.log" >"$work/json.txt"
json_s=$(cat "$work/seconds")

stats() { sed -n '/^Levels:/,/^$/p; /^Requests:/,$p' "$1"; }
check "text report in ${text_s} s, JSON report in ${json_s} s" true
check "$n entries in both reports" \
  test "$(grep -cE "^Entries: +$n( |$)" "$work/text.txt" "$work/json.txt" | cut -d: -f2 | tr -d '\n')" = 11
check "levels, requests, percentiles, routes, slow queries, anomalies: identical" \
  diff <(stats "$work/text.txt") <(stats "$work/json.txt")
check "errors = lines with level ERROR ($(grep -c ' ERROR ' "$work/big.log"))" \
  grep -qE "^Errors: $(grep -c ' ERROR ' "$work/big.log") " "$work/text.txt"
check "requests = lines matching the request format ($(grep -cE ' - [0-9]{3} - [0-9]+ms$' "$work/big.log"))" \
  grep -qE "^Requests: $(grep -cE ' - [0-9]{3} - [0-9]+ms$' "$work/big.log") " "$work/text.txt"
check "nothing unparsed, no invalid timestamps" \
  test "$(grep -cE '(unparsed lines|invalid timestamps): +0$' "$work/text.txt")" = 2
sed -n '/^Requests:/,/Response time/p' "$work/text.txt"
