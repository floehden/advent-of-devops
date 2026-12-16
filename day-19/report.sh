#!/usr/bin/env bash
# Builds results/REPORT.md from what run.sh left in results/: one section per test and app with
# every threshold, the value measured and the result, the capacity found by the stress test,
# and the app container's peak CPU and memory.
#
#   ./report.sh            # writes results/REPORT.md and prints it
set -euo pipefail
cd "$(dirname "$0")"

# The highest stress step from which all lower steps passed too. In k6's summary export,
# a threshold's value is true when it was crossed (failed).
capacity() {
  jq -r '[.metrics | to_entries[] | select(.key | test("\\{scenario:rps_[0-9]+\\}$"))
      | {step: (.key | capture("rps_(?<n>[0-9]+)").n | tonumber),
         failed: ((.value.thresholds // {}) | to_entries | map(.value) | any)}]
    | group_by(.step) | map({step: .[0].step, failed: (map(.failed) | any)})
    | sort_by(.step) | reduce .[] as $s ({cap: 0, broken: false};
        if .broken or $s.failed then .broken = true else .cap = $s.step end) | .cap' "$1"
}

# One row per threshold: metric, threshold, measured value, result.
thresholds() {
  jq -r '.metrics | to_entries[] | .key as $m | .value as $v | (.value.thresholds // {}) | to_entries[]
    | .key as $t
    | ($t | capture("^(?<stat>[a-z]+(\\([0-9.]+\\))?)\\s*(?<op>[<>]=?)") ) as $p
    | (if $p.stat == "rate" then (($v.value // 0) * 100 | tostring | .[0:6]) + " %"
       elif $p.stat == "count" then ($v.count // 0 | tostring)
       else (($v[$p.stat] // 0) * 100 | round / 100 | tostring) + " ms" end) as $got
    | "| `\($m)` | `\($t)` | \($got) | \(if .value then "❌ failed" else "✅" end) |"' "$1" | sort
}

peak() {
  awk -F, 'NR > 1 { if ($2 > c) c = $2; if ($3 > m) m = $3 } END { printf "%.0f %% CPU (200 %% = both CPUs), %.0f MiB", c, m }' "$1"
}

{
  echo "# Day 19 load test report"
  echo
  echo "Generated $(date -u +%Y-%m-%dT%H:%M:%SZ) on $(uname -sm). Both apps run with 2 CPUs and 256 MB."
  for json in results/*.json; do
    [ -e "$json" ] || continue
    name=$(basename "$json" .json)
    echo
    echo "## $name"
    echo
    if [[ $name == stress-* ]]; then
      echo "**Capacity on /cpu: $(capacity "$json") req/s** (highest step with p95 < 500 ms, < 1 % errors, ≤ 0.1 % dropped)."
      echo
    fi
    reqs=$(jq -r '.metrics.http_reqs | "\(.count) requests, \(.rate | round) req/s"' "$json")
    failed=$(jq -r '.metrics.http_req_failed.value * 100 | tostring | .[0:5]' "$json")
    echo "$reqs, $failed % failed."
    [ -f "results/$name.stats.csv" ] && echo "App container peak: $(peak "results/$name.stats.csv")."
    echo
    echo "| Metric | Threshold | Measured | Result |"
    echo "|---|---|---|---|"
    thresholds "$json"
  done
} >results/REPORT.md

cat results/REPORT.md
