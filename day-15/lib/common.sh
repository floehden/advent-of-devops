# shellcheck shell=bash
# Shared by deploy.sh, check-health.sh and backup.sh: colors, logging, running commands.
# Works with bash 3.2 (macOS) and later: no associative arrays, no ${var,,}, no mapfile.

# ---------------------------------------------------------------------------------------------
# Colors: only on a terminal, never with NO_COLOR (https://no-color.org), always with FORCE_COLOR.
# ---------------------------------------------------------------------------------------------
setup_colors() {
  local use=false
  if [ -n "${FORCE_COLOR:-}" ]; then
    use=true
  elif [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != dumb ]; then
    use=true
  fi
  if [ "$use" = true ]; then
    C_RED=$'\033[31m' C_GREEN=$'\033[32m' C_YELLOW=$'\033[33m' C_BLUE=$'\033[34m'
    C_BOLD=$'\033[1m' C_RESET=$'\033[0m'
  else
    C_RED='' C_GREEN='' C_YELLOW='' C_BLUE='' C_BOLD='' C_RESET=''
  fi
}

# ---------------------------------------------------------------------------------------------
# Logging: colored on the console, plain with a timestamp in LOG_FILE (if set).
# Errors and warnings go to stderr, so `script > out.txt` still shows them.
# ---------------------------------------------------------------------------------------------
LOG_FILE=${LOG_FILE:-}

_log_file() {
  [ -n "$LOG_FILE" ] || return 0
  printf '%s [%s] %s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$1" "$2" >>"$LOG_FILE"
}
log_info()    { printf '%s[INFO]%s %s\n' "$C_BLUE" "$C_RESET" "$*"; _log_file INFO "$*"; }
log_success() { printf '%s[SUCCESS]%s %s\n' "$C_GREEN" "$C_RESET" "$*"; _log_file SUCCESS "$*"; }
log_warn()    { printf '%s[WARN]%s %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2; _log_file WARN "$*"; }
log_error()   { printf '%s[ERROR]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2; _log_file ERROR "$*"; }
log_dry()     { printf '%s[DRY-RUN]%s %s\n' "$C_YELLOW" "$C_RESET" "$*"; _log_file DRY-RUN "$*"; }
log_header()  { printf '%s[INFO] === %s ===%s\n' "$C_BOLD" "$*" "$C_RESET"; _log_file INFO "=== $* ==="; }
# Only into the log file: command lines, command output, diagnostics.
log_detail()  { _log_file DETAIL "$*"; }

# ---------------------------------------------------------------------------------------------
# run CMD...: runs a command, puts the command line and its output into the log file, and shows
# the last lines of the output on the console if it fails. Returns the command's exit code.
#
# The command runs in the background and the shell waits for it: bash runs a trap only after a
# *foreground* command has finished, so `kubectl rollout status --timeout=5m` in the foreground
# would delay a SIGTERM handler by up to 5 minutes. `wait` is interrupted by signals right away.
# The command's stdin is /dev/null: pass input as a file, not through a pipe.
# ---------------------------------------------------------------------------------------------
CHILD_PID=''

run() {
  local out rc=0
  out=$(mktemp "${TMPDIR:-/tmp}/run.XXXXXX") || return 1
  log_detail "\$ $(printf '%q ' "$@")"
  "$@" </dev/null >"$out" 2>&1 &
  CHILD_PID=$!
  wait "$CHILD_PID" || rc=$?
  CHILD_PID=''
  if [ -n "$LOG_FILE" ]; then
    sed 's/^/    /' "$out" >>"$LOG_FILE"
  fi
  if [ "$rc" -ne 0 ]; then
    log_detail "exit code $rc"
    tail -n 15 "$out" | sed 's/^/    /' >&2
  fi
  rm -f "$out"
  return "$rc"
}

# Like run, but prints the command's output on stdout instead of showing it only on failure.
run_capture() {
  local out rc=0
  out=$(mktemp "${TMPDIR:-/tmp}/run.XXXXXX") || return 1
  log_detail "\$ $(printf '%q ' "$@")"
  "$@" </dev/null >"$out" 2>>"${LOG_FILE:-/dev/null}" &
  CHILD_PID=$!
  wait "$CHILD_PID" || rc=$?
  CHILD_PID=''
  cat "$out"
  rm -f "$out"
  return "$rc"
}

# Stops the command `run` is waiting for (used by signal handlers).
kill_child() {
  if [ -n "$CHILD_PID" ] && kill -0 "$CHILD_PID" 2>/dev/null; then
    kill "$CHILD_PID" 2>/dev/null || true
    wait "$CHILD_PID" 2>/dev/null || true
  fi
  CHILD_PID=''
}

# ---------------------------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------------------------
have() { command -v "$1" >/dev/null 2>&1; }

sha256_of() {
  if have sha256sum; then sha256sum "$1"; else shasum -a 256 "$1"; fi
}

# Reads an environment's config file (KEY=VALUE per line) into CFG_<KEY> variables.
# The file is parsed, not sourced: a config value is data and can't run commands. Only keys in
# $1 (space-separated) are accepted, and values may only contain [A-Za-z0-9._:/@-].
# Returns 1 with a message on stderr for the first bad line.
read_config() {
  local allowed=$1 file=$2 line key value n=0
  local key_re='^[A-Z][A-Z0-9_]*$' value_re='^[A-Za-z0-9._:/@-]*$'
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    # trim, skip blank lines and comments
    line=${line#"${line%%[![:space:]]*}"}
    line=${line%"${line##*[![:space:]]}"}
    case "$line" in '' | '#'*) continue ;; esac
    case "$line" in
      *=*) ;;
      *) echo "$file:$n: expected KEY=VALUE" >&2; return 1 ;;
    esac
    key=${line%%=*}
    value=${line#*=}
    if ! [[ $key =~ $key_re ]]; then
      echo "$file:$n: invalid key '$key'" >&2; return 1
    fi
    case " $allowed " in
      *" $key "*) ;;
      *) echo "$file:$n: unknown key '$key' (allowed: $allowed)" >&2; return 1 ;;
    esac
    if ! [[ $value =~ $value_re ]]; then
      echo "$file:$n: $key has characters that aren't allowed (only A-Z a-z 0-9 . _ : / @ -)" >&2
      return 1
    fi
    printf -v "CFG_$key" '%s' "$value"
  done <"$file"
}
