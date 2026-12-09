# Normalized records -> report (or filtered records). Shared by parse_logs.sh and
# parse_json_logs.sh, so both formats get the same statistics.
#
# Input: one record per log entry, tab-separated (parse_text.awk, parse_json.jq):
#   1 timestamp  2 level  3 kind (request|query|other|unparsed)  4 method  5 path  6 status
#   7 duration in ms  8 message (for queries: the query)  9 stack trace (frames joined with " | ")
#
# Variables (-v): mode (report|records), since, until (ISO 8601, inclusive), slow_ms, top, burst,
# label (file names), tmp (temp file for the sorted durations). The text parser adds a "meta"
# record with the number of physical lines.
# POSIX awk only: runs with macOS awk, gawk, mawk and busybox awk.

BEGIN {
  FS = "\t"; OFS = "\t"
  if (mode == "") mode = "report"
  if (slow_ms == "") slow_ms = 1000
  if (top == "") top = 5
  if (burst == "") burst = 3
  since_e = ""; until_e = ""
  if (since != "") { if (!parse_ts(since)) { die("--since: not an ISO 8601 timestamp: " since); exit 2 }; since_e = TS_EPOCH }
  if (until != "") { if (!parse_ts(until)) { die("--until: not an ISO 8601 timestamp: " until); exit 2 }; until_e = TS_EPOCH }
  entries = 0; unparsed = 0; bad_ts = 0; outside = 0; out_of_order = 0; prev_e = ""
  nreq = 0; req_sum = 0; nerr = 0; nslow_req = 0; n5xx = 0; nquery = 0
  # Durations go through sort(1): an awk-written sort took 27 s for 880,000 values in macOS awk.
  sorter = "LC_ALL=C sort -n > \"" tmp "\""
}

$3 == "meta" { lines = $7; next }
$3 == "unparsed" { unparsed++; if (mode == "records") print; next }

{
  # Timestamps: converted to UTC; entries without a valid one are counted, and excluded when a
  # time range is given (they can't be placed in it).
  if (parse_ts($1)) {
    e = TS_EPOCH
    if ((since_e != "" && e < since_e) || (until_e != "" && e > until_e)) { outside++; next }
    ts = TS_UTC
    if (prev_e != "" && e < prev_e) out_of_order++
    prev_e = e
    if (first_e == "" || e < first_e) { first_e = e; first_ts = ts }
    if (last_e == "" || e > last_e) { last_e = e; last_ts = ts }
    minute = substr(ts, 1, 16)
  } else {
    bad_ts++
    if (since_e != "" || until_e != "") { outside++; next }
    minute = ""; ts = $1
  }

  # Variables, not $1/$2 assignments: assigning a field makes awk rebuild the whole line.
  lvl = ($2 in level_cache) ? level_cache[$2] : (level_cache[$2] = level_name($2))
  entries++
  if (mode == "records") { $1 = ts; $2 = lvl; print; next }

  level_count[lvl]++
  if (!(lvl in level_order)) { level_order[lvl] = ++nlevels; level_list[nlevels] = lvl }
  if (minute != "") minute_entries[minute]++

  d = $7
  if ($3 == "request") {
    nreq++
    status_class[substr($6, 1, 1)]++
    if ($6 ~ /^5/) n5xx++
    if (d != "") {
      print d | sorter; ndur++; req_sum += d
      if (d + 0 >= slow_ms + 0) nslow_req++
      if (slow_req["n"] < top + 0 || d + 0 > slow_req["v" slow_req["n"]]) # sprintf only when it gets in
        keep_top(slow_req, top, d + 0, sprintf("%8s ms  %s %s %s  %s", d, $4, $5, $6, ts))
      r = route($5)
      route_count[r]++; route_sum[r] += d
      if (!(r in route_max) || d + 0 > route_max[r]) route_max[r] = d + 0
      if ($6 ~ /^5/) route_5xx[r]++
    }
  } else if ($3 == "query") {
    nquery++
    if (slow_query["n"] < top + 0 || d + 0 > slow_query["v" slow_query["n"]])
      keep_top(slow_query, top, d + 0, sprintf("%8s ms  %s  %s", d, $8, ts))
  }

  if (lvl == "ERROR" || lvl == "FATAL") {
    nerr++
    if (minute != "") minute_errors[minute]++
    key = pattern($8)
    if (!(key in err_count)) { err_order[++nerrkeys] = key; err_frame[key] = first_frame($9) }
    err_count[key]++
  }
}

