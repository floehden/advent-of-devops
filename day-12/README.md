# Day 12 – Log Parsing

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-12>
> **Difficulty:** Intermediate · **Topic:** Observability

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

Day 11 sent the logs to Loki. Often there is no Loki: a log file on a server, `kubectl logs`, an
attachment in a ticket. Then the tools are the ones every machine has: `grep`, `awk`, `sed`,
`jq`. Today's job is two reusable scripts that turn a log file into a report (errors, request
statistics, slow queries, anomalies) for both kinds of logs:

```text
2025-12-12T10:00:15Z INFO  GET /api/users - 200 - 45ms                         plain text
{"timestamp":"2025-12-12T10:00:15Z","level":"info","method":"GET",...}         JSON lines
```

The hard part isn't the happy path. It's everything that makes one-liners lie: stack traces
spread over several lines, "ERROR" inside a message that isn't an error, durations of different
things mixed into one average, time zones, broken lines.

## Today's Challenge

### Scenario

Your application logs are overwhelming. Thousands of log lines per minute, mixed formats and
buried errors make it impossible to find what you need. You need to master log parsing to extract
signal from noise.

### Task

Parse and analyze application logs to find issues and extract metrics.

### Requirements

- [x] Parse structured (JSON) and unstructured logs
- [x] Extract specific fields and patterns
- [x] Calculate log-based metrics
- [x] Find errors and anomalies
- [x] Create useful log queries

### Targets

- [x] Successfully parse JSON logs
- [x] Extract error patterns
- [x] Calculate request statistics
- [x] Identify slow queries
- [x] Create reusable parsing scripts

### Sample logs (from the page)

`application.log`: ten entries in plain text (`<timestamp> <LEVEL> <message>`): requests like
`GET /api/users - 200 - 45ms`, a slow query, three errors, one of them with a two-line stack
trace. `application-json.log`: the same events as JSON lines. Both are in
[`samples/`](samples/), unchanged.

### Result and validation (from the page)

`parse_logs.sh` and `parse_json_logs.sh` (not shown), with an expected report: 10 lines; 5 INFO,
3 ERROR, 2 WARN; 3 errors; response time count 6, min 3, max 2340, avg 394 ms. Real-time
monitoring with `tail -f | grep`, `tail -f | jq`, `watch grep -c` and a `while read` alert loop.
The checklist: `grep -c "ERROR"`, `jq '.'` as a validity check, the average duration with
`jq -s`, a time range with `sed -n '/10:00:15/,/10:00:25/p'`, the scripts' exit code. Advanced:
stack traces with `awk '/ERROR/,/^[^[:space:]]/'`, `rg`, `parallel --pipe`, "indexing" with
`awk '{a[NR]=$0} ...'`, correlation with `grep "$REQUEST_ID" *.log | sort`.

### Best practices (from the page)

| Do | Don't |
|---|---|
| Structured logging (JSON) | Log sensitive data (PII, passwords, tokens) |
| Include context: timestamps, request IDs, user IDs | Log too much |
| Use appropriate levels | Parse in production: use log aggregation |
| Aggregate centrally | Ignore time zones: use UTC |
| Dashboards for common queries | Skip sampling of high-volume logs |
| Alerts: act on logs | |

## Key concepts

### Lines are not entries

A log *entry* is one event. In plain text it usually starts with a timestamp, but it can continue
over several *lines*: stack traces, multi-line messages. Every per-line tool (`grep`, `wc -l`,
`awk '{print $2}'`) counts lines. The page's sample has 12 lines and 10 entries, and
`awk '{print $2}' | uniq -c` counts `processOrder` and `Layer.handle` as log levels.

The way out is the rule log shippers use (Fluent Bit, Alloy, Logstash multiline): **a line that
starts with a timestamp starts an entry; every other line belongs to the entry before it.** In
awk that's one variable:

```awk
/^[0-9][0-9][0-9][0-9]-/ { show = ($2 == "ERROR") }   # an entry starts: decide for all its lines
show                                                  # print the entry and its continuation lines
```

### Text matches are not fields

`grep -c ERROR` counts lines that contain the text ERROR anywhere: `GET /api/ERROR-codes`,
`Retrying after ERROR in upstream`, a stack frame in `ErrorHandler.java`. The level is a
*field*: the second column (`$2 == "ERROR"`) or `.level` in JSON. Plain text needs a parser per
format; JSON brings the fields along. That's why "use structured logging" is the first best
practice.

