# shellcheck shell=bash
# Shared by parse_logs.sh and parse_json_logs.sh: options, then <parser> | analyze.awk.
# Sourced, not executed. Expects PARSER_NAME and a parse() function that reads stdin.

AWK="${AWK:-awk}" # any POSIX awk; the tests run macOS awk, gawk, mawk and busybox awk
LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  cat <<USAGE
Usage: $(basename "$0") [options] [FILE...]      (no FILE or "-": read stdin)

Report: entries, levels, errors grouped by pattern (with the first stack frame), request
statistics (min/avg/p50/p95/p99/max, per route), slow queries, anomalies.

Options:
  --since TS      only entries at or after TS (ISO 8601, e.g. 2025-12-12T10:00:15Z or +01:00)
  --until TS      only entries at or before TS
  --slow-ms N     requests at or above N ms count as slow (default 1000)
  --top N         rows per list (default 5)
  --burst N       N or more errors in one minute count as a burst (default 3)
  --records       print the normalized records (tab-separated) instead of the report:
                  time level kind method path status duration_ms message stack
  -h, --help      this help
USAGE
}

run() {
  local mode=report since="" until="" slow_ms=1000 top=5 burst=3
  while (($#)); do
    case $1 in
      --since) since=${2:?--since needs a timestamp}; shift 2 ;;
      --until) until=${2:?--until needs a timestamp}; shift 2 ;;
      --slow-ms) slow_ms=${2:?--slow-ms needs a number}; shift 2 ;;
      --top) top=${2:?--top needs a number}; shift 2 ;;
      --burst) burst=${2:?--burst needs a number}; shift 2 ;;
      --records) mode=records; shift ;;
      -h | --help) usage; return 0 ;;
      --) shift; break ;;
      -?*) echo "unknown option: $1 (see --help)" >&2; return 2 ;;
      *) break ;;
    esac
  done
  for n in "$slow_ms" "$top" "$burst"; do
    [[ $n =~ ^[0-9]+$ ]] || { echo "not a number: $n" >&2; return 2; }
  done
  local f
  for f in "$@"; do
    [[ $f == - || -r $f ]] || { echo "cannot read: $f" >&2; return 2; }
  done
  local label="${*:-stdin}" tmp
  tmp=$(mktemp)
  # shellcheck disable=SC2064 # expand now: tmp is local
  trap "rm -f '$tmp'" EXIT
  # cat: one stream from all files (or stdin); pipefail makes a parser error the exit code
  cat "$@" | parse | "$AWK" -f "$LIB/analyze.awk" \
    -v mode="$mode" -v since="$since" -v until="$until" -v slow_ms="$slow_ms" \
    -v top="$top" -v burst="$burst" -v label="$label" -v tmp="$tmp"
}
