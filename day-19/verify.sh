#!/usr/bin/env bash
# Checks the Day 19 targets with shortened tests (about 6 minutes), the same way locally and in CI.
#
#   ./verify.sh
#
# 1. Both apps answer the same on every endpoint.
# 2. The load test (expected traffic, thresholds per endpoint) passes on the improved app.
# 3. The page's own load test fails its own p95 threshold, on its own app.
# 4. Stress: the improved app holds at least 1.25 times the /cpu rate of the page's app.
# 5. Bottleneck: /cpu above the page's app's capacity slows down /fast and /health there, not on
#    the improved app. The rate comes from step 4, so it fits whatever machine this runs on.
# 6. Spike: the improved app takes 20x the traffic on /fast and recovers.
# 7. The report has a section for every run.
# Absolute numbers depend on the machine; the checks compare the two apps on the same one.
set -uo pipefail
cd "$(dirname "$0")" || exit 1

if [ -t 1 ]; then G=$'\e[32m' R=$'\e[31m' Y=$'\e[33m' N=$'\e[0m'; else G='' R='' Y='' N=''; fi
pass=0 fail=0
ok()  { echo "${G}PASS${N} $*"; pass=$((pass + 1)); }
bad() { echo "${R}FAIL${N} $*"; fail=$((fail + 1)); }
info() { echo "${Y}....${N} $*"; }

rm -rf results
mkdir -p results
docker compose up -d --build --wait baseline improved >/dev/null 2>&1 || { echo "apps didn't start"; exit 1; }