END {
  if (dead) exit 2
  if (mode == "records") exit

  printf "=== Log Analysis Report: %s ===\n\n", label
  printf "Entries:      %d", entries
  if (lines != "" && lines != entries + unparsed) printf " (%d lines: the others are stack traces, continuation and blank lines)", lines
  printf "\n"
  if (since != "" || until != "") printf "Time filter:  %s .. %s (%d entries outside)\n", (since == "" ? "start" : since), (until == "" ? "end" : until), outside
  if (first_ts != "") printf "Time range:   %s .. %s (UTC)\n", first_ts, last_ts

  printf "\nLevels:\n"
  for (i = 1; i <= nlevels; i++) for (j = i + 1; j <= nlevels; j++)
    if (level_count[level_list[j]] > level_count[level_list[i]]) { t = level_list[i]; level_list[i] = level_list[j]; level_list[j] = t }
  for (i = 1; i <= nlevels; i++) printf "  %6d %s\n", level_count[level_list[i]], level_list[i]

  printf "\nErrors: %d (%d distinct)\n", nerr, nerrkeys
  # By count, most frequent first (selection sort: there are few distinct patterns)
  for (i = 1; i <= nerrkeys; i++) for (j = i + 1; j <= nerrkeys; j++)
    if (err_count[err_order[j]] > err_count[err_order[i]]) { t = err_order[i]; err_order[i] = err_order[j]; err_order[j] = t }
  for (i = 1; i <= nerrkeys && i <= top; i++) {
    key = err_order[i]
    printf "  %6d %s\n", err_count[key], key
    if (err_frame[key] != "") printf "         %s\n", err_frame[key]
  }

  printf "\nRequests: %d (2xx: %d, 3xx: %d, 4xx: %d, 5xx: %d)\n", nreq, status_class[2], status_class[3], status_class[4], status_class[5]
  if (ndur > 0) {
    close(sorter)
    n = 0
    while ((getline v < tmp) > 0) durations[++n] = v
    close(tmp)
    printf "  Response time: min %s ms, avg %.1f ms, p50 %s ms, p95 %s ms, p99 %s ms, max %s ms\n",
      durations[1], req_sum / ndur, pct(durations, ndur, 50), pct(durations, ndur, 95), pct(durations, ndur, 99), durations[ndur]
    nroutes = 0; w = 5
    for (r in route_count) { rlist[++nroutes] = r; if (length(r) > w) w = length(r) }
    printf "  By route:\n    %-" w "s  count   avg ms   max ms   5xx\n", "route"
    for (i = 1; i <= nroutes; i++) for (j = i + 1; j <= nroutes; j++)
      if (route_count[rlist[j]] > route_count[rlist[i]] || (route_count[rlist[j]] == route_count[rlist[i]] && rlist[j] < rlist[i])) { t = rlist[i]; rlist[i] = rlist[j]; rlist[j] = t }
    for (i = 1; i <= nroutes && i <= top; i++)
      printf "    %-" w "s  %5d %8.1f %8d %5d\n", rlist[i], route_count[rlist[i]], route_sum[rlist[i]] / route_count[rlist[i]], route_max[rlist[i]], route_5xx[rlist[i]]
    printf "  Slowest requests:\n"
    for (i = 1; i <= slow_req["n"]; i++) printf "  %s\n", slow_req[i]
  }

  printf "\nSlow queries: %d\n", nquery
  for (i = 1; i <= slow_query["n"] && i <= top; i++) printf "  %s\n", slow_query[i]

  printf "\nAnomalies:\n"
  printf "  %-30s %d\n", "slow requests (>= " slow_ms " ms):", nslow_req
  printf "  %-30s %d\n", "server errors (5xx):", n5xx
  worst = ""; nbursts = 0
  for (m in minute_errors) {
    if (minute_errors[m] >= burst + 0) nbursts++
    if (worst == "" || minute_errors[m] > minute_errors[worst] || (minute_errors[m] == minute_errors[worst] && m < worst)) worst = m
  }
  printf "  %-30s %d", "error bursts (>= " burst "/minute):", nbursts
  if (worst != "") printf " (worst: %sZ, %d errors in %d entries)", worst, minute_errors[worst], minute_entries[worst]
  printf "\n"
  printf "  %-30s %d\n", "timestamps out of order:", out_of_order
  printf "  %-30s %d\n", "invalid timestamps:", bad_ts
  printf "  %-30s %d\n", "unparsed lines:", unparsed
}

function die(msg) { print "error: " msg > "/dev/stderr"; dead = 1 } # END runs after exit in BEGIN

# Level names differ between loggers: warning/warn, err/error, critical/fatal.
function level_name(l) {
  l = toupper(l)
  if (l == "WARNING") return "WARN"
  if (l == "ERR") return "ERROR"
  if (l == "CRITICAL" || l == "CRIT" || l == "PANIC") return "FATAL"
  if (l == "") return "UNKNOWN"
  return l
}