### Means lie, percentiles don't (as much)

An average needs a population of the same kind of thing. The page's `jq -s` average mixes request
durations (45, 123, 89, 3, 67 ms) with the duration of a slow query (2340 ms) and reports 444.5
ms; the requests averaged 65.4 ms. On a million generated entries the same command says 192 ms
for requests that averaged 68 ms. And even a correct average hides the tail: there, p50 is 42 ms,
p95 187 ms, p99 317 ms. Users feel the p95, not the mean.

A **percentile** needs all values sorted: p95 is the value 95 % of requests are at or below
(nearest rank). In awk that means collecting the values and sorting them, which is where all
the time went (see [What the tools found](#what-the-tools-found)).

### Patterns, not messages

`Retrying user 17 after timeout` and `Retrying user 99 after timeout` are the same error.
Counting distinct messages counts users. Replacing numbers, hex values and UUIDs with
placeholders (`Retrying user <n> after timeout`) groups them, the way Sentry or Loki's pattern
detection do. Same for routes: `/api/users/123` and `/api/users/456` are one route,
`/api/users/:id` (Day 11's cardinality lesson, again).

### Time: UTC, and compare instants, not strings

ISO 8601 timestamps sort as strings only if they all have the same format and offset.
`10:00:15.5Z` sorts *before* `10:00:15Z` as a string ('.' < 'Z'), and `11:00:02+01:00` is the
same instant as `10:00:02Z`. The scripts convert every timestamp to an epoch number (with plain
arithmetic: POSIX awk has no date functions) and compare numbers.

## Where our setup differs from the page

| | Page | Here | Why |
|---|---|---|---|
| Scripts | `parse_logs.sh`, `parse_json_logs.sh` (not shown) | the same two names, sharing one analyzer | both formats get exactly the same statistics |
| Expected report | 10 lines; 5 INFO / 3 ERROR / 2 WARN; avg 394 ms over 6 | 10 entries in 12 lines; 6 / 3 / 1; requests: 5, avg 65.4 ms; the query separately | the page's numbers don't match its own sample ([test](#results)) |
| Response time | one statistic over everything with a duration | requests only: min, avg, p50, p95, p99, max, per route | a 2.3 s query isn't a slow request |
| Errors | top messages | grouped by pattern, with the first and last line of the stack trace | 1,000 users with the same error are one problem |
| Time range | `sed -n '/10:00:15/,/10:00:25/p'` | `--since`/`--until`, ISO 8601 with any offset, compared as instants | the `sed` range drops the last entry's stack trace and runs to the end of the file if the end time doesn't occur |
| Stack traces | `awk '/ERROR/,/^[^[:space:]]/'` | entries with their continuation lines | the page's range ends on the line it starts on: it prints no stack frames at all |
| Broken JSON | `jq '.'` (aborts on the first bad line) | every line parsed alone, bad ones counted as "unparsed" | one truncated line shouldn't hide the rest of the file |
| Alert loop | `while read; echo \| grep -q` | `grep --line-buffered` | two processes per line: 360 lines/s ([experiment](#experiments)) |
| Tests | the checklist | 50 tests (samples, edge cases, cookbook), 4 awks, bash 3.2, 1 million entries in CI | |

## Tools

| Tool | Version | Used for |
|---|---|---|
| bash | 3.2.57 (macOS), 5.x (Linux) | the scripts; nothing newer than 3.2 used |
| awk | macOS awk 20200816, gawk 5.3.2, mawk 1.3.4, busybox | parsing plain text, the analysis; POSIX only |
| jq | 1.6 or newer (tested: 1.6, 1.7, 1.8.1, 1.8.2) | parsing JSON lines |
| sort | system | sorting durations for the percentiles |
| ripgrep | 14.1.1 | benchmark only |
| shellcheck | 0.12.0 local, CI the runner's | the scripts |
| Docker (ubuntu, alpine images) | | mawk and busybox awk locally |

## How to verify

```bash
cd day-12
./parse_logs.sh samples/application.log
./parse_json_logs.sh samples/application-json.log
./parse_logs.sh --since 2025-12-12T10:00:15Z --until 2025-12-12T10:00:25Z samples/application.log
./parse_logs.sh --records samples/application.log        # normalized, tab-separated, for your own queries
kubectl logs deploy/app | ./parse_json_logs.sh           # stdin works too

./test.sh                    # 50 tests; AWK=gawk ./test.sh for another awk
tests/scale.sh 1000000       # generate 1M entries in both formats, compare the reports
```

CI: [`.github/workflows/day-12-log-parsing.yml`](../.github/workflows/day-12-log-parsing.yml):
Linux (default awk, mawk, gawk, busybox awk in Alpine, jq 1.6 and mawk in Debian 12,
shellcheck, scale test) and macOS (BSD awk, bash 3.2, scale test).

## My solution

### Files

```text
day-12/
├── parse_logs.sh           # plain text  -> lib/parse_text.awk -> lib/analyze.awk
├── parse_json_logs.sh      # JSON lines  -> lib/parse_json.jq  -> lib/analyze.awk
├── lib/
│   ├── common.sh           # options, the pipeline
│   ├── parse_text.awk      # entries from lines: timestamp + level start one, the rest continues it
│   ├── parse_json.jq       # one record per line; broken lines become "unparsed"
│   └── analyze.awk         # UTC conversion, time filter, statistics, the report
├── samples/                # the page's two files, unchanged
├── tests/
│   ├── fixtures/edge.log, edge-json.log   # CRLF, offsets, broken JSON, tracebacks, ...
│   ├── gen_logs.sh         # N entries in both formats, same content, fixed seed (per awk)
│   └── scale.sh            # both reports on N entries must agree with each other and with grep
└── test.sh                 # 50 tests
```

### How it works

```text
plain text ──parse_text.awk──┐
                             ├──▶ records (tab-separated) ──analyze.awk──▶ report
JSON lines ──parse_json.jq───┘    time level kind method path status duration message stack
```

Each parser knows one format and turns every entry into the same nine fields. Everything after
that (UTC conversion, the time filter, levels, error patterns, request statistics, routes, slow
queries, anomalies) happens once, in `analyze.awk`. `--records` prints the records instead of
the report, for questions the report doesn't answer:

```bash
./parse_logs.sh --records app.log | awk -F'\t' '$3 == "request" && $6 >= 500'   # all 5xx
```

The report for the page's plain-text sample:

```text
=== Log Analysis Report: samples/application.log ===

Entries:      10 (12 lines: the others are stack traces, continuation and blank lines)
Time range:   2025-12-12T10:00:01Z .. 2025-12-12T10:00:30Z (UTC)

Levels:
       6 INFO
       3 ERROR
       1 WARN

Errors: 3 (3 distinct)
       1 Database connection failed: timeout after <n>ms
       1 Failed to process payment: Invalid card number
       1 Uncaught exception: TypeError: Cannot read property 'id' of undefined
         at processOrder (/app/orders.js:45:20) ... at Layer.handle (/app/node_modules/express/lib/router/layer.js:95:5) (2 lines)

Requests: 5 (2xx: 5, 3xx: 0, 4xx: 0, 5xx: 0)
  Response time: min 3 ms, avg 65.4 ms, p50 67 ms, p95 123 ms, p99 123 ms, max 123 ms
  By route:
    route           count   avg ms   max ms   5xx
    /api/orders         1     89.0       89     0
    /api/products       1    123.0      123     0
    /api/users          1     45.0       45     0
    /api/users/:id      1     67.0       67     0
    /health             1      3.0        3     0
  Slowest requests:
       123 ms  GET /api/products 200  2025-12-12T10:00:16Z
        89 ms  POST /api/orders 201  2025-12-12T10:00:20Z
        67 ms  GET /api/users/123 200  2025-12-12T10:00:30Z
        45 ms  GET /api/users 200  2025-12-12T10:00:15Z
         3 ms  GET /health 200  2025-12-12T10:00:22Z

Slow queries: 1
      2340 ms  SELECT * FROM users  2025-12-12T10:00:18Z

Anomalies:
  slow requests (>= 1000 ms):    0
  server errors (5xx):           0
  error bursts (>= 3/minute):    1 (worst: 2025-12-12T10:00Z, 3 errors in 10 entries)
  timestamps out of order:       0
  invalid timestamps:            0
  unparsed lines:                0
```

The JSON report is the same from "Levels" on, except for the payment error's wording
(`Payment processing failed: Invalid card number`: the JSON log says it differently, and the
`error` field is appended to the message).

### Design decisions

- **Two parsers, one analyzer.** The statistics are written once; a third format (nginx, syslog)
  is one more parser. The tests compare the two reports, so a parser that drifts shows up.
- **POSIX awk, bash 3.2, jq 1.6: nothing to install.** The scripts have to run where the logs are: a
  server, a container, a Mac. No gawk extensions (`mktime`, `asort`) and no regex intervals (`{4}`),
  which is why the UTC conversion is arithmetic (Howard Hinnant's `days_from_civil`) and the
  percentiles use `sort -n`. Tested with all four common awks.
- **An entry starts with a timestamp and a level; everything else continues it.** Indented or
  not: a Python traceback ends with an unindented `MemoryError`. Only lines before the first
  entry are "unparsed".
- **Broken input is counted, never fatal.** Bad JSON lines, timestamps that aren't ISO 8601,
  out-of-order timestamps (merged files, clock skew) all end up in "Anomalies". A report that
  silently skips lines is worse than one that says how many it couldn't read.
- **Requests and queries are different populations.** Request statistics come from requests
  only; queries get their own list. Status classes and 5xx per route next to the latency.
- **Field names vary.** `timestamp`/`time`/`ts`/`@timestamp`, `level`/`severity`,
  `message`/`msg`, `duration`/`duration_ms`, durations as numbers or numeric strings; levels
  `WARNING` → `WARN`, `CRITICAL` → `FATAL`, any case.
- **Thresholds are options** (`--slow-ms`, `--burst`, `--top`): 3 errors a minute is a burst for
  the sample and normal for a million entries (167 of 167 minutes had more).
- **No sensitive data added.** The report shows messages and paths as logged; query strings are
  cut from routes. Whatever PII is in the log is in the log: the place to fix that is the logger.

### Query cookbook

Correct versions of the page's one-liners, all exercised by `test.sh`:

```bash
# Errors with their stack traces (the page's awk range prints no frames)
awk '/^[0-9][0-9][0-9][0-9]-/ { show = ($2 == "ERROR" || $2 == "FATAL") } show' application.log

# A time range, continuation lines included (string compare: same format and offset only)
awk -v from=2025-12-12T10:00:15Z -v to=2025-12-12T10:00:25Z \
  '/^[0-9][0-9][0-9][0-9]-/ { show = ($1 >= from && $1 <= to) } show' application.log

# Count errors by level, not by text
awk '$2 == "ERROR"' application.log | wc -l
jq -c 'select(.level == "error")' application-json.log | wc -l

# JSON: average of requests only, streaming (jq -s holds the whole file in memory)
jq -n 'reduce (inputs | select(.status != null) | .duration) as $d ({n: 0, sum: 0};
  .n += 1 | .sum += $d) | .sum / .n' application-json.log

# JSON that survives broken lines and non-object lines (fromjson? alone fails on [1,2,3])
jq -R -c 'fromjson? | objects | select(.level == "error")' application-json.log

# Follow and alert: --line-buffered, or GNU grep holds matches in a 4 KB buffer when piped
tail -F application.log | grep --line-buffered -E ' (ERROR|FATAL) ' | while IFS= read -r line; do
  echo "ALERT: $line"   # notify here
done
tail -F application-json.log | jq -R --unbuffered -c 'fromjson? | objects | select(.level == "error")'

# Errors per minute, 5xx per route, slowest requests: from the normalized records
./parse_logs.sh --records application.log | awk -F'\t' '$2 == "ERROR" { print substr($1, 1, 16) }' | uniq -c
./parse_logs.sh --records application.log | awk -F'\t' '$3 == "request" && $6 ~ /^5/ { print $5 }' | sort | uniq -c
./parse_logs.sh --records application.log | awk -F'\t' '$3 == "request"' | sort -t "$(printf '\t')" -k7,7nr | head

# One request ID across several files, in time order: -h, or grep prefixes the file name and
# sort orders by file instead of by time
grep -h "$REQUEST_ID" app-*.log | sort
```

### Results

`./test.sh` (50 tests, 0.8 s):

```text
awk: awk (awk version 20200816)
Sample: application.log (plain text)
  PASS 10 entries in 12 lines (2 stack trace lines belong to the exception)
  PASS levels: 6 INFO, 3 ERROR, 1 WARN (the page's expected output says 5/3/2)
  PASS 3 errors, the exception with its stack frames
  PASS 5 requests, all 2xx
  PASS response time from requests only: avg 65.4 ms (not 444.5 with the slow query mixed in)
  PASS /api/users/123 counted as route /api/users/:id
  PASS slow query found: 2340 ms SELECT * FROM users
  PASS the 3 errors within one minute are a burst
Sample: application-json.log (JSON lines)
  PASS 10 entries, no unparsed lines
  PASS levels, requests, routes, slow queries, anomalies identical to the text log
  PASS JSON error fields joined into the message: Payment processing failed: Invalid card number
Time range
  PASS 10:00:15 to 10:00:25 inclusive: 8 entries
  PASS the last entry keeps its stack trace (the page's sed range cuts it off)
  PASS same range given in +01:00: same entries
  PASS an end time that doesn't occur in the log: up to it, not to the end of the file (7 entries)
  PASS JSON log, same range: 8 entries
  PASS report shows the filter and how many entries were outside
Edge cases: plain text
  PASS CRLF line endings removed
  PASS line before the first entry: unparsed, not dropped
  PASS +01:00 converted to UTC (11:00:02+01:00 -> 10:00:02Z)
  PASS WARNING counted as WARN, lowercase info as INFO
  PASS "ERROR" in an INFO line's path isn't an error (grep -c ERROR says 3)
  PASS FATAL counts as an error; ERROR + FATAL = 3
  PASS errors grouped by pattern: "Retrying user 17/99" -> one pattern, 2 times
  PASS Python traceback attached to its entry, first and last line shown
  PASS query string and id dropped from the route: /api/users/:id
  PASS fraction of a second kept: 10:00:03.250Z
  PASS anomalies: 1 slow request, 1 5xx, 1 timestamp out of order
Edge cases: JSON
  PASS 3 unparsed lines (not JSON, truncated, an array), blank line skipped
  PASS 6 entries, 1 with an invalid timestamp
  PASS time/severity/msg accepted as field names
  PASS +02:00 converted (10:00:05+02:00 -> 08:00:05Z), so it's out of order
  PASS duration as a string ("1200") and as duration_ms (40) both read
  PASS a tab inside a JSON value doesn't add a field: 9 fields in every record
  PASS "card 4111" and "card 5500" grouped: 2 errors, 1 pattern
Options and input
  PASS --slow-ms 100: the 123 ms request is slow
  PASS --top 2: 2 slowest requests
  PASS stdin: same report
  PASS two files: entries added up (20)
  PASS empty input: 0 entries, exit 0
  PASS records: 9 tab-separated fields on every line, all fixtures
  PASS invalid --since is rejected
  PASS unknown option is rejected
  PASS missing file is rejected
  PASS --help shows the usage, exit 0
Cookbook (the one-liners in README.md)
  PASS errors with their stack traces: 3 entries + 2 frames (the page's awk range prints 3 lines, no frames)
  PASS time range with awk: 8 entries + 2 frames = 10 lines
  PASS JSON: streaming average of requests only = 65.4
  PASS JSON filter that survives broken lines and non-objects: 2 errors
  PASS plain jq stops at the first broken line (exit != 0)

All 50 tests passed.
```

The same 50 pass with macOS awk, gawk 5.3.2, mawk 1.3.4 (Ubuntu container) and busybox awk
(Alpine container), all under bash 3.2 locally, and with jq 1.7 (Ubuntu 24.04) and 1.6 (Debian 12).

One million generated entries (65 MB text, 148 MB JSON), on a MacBook (10 cores):

| | macOS awk | gawk |
|---|---|---|
| `parse_logs.sh` | 10.2 s, 91 MB | 7.2 s, 122 MB |
| `parse_json_logs.sh` | 11.2 s, 91 MB | 10.9 s, 122 MB |

Both reports agree in every statistic (`tests/scale.sh`), and with independent counts: errors =
lines with level ERROR (29,821), requests = lines in the request format (880,403). The
interesting part of that report:

```text
Requests: 880403 (2xx: 836393, 3xx: 0, 4xx: 26299, 5xx: 17711)
  Response time: min 1 ms, avg 68.0 ms, p50 42 ms, p95 187 ms, p99 317 ms, max 1974 ms
Slow queries: 39051
Anomalies:
  slow requests (>= 1000 ms):    4367
  error bursts (>= 3/minute):    167 (worst: 2025-12-12T10:44Z, 214 errors in 6000 entries)
```

**CI** ([run 48359451969](https://github.com/floehden/advent-of-devops/actions/runs/48359451969)):
green on both jobs. Linux: test.sh with gawk, mawk, busybox awk (Alpine) and jq 1.6 (Debian 12),
scale test with 1 million entries (mawk: text report 7 s, JSON 17 s; gawk: 15 s, 21 s). macOS:
test.sh with BSD awk and bash 3.2, scale test (19 s, 21 s). The first run was green too, but its
timings showed the mawk generator problem, and a container test the jq 1.7 one (see
[What the tools found](#what-the-tools-found)).

### Experiments

| Experiment | Result |
|---|---|
| The page's expected report vs. its own sample | "Total log lines: 10": 12 lines (10 entries). "5 INFO, 3 ERROR, 2 WARN": 6 / 3 / 1. "Count 6, avg 394 ms": 6 durations (5 requests + the query) average 444.5, the 5 requests 65.4. None of the three matches |
| `awk '{print $2}' application.log \| sort \| uniq -c` | `processOrder` and `Layer.handle` listed as levels (on 1M entries: 9,763 each) |
| `awk '/ERROR/,/^[^[:space:]]/'` (the page's stack trace extraction) | 3 lines, the ERROR lines only: the range's end pattern matches the start line itself, so every range is one line long |
| `sed -n '/10:00:15/,/10:00:25/p'` | 8 lines: the last entry without its 2-line stack trace. With an end time that isn't in the log (`10:00:24`): 11 lines, to the end of the file |
| `grep -c ERROR` on the edge-case log | 3 for 2 ERROR entries: `GET /api/ERROR-codes` is an INFO line |
| Average duration with `jq -s` on 1M entries | **192.0 ms** (requests averaged 68.0), 2.95 s and **973 MB** of memory: `-s` reads the whole file into one array. Streaming `reduce inputs`: 6.45 s, 3 MB |
| `jq '.'` vs `jq -e empty` as a validity check (1M) | 6.65 s vs 1.99 s: `.` formats and prints every object only to throw it away |
| `jq '.'` on a file with one broken line | aborts there (`parse error ... line 4`): everything after it is invisible |
| `jq -R 'fromjson? \| select(.level == "error")'` | fails on a valid line that isn't an object (`[1,2,3]`: "Cannot index array"); needs `objects` |
| The page's alert loop (`while read; echo \| grep -q`) on 20,000 lines | **55.8 s** (~360 lines/s: two processes per line). `[[ $line == *ERROR* ]]`: 0.23 s. `grep --line-buffered \| sed`: 0.01 s |
| `tail -F \| grep ERROR \| sed` (alert after a pipe), 2 s after an ERROR line | macOS grep: alert shown. **GNU grep 3.11: nothing** (block buffer). With `--line-buffered`: shown in both |
| "Index logs with awk": `awk '{a[NR]=$0} /ERROR/ {print NR, $0}'` (1M) | 2.34 s, **158 MB**; without the unused array: 1.93 s, 1 MB |
| `grep -c` / `rg -c` / `awk '$2=="ERROR"'` on 1M lines | 0.27 s / 0.02 s / 1.48 s. ripgrep really is that fast; `parallel --pipe` (not installed) wouldn't help a search that takes 20 ms |

### What the tools found

- **The awk-written sort took 27 of 41 seconds.** The first version computed percentiles with a
  heap sort in awk (portable, O(n log n)). Measured piece by piece: reading and splitting 1M
  records took 2 s, the sort of 880,000 durations 27 s in macOS awk. Now `sort -n` sorts them via a
  temp file: 40.6 s → 10.2 s (macOS awk), 17.7 s → 7.2 s (gawk).
- **jq was slow for a reason I didn't expect.** 65 s for the JSON log. Bisected on 200,000
  lines: `gsub` on nine fields 7.4 s, `index()` checks to avoid the `gsub` even worse (9.8 s),
  `join("\t")` 1.7 s on its own, `contains()` cheap. Now: check the *raw line* once for escaped
  tabs/newlines (valid JSON can't contain raw ones), build the record by string interpolation:
  1.4 s per 200,000 lines, 65 s → 11 s for the million.
- **Smaller wins in awk:** not assigning `$1`/`$2` (each assignment rebuilds the record), keeping
  "Z" timestamps as they are instead of re-formatting them, caching the day number per date,
  calling `sprintf` for the slowest-requests list only when the value gets in.
- **CI: the mawk scale test took 8 minutes, the reports in it 12 seconds.** The time went into
  the test's *generator*. Bisected in an Ubuntu container: `sub(/ID/, <number>, path)` is
  quadratic in mawk 1.3.4 when the replacement differs on every call (20,000 calls 0.5 s, 80,000
  calls 8.5 s; with a constant replacement 0.01 s). The scripts only use constant replacements,
  so they're not affected; the generator now concatenates.
- **`trim` doesn't exist in Ubuntu 24.04's jq.** CI passed (the runners have jq 1.8), a test in an
  Ubuntu 24.04 container failed: `jq: error: trim/0 is not defined`. `trim` came with jq 1.7.1;
  Ubuntu 24.04 LTS ships 1.7, Debian 12 ships 1.6. Replaced with string comparisons; the suite now
  also runs in CI on Debian 12 with jq 1.6.
- **`check ... >/dev/null` hid a PASS line again** (Days 8 and 11 had the same): the redirect
  applies to `check`. Fixed with a function.
- **shellcheck** flagged `grep -q` in a pipeline under `pipefail` (SC2337) and a sourced file
  without a shell directive (SC2148).
- **Portability:** the full suite passes with macOS awk, gawk, mawk and busybox awk, and with bash
  3.2. The current versions of all four awks support regex intervals (`[0-9]{4}`, tested), but
  mawk only since 2020, and older distribution releases still ship versions without them. Spelled
  out (`[0-9][0-9][0-9][0-9]`) they work everywhere.

### Comparison with the reference solution

The reference has `parse_logs.sh` (text), `parse_json_logs.sh` (jq), a list of grep/awk/jq
one-liners and LogQL queries. I ran the scripts as published on the page's samples, on my
edge-case fixtures and on the million-entry logs from `tests/gen_logs.sh`.

**The scripts on the page's samples**

| | Reference | Mine |
|---|---|---|
| Text: lines / entries | "Total log lines: 12" (its own expected output says 10) | 10 entries in 12 lines |
| Text: levels | 6 INFO, 3 ERROR, 1 WARN (expected output says 5/3/2) | 6 / 3 / 1 |
| Text: response time | count 7, avg **1095.29 ms**, max **5000 ms**: the 5000 is `timeout after 5000ms` from an error message, the query's 2340 ms is in too | 5 requests, avg 65.4, p95 123; the query listed separately |
| JSON: error rate | **210.00 %**: `jq 'select(...)' \| wc -l` counts the 21 lines of pretty-printed output for 3 errors | 3 errors in 10 entries |
| JSON: average, slowest requests | avg 444.5; the SQL query is the "slowest request" | requests only, the same report as from the text log |
| JSON: error messages | `.message` only: "Payment processing failed" without its `.error` | joined: "... failed: Invalid card number" |

**Edge cases** (`tests/fixtures/`): the text script counts the INFO line with `/api/ERROR-codes` as an
error (listed with an empty message), doesn't count FATAL or lowercase `info`, and counts the slow
query as a response time. The JSON script stops at line 4 (`parse error: Invalid numeric literal`)
in every jq call: levels from the first three lines, an "error rate" of 60 %, no statistics, and
**exit code 0**, because it has no `set -e` and doesn't check jq.

**A million entries**

| | Reference text | Reference JSON | Mine (text / JSON) |
|---|---|---|---|
| Time, peak memory | 9.0 s, 103 MB | 20.7 s, **980 MB** (`jq -s`, twice) | 10.2 s / 11.2 s (macOS awk), 91–122 MB |
| Average response time | 230.7 ms, max 5000 | 192.0 ms | 68.0 ms, p95 187 ms (requests) |
| Error rate | – | **18.86 %** | 2.98 % (29,821 errors) |
| Report length | **285,506 lines**: "Slow operations" prints 50,876 log lines, "Requests by endpoint" 234,607 (every `/api/users/<id>` its own endpoint) | | 46 lines; ids folded into `/api/users/:id` |

The reference's text script is about as fast as mine (both are one awk pass), so speed isn't the
difference; what it counts is.

**The one-liners**, run on the samples:

| One-liner | What it does |
|---|---|
| `grep -o "duration": [0-9]*" app.log` | doesn't run: the quotes don't pair up, the shell waits for the closing `"` |
| `awk '{print $3}' \| sort \| uniq -c` ("count by log level") | wrong column: `GET 4`, `Slow 1`, `Server 1`, ... (the level is `$2`) |
| `awk -F'- \|ms' '$NF > 100'` ("requests slower than 100 ms") | prints 3 lines, none of them slow, and misses the 123 ms request: after `ms` the last field is empty; lines without a separator compare the whole line *as a string* with "100" |
| `grep -oE "- [0-9]{3} -"` (status codes) | `invalid option -- ' '` in GNU, BSD grep and ugrep: a pattern starting with `-` needs `-e` or `--` |
| P95: `grep duration \| grep -oE "[0-9]+" \| ... a[int(NR*0.95)]` | **2025**: it takes every number on the line, the year in the timestamp too (48 numbers from 2 lines). The index is also off by one, and 0 for fewer than 2 values |
| `awk -F'[- ]' '/duration/ {...}'` | has no file argument: waits for stdin; with empty input "division by zero" |
| average with `grep "GET\|POST" \| awk -F'- '` | correct: 65.4 ms |
| requests per minute: `awk '{print $1}' \| cut -d: -f1,2` | counts the stack trace lines as a minute called `at` |
| `grep -A3 -B3 ERROR` | context lines from unrelated entries instead of the stack trace |

**What the reference does well:** it's short and readable, the text script is one awk pass, and
`grep -oE "(GET|POST|PUT|DELETE) /[^ ]+"` and the endpoint counts are useful starting points. The
LogQL section covers what this would look like in Loki (as on Day 11), though with the same
weaknesses: `|= "ERROR"` is a text match, and `unwrap duration` averages queries and requests
together.

| | Reference | Mine |
|---|---|---|
| Report numbers | wrong on its own sample (lines, levels, average, error rate) | match the sample, tested |
| Lines vs entries | lines | entries; continuation lines attached |
| Average | everything with a number in "ms", error messages included | requests only, plus p50/p95/p99 and per route; queries separately |
| Errors | text match on "ERROR"; top messages without details; no stack traces | level field; patterns with first/last stack line |
| Time range | `sed` text range | instants, any offset, inclusive, also for JSON |
| JSON | `jq -s`, `jq .`: whole file in memory, aborts at a bad line, exit 0 | line by line, bad lines counted |
| Real time | `while read` + `echo \| grep` per line; `grep` without `--line-buffered` | `grep --line-buffered`, `jq --unbuffered`, `tail -F` (follows rotation) |
| Tested on | – | the samples, edge cases, 4 awks, 2 OSes, 1M entries |

### Learnings

- **Check the numbers a tool prints, especially the expected ones.** The page's expected report
  disagrees with its own ten-line sample in three places. A test with the right numbers would have
  caught all three.
- **Lines aren't entries, text isn't fields.** Most wrong numbers today come from those two:
  stack-trace lines counted as levels, "ERROR" in a path counted as an error.
- **One average over different things is meaningless.** 192 ms for requests that take 68 ms. Split
  the populations, then use percentiles.
- **A pipeline is as fast as its slowest stage, and you have to measure to know which one.** I
  suspected timestamp conversion; it was a sort. I suspected `gsub` in jq; `join` and `index`
  were worse.
- **Buffering is invisible until it isn't.** The same alert pipeline works on a Mac and never
  fires on Linux.
- **Structured logs make most of this unnecessary.** The JSON parser reads fields by name; the text
  parser needs a regex per message type, and breaks when someone rewords a log line.
- **Even if you have Loki, these tools are what you have during the incident** on the one host
  that can't reach it.

## Resources

- [GNU awk manual: POSIX vs. gawk features](https://www.gnu.org/software/gawk/manual/html_node/POSIX_002fGNU.html)
- [jq manual](https://jqlang.org/manual/)
- [ripgrep](https://github.com/BurntSushi/ripgrep)
- [GNU grep: `--line-buffered`](https://www.gnu.org/software/grep/manual/grep.html#Other-Options)
- [Howard Hinnant: chrono-compatible low-level date algorithms](https://howardhinnant.github.io/date_algorithms.html)
- [Fluent Bit: multiline parsing](https://docs.fluentbit.io/manual/administration/configuring-fluent-bit/multiline-parsing)
- [Google SRE book: monitoring distributed systems (latency percentiles)](https://sre.google/sre-book/monitoring-distributed-systems/)
- [RFC 3339: date and time on the internet](https://www.rfc-editor.org/rfc/rfc3339)
