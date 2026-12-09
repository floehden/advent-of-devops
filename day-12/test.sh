#!/usr/bin/env bash
# Tests for parse_logs.sh and parse_json_logs.sh: the page's samples, edge cases (CRLF, time
# zones, broken JSON, multi-line traces, ...), options and errors.
#
#   ./test.sh
#   AWK=gawk ./test.sh      # with another awk (the scripts use $AWK, default awk)
set -euo pipefail
cd "$(dirname "$0")"

pass() { printf '  \033[32mPASS\033[0m %s\n' "$*"; PASSED=$((PASSED + 1)); }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$*"; exit 1; }
check() { local what=$1; shift; if "$@"; then pass "$what"; else fail "$what"; fi; }
PASSED=0

TEXT=samples/application.log
JSON=samples/application-json.log
EDGE=tests/fixtures/edge.log
EDGE_JSON=tests/fixtures/edge-json.log
text() { ./parse_logs.sh "$@"; }
json() { ./parse_json_logs.sh "$@"; }
# has <report> <extended regex>: a line of the report matches
has() { grep -Eq -- "$2" <<<"$1"; }
# field <records> <n>: column n of every record
field() { awk -F'\t' -v n="$2" '{ print $n }' <<<"$1"; }

awk_version=$( (${AWK:-awk} --version 2>/dev/null || ${AWK:-awk} -W version 2>/dev/null) | head -1 || true)
echo "awk: ${AWK:-awk} (${awk_version:-$(readlink -f "$(command -v "${AWK:-awk}")")})"

echo "Sample: application.log (plain text)"
r=$(text "$TEXT")
check "10 entries in 12 lines (2 stack trace lines belong to the exception)" has "$r" '^Entries: +10 \(12 lines'
check "levels: 6 INFO, 3 ERROR, 1 WARN (the page's expected output says 5/3/2)" \
  test "$(grep -E '^ +[0-9]+ (INFO|ERROR|WARN)$' <<<"$r" | tr -s ' ' | tr '\n' ',')" = " 6 INFO, 3 ERROR, 1 WARN,"
check "3 errors, the exception with its stack frames" has "$r" 'at processOrder \(/app/orders.js:45:20\) \.\.\. at Layer\.handle'
check "5 requests, all 2xx" has "$r" '^Requests: 5 \(2xx: 5, 3xx: 0, 4xx: 0, 5xx: 0\)'
check "response time from requests only: avg 65.4 ms (not 444.5 with the slow query mixed in)" \
  has "$r" 'min 3 ms, avg 65\.4 ms, p50 67 ms, p95 123 ms, p99 123 ms, max 123 ms'
check "/api/users/123 counted as route /api/users/:id" has "$r" '^ +/api/users/:id +1 +67\.0'
check "slow query found: 2340 ms SELECT * FROM users" has "$r" '^ +2340 ms  SELECT \* FROM users'
check "the 3 errors within one minute are a burst" has "$r" 'error bursts \(>= 3/minute\): +1 \(worst: 2025-12-12T10:00Z, 3 errors in 10 entries\)'

echo "Sample: application-json.log (JSON lines)"
rj=$(json "$JSON")
check "10 entries, no unparsed lines" has "$rj" '^Entries: +10$'
# Same statistics from both formats: everything from "Requests" on, and the levels.
stats() { sed -n '/^Levels:/,/^$/p; /^Requests:/,$p' <<<"$1"; }
check "levels, requests, routes, slow queries, anomalies identical to the text log" test "$(stats "$r")" = "$(stats "$rj")"
check "JSON error fields joined into the message: Payment processing failed: Invalid card number" \
  has "$rj" '^ +1 Payment processing failed: Invalid card number$'

echo "Time range"
range=(--since 2025-12-12T10:00:15Z --until 2025-12-12T10:00:25Z)
recs=$(text --records "${range[@]}" "$TEXT")
check "10:00:15 to 10:00:25 inclusive: 8 entries" test "$(wc -l <<<"$recs" | tr -d ' ')" = 8
check "the last entry keeps its stack trace (the page's sed range cuts it off)" \
  has "$(tail -1 <<<"$recs")" 'at Layer\.handle'
check "same range given in +01:00: same entries" \
  test "$(text --records --since 2025-12-12T11:00:15+01:00 --until 2025-12-12T11:00:25+01:00 "$TEXT")" = "$recs"
check "an end time that doesn't occur in the log: up to it, not to the end of the file (7 entries)" \
  test "$(text --records --since 2025-12-12T10:00:15Z --until 2025-12-12T10:00:24Z "$TEXT" | wc -l | tr -d ' ')" = 7
check "JSON log, same range: 8 entries" test "$(json --records "${range[@]}" "$JSON" | wc -l | tr -d ' ')" = 8
check "report shows the filter and how many entries were outside" has "$(text "${range[@]}" "$TEXT")" '^Time filter: .* \(2 entries outside\)'