# ISO 8601 -> TS_EPOCH (seconds, with fraction) and TS_UTC (normalized string). Offsets like
# +01:00 are converted to UTC by arithmetic: no date(1), no gawk mktime().
function parse_ts(s,   y, mo, d, h, mi, sec, frac, off, sign, oh, om, days, e) {
  if (s !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9][T ][0-9][0-9]:[0-9][0-9]:[0-9][0-9](\.[0-9]+)?(Z|z|[+-][0-9][0-9]:?[0-9][0-9])$/) return 0
  y = substr(s, 1, 4) + 0; mo = substr(s, 6, 2) + 0; d = substr(s, 9, 2) + 0
  h = substr(s, 12, 2) + 0; mi = substr(s, 15, 2) + 0; sec = substr(s, 18, 2) + 0
  if (mo < 1 || mo > 12 || d < 1 || d > 31 || h > 23 || mi > 59 || sec > 60) return 0
  frac = ""
  off = substr(s, 20)
  if (off ~ /^\./) { match(off, /^\.[0-9]+/); frac = substr(off, 1, RLENGTH); off = substr(off, RLENGTH + 1) }
  days = substr(s, 1, 10)
  if (!(days in day_cache)) day_cache[days] = days_from_civil(y, mo, d)
  e = day_cache[days] * 86400 + h * 3600 + mi * 60 + sec
  if (off == "z") off = "Z"
  if (off != "Z") {
    sign = substr(off, 1, 1) == "-" ? -1 : 1
    gsub(/:/, "", off)
    oh = substr(off, 2, 2) + 0; om = substr(off, 4, 2) + 0
    e -= sign * (oh * 3600 + om * 60)
  }
  TS_EPOCH = e + (frac == "" ? 0 : ("0" frac) + 0)
  # Already UTC ("Z"): keep the string, only the epoch is needed
  if (off == "Z") TS_UTC = substr(s, 11, 1) == "T" ? s : substr(s, 1, 10) "T" substr(s, 12)
  else TS_UTC = format_utc(e) frac "Z"
  return 1
}

# Days since 1970-01-01 (proleptic Gregorian; Howard Hinnant's algorithm)
function days_from_civil(y, m, d,   era, yoe, doy, doe) {
  if (m <= 2) y--
  era = int((y >= 0 ? y : y - 399) / 400)
  yoe = y - era * 400
  doy = int((153 * (m + (m > 2 ? -3 : 9)) + 2) / 5) + d - 1
  doe = yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy
  return era * 146097 + doe - 719468
}

function format_utc(e,   days, rem, z, era, doe, yoe, y, doy, mp, d, m) {
  days = int(e / 86400); rem = e - days * 86400
  if (rem < 0) { rem += 86400; days-- }
  z = days + 719468
  era = int((z >= 0 ? z : z - 146096) / 146097)
  doe = z - era * 146097
  yoe = int((doe - int(doe / 1460) + int(doe / 36524) - int(doe / 146096)) / 365)
  y = yoe + era * 400
  doy = doe - (365 * yoe + int(yoe / 4) - int(yoe / 100))
  mp = int((5 * doy + 2) / 153)
  d = doy - int((153 * mp + 2) / 5) + 1
  m = mp + (mp < 10 ? 3 : -9)
  if (m <= 2) y++
  return sprintf("%04d-%02d-%02dT%02d:%02d:%02d", y, m, d, int(rem / 3600), int(rem % 3600 / 60), rem % 60)
}

# Group errors by message pattern: numbers, hex ids and quoted values vary, the message doesn't.
function pattern(s) {
  gsub(/[0-9a-fA-F]+-[0-9a-fA-F]+-[0-9a-fA-F]+-[0-9a-fA-F]+-[0-9a-fA-F]+/, "<uuid>", s)
  gsub(/0x[0-9a-fA-F]+/, "<hex>", s)
  gsub(/[0-9]+/, "<n>", s)
  return s
}

# /api/users/123?x=1 -> /api/users/:id (one row per route, not per user)
function route(p,   n, parts, i, out) {
  if (p !~ /[0-9?#]/) return p == "" ? "/" : p # nothing to replace: most paths
  sub(/[?#].*/, "", p)
  n = split(p, parts, "/")
  out = ""
  for (i = 2; i <= n; i++) {
    if (parts[i] ~ /^[0-9]+$/) parts[i] = ":id"
    else if (parts[i] ~ /^[0-9a-fA-F-]+$/ && length(parts[i]) >= 16) parts[i] = ":id"
    out = out "/" parts[i]
  }
  return out == "" ? "/" : out
}

# First and last line of a stack trace: Java/Node put the failing frame first, Python last.
function first_frame(stack,   first, last, n, parts) {
  if (stack == "") return ""
  n = split(stack, parts, / \| /)
  first = parts[1]; last = parts[n]
  return n == 1 ? first : first " ... " last " (" n " lines)"
}

# Keep the n largest values with their text, sorted descending: arr[1..arr["n"]].
function keep_top(arr, n, value, text,   i) {
  if (arr["n"] == "") arr["n"] = 0
  if (arr["n"] >= n && value <= arr["v" arr["n"]]) return
  i = (arr["n"] < n) ? ++arr["n"] : arr["n"]
  while (i > 1 && arr["v" (i - 1)] < value) { arr[i] = arr[i - 1]; arr["v" i] = arr["v" (i - 1)]; i-- }
  arr[i] = text; arr["v" i] = value
}

# Nearest-rank percentile of sorted[1..n]
function pct(sorted, n, p,   k) { k = int((p * n + 99) / 100); if (k < 1) k = 1; return sorted[k] }
