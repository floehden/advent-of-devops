# JSON lines -> normalized records (format: see analyze.awk), one per line.
# Run with: jq -R -r -f parse_json.jq   (-R: every line as a string, so one broken line doesn't
# abort the whole file the way `jq . file` does; it becomes an "unparsed" record instead).
#
# Field names vary between loggers; the common alternatives are accepted:
#   time:     timestamp, time, ts, @timestamp
#   level:    level, severity, lvl            message: message, msg
#   duration: duration, duration_ms, responseTime (milliseconds)
#
# Speed matters (a million lines): no regex per field, no join(). Measured on 200,000 lines:
# gsub on 9 fields 7.4 s, index() checks 9.8 s, join() +1.7 s; this version 1.4 s.

def str: if . == null then "" else tostring end;
def ms: if type == "number" then . elif type == "string" and test("^[0-9]+(\\.[0-9]+)?$") then tonumber else null end;

rtrimstr("\r")
# Blank lines: no trim (jq 1.7.1+; Ubuntu 24.04 ships 1.7), the regex only for lines that start blank
| if . == "" or ((.[0:1] == " " or .[0:1] == "\t") and test("^\\s*$")) then empty else . end
| . as $line
| (try fromjson catch null)
| if type != "object" then
    "\t\tunparsed\t\t\t\t\t\($line | gsub("\t"; " "))\t"
  else
    # Valid JSON has no raw tabs or newlines inside strings, only the escapes \t \n \r. Only if
    # the line contains one, replace them in the values: they'd break the tab-separated record.
    (if ($line | contains("\\t") or contains("\\n") or contains("\\r"))
     then map_values(if type == "string" then gsub("[\t\r\n]+"; " ") else . end) else . end)
    | (if .method != null and .status != null then "request" elif .query != null then "query" else "other" end) as $kind
    | ((.message // .msg | str) + (if .error != null then ": " + (.error | str) else "" end)) as $message
    | "\(.timestamp // .time // .ts // .["@timestamp"] | str)\t\(.level // .severity // .lvl | str)\t\($kind)\t"
      + (if $kind == "request" then "\(.method | str)\t\(.path // .url | str)\t\(.status | str)\t" else "\t\t\t" end)
      + "\(.duration // .duration_ms // .responseTime | ms | str)\t"
      + (if $kind == "query" then (.query | str) else $message end)
      + "\t\(.stack | str)"
  end