echo "Edge cases: plain text"
r=$(text "$EDGE")
recs=$(text --records "$EDGE")
check "CRLF line endings removed" test -z "$(grep $'\r' <<<"$recs" || true)"
check "line before the first entry: unparsed, not dropped" has "$r" 'unparsed lines: +1$'
check "+01:00 converted to UTC (11:00:02+01:00 -> 10:00:02Z)" has "$recs" $'^2025-12-12T10:00:02Z\tWARN\t'
check "WARNING counted as WARN, lowercase info as INFO" test "$(grep -cE '^ +[0-9]+ (WARN|INFO)$' <<<"$r")" = 2
check "\"ERROR\" in an INFO line's path isn't an error (grep -c ERROR says $(grep -c ERROR "$EDGE"))" has "$r" '^ +2 ERROR$'
check "FATAL counts as an error; ERROR + FATAL = 3" has "$r" '^Errors: 3 \(2 distinct\)'
check "errors grouped by pattern: \"Retrying user 17/99\" -> one pattern, 2 times" has "$r" '^ +2 Retrying user <n> after timeout$'
check "Python traceback attached to its entry, first and last line shown" has "$r" 'Traceback \(most recent call last\): \.\.\. MemoryError \(3 lines\)'
check "query string and id dropped from the route: /api/users/:id" has "$r" '^ +/api/users/:id +1 +1500\.0 +1500 +1$'
check "fraction of a second kept: 10:00:03.250Z" has "$recs" $'^2025-12-12T10:00:03.250Z\t'
check "anomalies: 1 slow request, 1 5xx, 1 timestamp out of order" \
  test "$(grep -cE '(slow requests|server errors|out of order).*: +1$' <<<"$r")" = 3

echo "Edge cases: JSON"
r=$(json "$EDGE_JSON")
recs=$(json --records "$EDGE_JSON")
check "3 unparsed lines (not JSON, truncated, an array), blank line skipped" has "$r" 'unparsed lines: +3$'
check "6 entries, 1 with an invalid timestamp" test "$(has "$r" '^Entries: +6$' && has "$r" 'invalid timestamps: +1$' && echo ok)" = ok
check "time/severity/msg accepted as field names" has "$recs" $'^2025-12-12T10:00:01Z\tWARN\tother\t\t\t\t\tCache miss rate high'
check "+02:00 converted (10:00:05+02:00 -> 08:00:05Z), so it's out of order" \
  test "$(has "$recs" $'^2025-12-12T08:00:05Z\t' && has "$r" 'out of order: +1$' && echo ok)" = ok
check "duration as a string (\"1200\") and as duration_ms (40) both read" has "$r" 'min 40 ms, avg 620\.0 ms'
check "a tab inside a JSON value doesn't add a field: 9 fields in every record" \
  test "$(awk -F'\t' '{ print NF }' <<<"$recs" | sort -u)" = 9
check "\"card 4111\" and \"card 5500\" grouped: 2 errors, 1 pattern" has "$r" '^ +2 Payment failed: card <n> declined$'

echo "Options and input"
check "--slow-ms 100: the 123 ms request is slow" has "$(text --slow-ms 100 "$TEXT")" 'slow requests \(>= 100 ms\): +1$'
check "--top 2: 2 slowest requests" test "$(text --top 2 "$TEXT" | sed -n '/Slowest requests/,/^$/p' | grep -c ' ms  ')" = 2
check "stdin: same report" test "$(text <"$TEXT" | sed 1d)" = "$(text "$TEXT" | sed 1d)"
check "two files: entries added up (20)" has "$(text "$TEXT" "$TEXT")" '^Entries: +20 '
check "empty input: 0 entries, exit 0" has "$(text </dev/null)" '^Entries: +0$'
check "records: 9 tab-separated fields on every line, all fixtures" \
  test "$( (text --records "$TEXT" "$EDGE"; json --records "$JSON" "$EDGE_JSON") | awk -F'\t' '{ print NF }' | sort -u)" = 9
rejected() { ! "$@" >/dev/null 2>&1; }
check "invalid --since is rejected" rejected text --since 10:00 "$TEXT"
check "unknown option is rejected" rejected text --bogus "$TEXT"
check "missing file is rejected" rejected text /nonexistent.log
shows_help() { grep -q '^Usage:' <<<"$(text --help)"; }
check "--help shows the usage, exit 0" shows_help

echo "Cookbook (the one-liners in README.md)"
# Entries start with a timestamp; "show" stays set for their continuation lines.
errors_with_traces=$(awk '/^[0-9][0-9][0-9][0-9]-/ { show = ($2 == "ERROR" || $2 == "FATAL") } show' "$TEXT")
check "errors with their stack traces: 3 entries + 2 frames (the page's awk range prints 3 lines, no frames)" \
  test "$(wc -l <<<"$errors_with_traces" | tr -d ' ')/$(awk '/ERROR/,/^[^[:space:]]/' "$TEXT" | wc -l | tr -d ' ')" = 5/3
in_range=$(awk -v from=2025-12-12T10:00:15Z -v to=2025-12-12T10:00:25Z '/^[0-9][0-9][0-9][0-9]-/ { show = ($1 >= from && $1 <= to) } show' "$TEXT")
check "time range with awk: 8 entries + 2 frames = 10 lines" test "$(wc -l <<<"$in_range" | tr -d ' ')" = 10
check "JSON: streaming average of requests only = 65.4" \
  test "$(jq -n 'reduce (inputs | select(.status != null) | .duration) as $d ({n: 0, sum: 0}; .n += 1 | .sum += $d) | .sum / .n' "$JSON")" = 65.4
tolerant() { jq -R -c 'fromjson? | objects | select(.level | ascii_downcase? == "error") | .message' "$EDGE_JSON"; }
check "JSON filter that survives broken lines and non-objects: 2 errors" test "$(tolerant | wc -l | tr -d ' ')" = 2
strict() { jq -c 'select(.level == "error")' "$EDGE_JSON" >/dev/null 2>&1; }
check "plain jq stops at the first broken line (exit != 0)" rejected strict

printf '\nAll %d tests passed.\n' "$PASSED"