# Runs a test quietly; its exit code is returned and its result stays in results/.
run() { ./run.sh "$@" >/dev/null 2>&1; }
p95() { jq -r --arg m "$2" '.metrics[$m]["p(95)"] // empty | . * 10 | round / 10' "results/$1.json"; }
failed_pct() { jq -r '.metrics.http_req_failed.value * 100 | . * 100 | round / 100' "results/$1.json"; }
capacity() {
  jq -r '[.metrics | to_entries[] | select(.key | test("\\{scenario:rps_[0-9]+\\}$"))
      | {step: (.key | capture("rps_(?<n>[0-9]+)").n | tonumber),
         failed: ((.value.thresholds // {}) | to_entries | map(.value) | any)}]
    | group_by(.step) | map({step: .[0].step, failed: (map(.failed) | any)})
    | sort_by(.step) | reduce .[] as $s ({cap: 0, broken: false};
        if .broken or $s.failed then .broken = true else .cap = $s.step end) | .cap' "results/stress-$1.json"
}

# --- 1. same API --------------------------------------------------------------------------------
echo "== Both apps"
same=1
# The JSON field names of one response; /health of the improved app adds the pool's state.
fields() {
  docker compose run --rm -T --entrypoint wget k6 -qO- "http://$1:3000/$2" 2>/dev/null |
    jq -c 'keys - ["workers", "queued"]' 2>/dev/null
}
for ep in fast slow cpu variable health; do
  kb=$(fields baseline "$ep") ki=$(fields improved "$ep")
  if [ -z "$kb" ] || [ "$kb" != "$ki" ]; then bad "/$ep: fields differ or not JSON: '$kb' vs '$ki'"; same=0; fi
done
[ "$same" = 1 ] && ok "same endpoints and fields on both apps (/health adds the pool's state)"

# --- 2. load ------------------------------------------------------------------------------------
echo; echo "== Load (30 s: /fast 100, /cpu 50, /slow 20, /variable 20 req/s)"
if run load improved -e DURATION=30s; then
  ok "improved: all thresholds pass (fast p95 $(p95 load-improved 'http_req_duration{endpoint:fast}') ms, cpu $(p95 load-improved 'http_req_duration{endpoint:cpu}') ms, slow $(p95 load-improved 'http_req_duration{endpoint:slow}') ms, variable $(p95 load-improved 'http_req_duration{endpoint:variable}') ms; $(failed_pct load-improved) % failed)"
else bad "improved: load thresholds failed (see results/load-improved.txt)"; fi
if run load baseline -e DURATION=30s; then info "baseline passes the load test too: at this traffic its event loop isn't the limit"
else info "baseline fails the load test (see results/load-baseline.txt)"; fi

# --- 3. the page's test -------------------------------------------------------------------------
echo; echo "== The page's basic-load-test.js on the page's app (stages shortened to 50 s)"
run page-basic baseline --stage 10s:20 --stage 30s:50 --stage 10s:0
rc=$?
page_p95=$(p95 page-basic-baseline http_req_duration)
if [ "$rc" = 99 ] && awk -v p="$page_p95" 'BEGIN { exit !(p > 500) }'; then
  ok "fails its own threshold p(95)<500: p95 = $page_p95 ms (a third of its requests wait 500 ms by design)"
else bad "expected the page's test to fail its p95 threshold; exit $rc, p95 $page_p95 ms"; fi

# --- 4. stress ----------------------------------------------------------------------------------
echo; echo "== Stress (/cpu in 10 s steps)"
steps=100,200,300,400,500,600,700,800,1000,1200,1600,2000
run stress baseline -e STEP=10s -e STEPS=$steps
run stress improved -e STEP=10s -e STEPS=$steps
cap_b=$(capacity baseline) cap_i=$(capacity improved)
info "capacity on /cpu: baseline $cap_b req/s, improved $cap_i req/s"
if [ "$cap_b" -gt 0 ] && [ "$((cap_i * 100))" -ge "$((cap_b * 125))" ]; then
  ok "improved holds at least 1.25x the /cpu rate ($cap_i vs $cap_b req/s)"
else bad "improved $cap_i req/s vs baseline $cap_b req/s: expected at least 1.25x"; fi

# --- 5. bottleneck ------------------------------------------------------------------------------
cpu_rate=$((cap_b * 3 / 2))
[ "$cpu_rate" -ge 100 ] || cpu_rate=600
echo; echo "== Bottleneck (/cpu at $cpu_rate req/s, 1.5x the baseline's capacity; /fast and /health probed)"
run bottleneck baseline -e DURATION=20s -e CPU_RATE=$cpu_rate
rc_b=$?
run bottleneck improved -e DURATION=20s -e CPU_RATE=$cpu_rate
rc_i=$?
fb=$(p95 bottleneck-baseline 'http_req_duration{scenario:probe_fast}') hb=$(p95 bottleneck-baseline 'http_req_duration{scenario:probe_health}')
fi_=$(p95 bottleneck-improved 'http_req_duration{scenario:probe_fast}') hi=$(p95 bottleneck-improved 'http_req_duration{scenario:probe_health}')
if [ "$rc_b" = 99 ]; then ok "baseline: /cpu overload slows the rest down (/fast p95 $fb ms, /health p95 $hb ms)"
else bad "baseline: expected /fast or /health above 50 ms under /cpu overload; /fast $fb ms, /health $hb ms"; fi
if [ "$rc_i" = 0 ]; then ok "improved: /fast and /health unaffected (/fast p95 $fi_ ms, /health p95 $hi ms)"
else bad "improved: /fast p95 $fi_ ms, /health p95 $hi ms under /cpu overload"; fi

# --- 6. spike -----------------------------------------------------------------------------------
echo; echo "== Spike (/fast: 50 -> 1000 -> 50 req/s)"
if run spike improved; then
  ok "improved: spike p95 $(p95 spike-improved 'http_req_duration{scenario:spike}') ms, after it $(p95 spike-improved 'http_req_duration{scenario:after}') ms, $(failed_pct spike-improved) % failed"
else bad "improved: spike thresholds failed (see results/spike-improved.txt)"; fi

# --- 7. report ----------------------------------------------------------------------------------
echo; echo "== Report"
./report.sh >/dev/null
sections=$(grep -c '^## ' results/REPORT.md)
runs=$(find results -name '*.json' | wc -l | tr -d ' ')
if [ "$sections" = "$runs" ] && [ "$runs" -ge 8 ]; then ok "results/REPORT.md: $sections sections, one per run"
else bad "results/REPORT.md: $sections sections for $runs runs"; fi

echo; echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
