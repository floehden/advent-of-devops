#!/usr/bin/env bash
# Generates a large log in both formats with the same content, for benchmarks and scale tests.
# Deterministic (fixed seed): the same N gives the same files with the same awk. Each awk has its
# own rand(), so gawk and mawk generate different (equally valid) files.
#
#   tests/gen_logs.sh 1000000 /tmp/big      # -> /tmp/big.log and /tmp/big-json.log
#
# Mix per entry: 88 % requests (2 % of them 5xx, 3 % 404), 4 % slow queries, 3 % errors (a third
# with a two-line stack trace), 5 % other INFO/WARN lines. One entry per 10 ms.
set -euo pipefail
n=${1:?number of entries}
out=${2:?output path prefix}

"${AWK:-awk}" -v n="$n" -v text="$out.log" -v json="$out-json.log" 'BEGIN {
  srand(42)
  split("/api/users /api/products /api/orders /health /api/users/ID /api/orders/ID", routes, " ")
  split("GET GET GET POST PUT DELETE", methods, " ")
  split("Database connection failed: timeout after 5000ms|Failed to process payment: Invalid card number|Cache unavailable: connection refused|Uncaught exception: TypeError: Cannot read property ID of undefined", errors, "|")
  start = 1765533600 # 2025-12-12T10:00:00Z
  for (i = 0; i < n; i++) {
    t = start + int(i / 100); ms = (i % 100) * 10
    ts = sprintf("%s.%03dZ", iso(t), ms)
    r = rand()
    if (r < 0.88) {
      # Concatenation, not sub(/ID/, <number>, p): in mawk 1.3.4, sub() with a replacement that
      # differs on every call gets slower with every call (1M entries: 8 minutes instead of 15 s).
      p = routes[int(rand() * 6) + 1]; id = int(rand() * 100000)
      if (p ~ /ID$/) p = substr(p, 1, length(p) - 2) id
      m = methods[int(rand() * 6) + 1]
      s = rand(); st = s < 0.02 ? 500 : (s < 0.05 ? 404 : (m == "POST" ? 201 : 200))
      d = int(-log(1 - rand()) * 60) + 1 # exponential, mean ~60 ms
      if (rand() < 0.005) d += 1500       # a few slow ones
      printf "%s INFO  %s %s - %d - %dms\n", ts, m, p, st, d > text
      printf "{\"timestamp\":\"%s\",\"level\":\"info\",\"message\":\"Request completed\",\"method\":\"%s\",\"path\":\"%s\",\"status\":%d,\"duration\":%d}\n", ts, m, p, st, d > json
    } else if (r < 0.92) {
      d = 1000 + int(rand() * 4000); q = "SELECT * FROM orders WHERE user_id = " int(rand() * 1000)
      printf "%s WARN  Slow query detected: %s - %dms\n", ts, q, d > text
      printf "{\"timestamp\":\"%s\",\"level\":\"warn\",\"message\":\"Slow query detected\",\"query\":\"%s\",\"duration\":%d}\n", ts, q, d > json
    } else if (r < 0.95) {
      e = errors[int(rand() * 4) + 1]; sub(/ID/, "\x27id\x27", e)
      printf "%s ERROR %s\n", ts, e > text
      split(e, parts, ": ")
      stack = ""
      if (rand() < 0.33) {
        printf "    at processOrder (/app/orders.js:45:20)\n    at Layer.handle (/app/node_modules/express/lib/router/layer.js:95:5)\n" > text
        stack = ",\"stack\":\"at processOrder (/app/orders.js:45:20)\""
      }
      msg = parts[1]; err = substr(e, length(parts[1]) + 3)
      printf "{\"timestamp\":\"%s\",\"level\":\"error\",\"message\":\"%s\",\"error\":\"%s\"%s}\n", ts, msg, err, stack > json
    } else {
      lvl = rand() < 0.5 ? "INFO" : "WARN"
      printf "%s %-5s Cache hit ratio %d%%\n", ts, lvl, int(rand() * 100) > text
      printf "{\"timestamp\":\"%s\",\"level\":\"%s\",\"message\":\"Cache hit ratio %d%%\"}\n", ts, tolower(lvl), int(rand() * 100) > json
    }
  }
}
function iso(e,   days, rem, z, era, doe, yoe, y, doy, mp, d, m) {
  days = int(e / 86400); rem = e - days * 86400; z = days + 719468
  era = int(z / 146097); doe = z - era * 146097
  yoe = int((doe - int(doe / 1460) + int(doe / 36524) - int(doe / 146096)) / 365)
  y = yoe + era * 400; doy = doe - (365 * yoe + int(yoe / 4) - int(yoe / 100))
  mp = int((5 * doy + 2) / 153); d = doy - int((153 * mp + 2) / 5) + 1; m = mp + (mp < 10 ? 3 : -9)
  if (m <= 2) y++
  return sprintf("%04d-%02d-%02dT%02d:%02d:%02d", y, m, d, int(rem / 3600), int(rem % 3600 / 60), rem % 60)
}'
