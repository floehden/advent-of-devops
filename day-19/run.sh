#!/usr/bin/env bash
# Runs one k6 test against one app and keeps everything it measured.
#
#   ./run.sh <test> <target> [extra k6 arguments]
#   ./run.sh load improved -e DURATION=30s
#   ./run.sh stress baseline -e STEP=10s
#   ./run.sh page-basic baseline --stage 20s:20     # the page's script, shortened
#
#   test     load | stress | spike | bottleneck (k6/<test>.js) or page-basic | page-spike | page-stress
#   target   baseline (the page's app) or improved
#
# Writes results/<test>-<target>.{txt,json,html,stats.csv}: k6's output, its summary as JSON, an
# HTML report with charts (k6's web dashboard; skipped by k6 for very short runs), and the
# container's CPU and memory every 2 s. Exits with k6's exit code (99: a threshold failed).
set -uo pipefail
cd "$(dirname "$0")" || exit 1

test=${1:?usage: ./run.sh <test> <target> [k6 arguments]}
target=${2:?usage: ./run.sh <test> <target> [k6 arguments]}
shift 2
case $target in baseline | improved) ;; *) echo "target: baseline or improved" >&2; exit 2 ;; esac
case $test in
  page-*) script=/page/${test#page-}-load-test.js; [ "$test" = page-basic ] || script=/page/${test#page-}-test.js ;;
  *) script=/scripts/$test.js ;;
esac
local_script=${script/#\/scripts/k6}; local_script=${local_script/#\/page/page}
[ -f "$local_script" ] || { echo "no such test: $local_script" >&2; exit 2; }

mkdir -p results
out=results/$test-$target
docker compose up -d --build --wait baseline improved >/dev/null 2>&1 || { echo "apps didn't start" >&2; exit 1; }
container=$(docker compose ps -q "$target")

# CPU and memory of the app while k6 runs.
echo "time,cpu_percent,mem_mib" >"$out.stats.csv"
(
  while :; do
    docker stats --no-stream --format '{{.CPUPerc}},{{.MemUsage}}' "$container" 2>/dev/null |
      awk -F, -v t="$(date +%s)" '{ gsub("%", "", $1); split($2, m, " "); v = m[1];
        if (v ~ /GiB/) { sub("GiB", "", v); v *= 1024 } else if (v ~ /MiB/) { sub("MiB", "", v) } else if (v ~ /KiB/) { sub("KiB", "", v); v /= 1024 }
        printf "%s,%s,%.1f\n", t, $1, v }' >>"$out.stats.csv"
    sleep 2
  done
) &
sampler=$!
trap 'kill "$sampler" 2>/dev/null' EXIT

echo "== $test against $target ($script)"
# The web dashboard's export is the HTML report (charts over time); its live server stays off.
# k6 runs as the host user: the image's own user (uid 12345) can't write to results/ on Linux.
docker compose run --rm -T --user "$(id -u):$(id -g)" -e K6_WEB_DASHBOARD_PORT=-1 k6 run \
  --env TARGET="$target" --env BASE_URL="http://$target:3000" \
  --out "web-dashboard=export=/results/${out#results/}.html" \
  --quiet --summary-trend-stats="avg,min,med,p(90),p(95),p(99),max" \
  --summary-export="/results/${out#results/}.json" \
  "$@" "$script" 2>&1 | tee "$out.txt"
rc=${PIPESTATUS[0]}

{ kill "$sampler" && wait "$sampler"; } 2>/dev/null
awk -F, 'NR > 1 { if ($2 > c) c = $2; if ($3 > m) m = $3 } END { printf "app container: max CPU %.0f%% (200%% = both CPUs), max memory %.0f MiB\n", c, m }' "$out.stats.csv" | tee -a "$out.txt"
echo "k6 exit code: $rc" | tee -a "$out.txt"
exit "$rc"
