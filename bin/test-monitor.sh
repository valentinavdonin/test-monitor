#!/usr/bin/env bash
set -Eeuo pipefail

VERSION="1.1.0"

if [[ "${1:-}" == "--version" ]]; then
  echo "test-monitor $VERSION"
  exit 0
fi

# Parameters (overridable via systemd EnvironmentFile= or environment)
PROC_NAME="${PROC_NAME:-test}"
MONITOR_URL="${MONITOR_URL:-https://test.com/monitoring/test/api}"
CURL_CONNECT_TIMEOUT="${CURL_CONNECT_TIMEOUT:-5}"
CURL_MAX_TIME="${CURL_MAX_TIME:-10}"

STATE_DIR="${STATE_DIR:-/var/lib/test-monitor}"
STATE_FILE="${STATE_FILE:-$STATE_DIR/state}"
LOG_FILE="${LOG_FILE:-/var/log/monitoring.log}"
LOCK_FILE="${LOCK_FILE:-/run/lock/test-monitor.lock}"

# Overrideable system paths/binaries for unit testing
PROC_DIR="${PROC_DIR:-/proc}"
PGREP_BIN="${PGREP_BIN:-pgrep}"
CURL_BIN="${CURL_BIN:-curl}"

mkdir -p "$STATE_DIR" "$(dirname "$LOG_FILE")" "$(dirname "$LOCK_FILE")"
if [[ ! -e "$LOG_FILE" ]]; then
  touch "$LOG_FILE"
  chmod 0644 "$LOG_FILE" 2>/dev/null || true
fi

# Prevent overlapping timer executions
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
  exit 0
fi

timestamp() { date '+%Y-%m-%d %H:%M:%S%z'; }
log() { echo "$(timestamp) $*" >> "$LOG_FILE"; }

# Match exact process name (oldest PID if multiple exist)
pid="$("$PGREP_BIN" -xo "$PROC_NAME" 2>/dev/null || true)"
if [[ -z "$pid" || ! "$pid" =~ ^[0-9]+$ ]]; then
  exit 0
fi

stat_file="$PROC_DIR/$pid/stat"
if [[ ! -r "$stat_file" ]]; then
  exit 0
fi

# /proc/<pid>/stat format: "<pid> (<comm>) <state> <ppid> ..."
# Strip through the last ") " so spaces/parens inside comm cannot shift fields.
# Field 22 overall (starttime in jiffies) becomes field 20 after stripping fields 1-2.
start_jiffies="$(sed 's/.*) //' "$stat_file" 2>/dev/null | awk '{print $20}' || true)"
if [[ -z "$start_jiffies" || ! "$start_jiffies" =~ ^[0-9]+$ ]]; then
  exit 0
fi

boot_id_file="$PROC_DIR/sys/kernel/random/boot_id"
current_boot_id="$(cat "$boot_id_file" 2>/dev/null || echo "unknown")"

prev_boot_id=""
prev_pid=""
prev_start=""

if [[ -f "$STATE_FILE" ]]; then
  prev_boot_id="$(awk -F= '$1=="boot_id"{sub(/^[^=]*=/,""); print; exit}' "$STATE_FILE" || true)"
  prev_pid="$(awk -F= '$1=="pid"{sub(/^[^=]*=/,""); print; exit}' "$STATE_FILE" || true)"
  prev_start="$(awk -F= '$1=="starttime"{sub(/^[^=]*=/,""); print; exit}' "$STATE_FILE" || true)"
fi

# Restart detection: same boot_id, different starttime
if [[ -n "$prev_start" && "$prev_boot_id" == "$current_boot_id" && "$prev_start" != "$start_jiffies" ]]; then
  log "process '$PROC_NAME' restarted (old pid=$prev_pid starttime=$prev_start -> new pid=$pid starttime=$start_jiffies)"
fi

# Atomic state update
tmp_state="$(mktemp "$STATE_DIR/.state.XXXXXX")"
trap 'rm -f "$tmp_state"' EXIT
printf 'boot_id=%s\npid=%s\nstarttime=%s\n' "$current_boot_id" "$pid" "$start_jiffies" > "$tmp_state"
chmod 0640 "$tmp_state" 2>/dev/null || true
mv -f "$tmp_state" "$STATE_FILE"
trap - EXIT

host_id="$(hostname -f 2>/dev/null || hostname 2>/dev/null || echo "unknown")"

# Ping monitoring endpoint; capture real curl exit code without negating in `if !`
rc=0
"$CURL_BIN" -sSf \
  --connect-timeout "$CURL_CONNECT_TIMEOUT" \
  -m "$CURL_MAX_TIME" \
  -A "test-monitor/1.1 ($host_id)" \
  "$MONITOR_URL" >/dev/null || rc=$?

if (( rc != 0 )); then
  log "monitoring server unreachable (curl exit=$rc) url=$MONITOR_URL"
fi
