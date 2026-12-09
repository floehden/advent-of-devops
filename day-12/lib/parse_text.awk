# Plain-text log -> normalized records (format: see analyze.awk), one per log entry.
#
#   2025-12-12T10:00:15Z INFO  GET /api/users - 200 - 45ms
#   2025-12-12T10:00:18Z WARN  Slow query detected: SELECT * FROM users - 2340ms
#   2025-12-12T10:00:25Z ERROR Uncaught exception: ...
#       at processOrder (/app/orders.js:45:20)          <- continuation of the entry above
#
# An entry starts with an ISO 8601 timestamp and a level. Every other line belongs to the entry
# before it (stack traces, multi-line messages); before the first entry it's "unparsed".
# POSIX awk only (no regex intervals, no gawk extensions): runs with macOS awk, gawk, mawk, busybox.

BEGIN { OFS = "\t"; have = 0 }

{ sub(/\r$/, "") } # CRLF files

# Timestamp: date "T" time, optional fraction, "Z" or an offset like +01:00
/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9](\.[0-9]+)?(Z|[+-][0-9][0-9]:?[0-9][0-9])[ \t]+[A-Za-z]+([ \t]|$)/ {
  flush()
  ts = $1
  level = $2
  # The message: everything after the level, leading blanks removed.
  msg = $0
  sub(/^[^ \t]+[ \t]+[^ \t]+[ \t]*/, "", msg)
  stack = ""
  have = 1
  next
}

/^[ \t]*$/ { next } # blank lines carry nothing

{
  if (have) {
    line = $0
    sub(/^[ \t]+/, "", line)
    stack = stack == "" ? line : stack " | " line
  } else {
    print "", "", "unparsed", "", "", "", "", clean($0), ""
  }
}

END {
  flush()
  print "", "", "meta", "", "", "", NR, "", "" # physical line count, for the report
}

function flush(   kind, method, path, status, duration, m, rest, f) {
  if (!have) return
  kind = "other"; method = ""; path = ""; status = ""; duration = ""; m = msg
  # Request: "GET /api/users - 200 - 45ms"
  if (msg ~ /^[A-Z]+ [^ ]+ - [0-9][0-9][0-9] - [0-9]+(\.[0-9]+)?ms$/) {
    kind = "request"
    split(msg, f, " ")
    method = f[1]; path = f[2]; status = f[4]; duration = f[6]
    sub(/ms$/, "", duration)
  # Slow query: "Slow query detected: SELECT * FROM users - 2340ms"
  } else if (msg ~ /^Slow query detected: .* - [0-9]+(\.[0-9]+)?ms$/) {
    kind = "query"
    rest = msg
    sub(/^Slow query detected: /, "", rest)
    duration = rest
    sub(/.* - /, "", duration)
    sub(/ms$/, "", duration)
    sub(/ - [0-9.]+ms$/, "", rest)
    m = rest
  }
  print ts, level, kind, method, path, status, duration, clean(m), clean(stack)
  have = 0
}

# Fields are tab-separated: no tabs inside them.
function clean(s) { gsub(/\t/, " ", s); return s }
