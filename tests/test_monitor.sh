#!/usr/bin/env bash
set -Eeuo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$REPO_ROOT/bin/test-monitor.sh"

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

PASS=0
FAIL=0

assert_eq() {
  local label="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    echo "PASS: $label"
    PASS=$((PASS + 1))
  else
    echo "FAIL: $label (expected='$expected', actual='$actual')"
    FAIL=$((FAIL + 1))
  fi
}

assert_contains() {
  local label="$1" needle="$2" haystack="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    echo "PASS: $label"
    PASS=$((PASS + 1))
  else
    echo "FAIL: $label (missing '$needle' in '$haystack')"
    FAIL=$((FAIL + 1))
  fi
}

setup_env() {
  local case_dir="$TMP_ROOT/$1"
  mkdir -p "$case_dir/state" "$case_dir/proc/sys/kernel/random" "$case_dir/bin"
  echo "$case_dir"
}

make_fake_pgrep() {
  local bin_path="$1" pid="$2"
  cat > "$bin_path" <<EOF
#!/usr/bin/env bash
if [[ -n "$pid" ]]; then
  echo "$pid"
  exit 0
fi
exit 1
EOF
  chmod +x "$bin_path"
}

make_fake_curl() {
  local bin_path="$1" exit_code="$2" call_log="$3"
  cat > "$bin_path" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$call_log"
exit $exit_code
EOF
  chmod +x "$bin_path"
}

write_proc_stat() {
  local proc_dir="$1" pid="$2" comm="$3" starttime="$4"
  mkdir -p "$proc_dir/$pid"
  # Fields after "(comm) ": 3=S 4..21=18 zeros, 22=starttime
  local rest="S 1 1 1 0 -1 4194304 0 0 0 0 0 0 0 0 20 0 1 0 $starttime 0 0"
  printf '%s (%s) %s\n' "$pid" "$comm" "$rest" > "$proc_dir/$pid/stat"
}

run_monitor() {
  local case_dir="$1"
  local pgrep_bin="$2"
  local curl_bin="$3"
  PROC_NAME="test" \
  MONITOR_URL="https://example.invalid/ping" \
  STATE_DIR="$case_dir/state" \
  STATE_FILE="$case_dir/state/state" \
  LOG_FILE="$case_dir/monitoring.log" \
  LOCK_FILE="$case_dir/test-monitor.lock" \
  PROC_DIR="$case_dir/proc" \
  PGREP_BIN="$pgrep_bin" \
  CURL_BIN="$curl_bin" \
  bash "$SCRIPT"
}

# 1. --version
ver="$(bash "$SCRIPT" --version)"
assert_contains "version flag" "test-monitor 1.1.0" "$ver"

# 2. Process not running -> no ping, no log
c="$(setup_env not_running)"
make_fake_pgrep "$c/bin/pgrep" ""
make_fake_curl "$c/bin/curl" 0 "$c/curl.log"
run_monitor "$c" "$c/bin/pgrep" "$c/bin/curl"
assert_eq "not running skips curl" "0" "$(test -f "$c/curl.log" && wc -l < "$c/curl.log" | tr -d ' ' || echo 0)"
assert_eq "not running empty log" "0" "$(wc -c < "$c/monitoring.log" | tr -d ' ')"

# 3. First run -> ping sent, state written, no restart logged
c="$(setup_env first_run)"
echo "boot-aaa" > "$c/proc/sys/kernel/random/boot_id"
write_proc_stat "$c/proc" "123" "test" "5000"
make_fake_pgrep "$c/bin/pgrep" "123"
make_fake_curl "$c/bin/curl" 0 "$c/curl.log"
run_monitor "$c" "$c/bin/pgrep" "$c/bin/curl"
assert_eq "first run calls curl" "1" "$(wc -l < "$c/curl.log" | tr -d ' ')"
assert_contains "state stores starttime" "starttime=5000" "$(cat "$c/state/state")"
assert_eq "first run no restart log" "0" "$(wc -c < "$c/monitoring.log" | tr -d ' ')"

# 4. Same boot_id & starttime -> ping sent, no restart logged
run_monitor "$c" "$c/bin/pgrep" "$c/bin/curl"
assert_eq "steady run calls curl again" "2" "$(wc -l < "$c/curl.log" | tr -d ' ')"
assert_eq "steady run no restart log" "0" "$(wc -c < "$c/monitoring.log" | tr -d ' ')"

# 5. Restart with spaces & parens inside comm -> restart logged properly
rm -rf "$c/proc/123"
write_proc_stat "$c/proc" "456" "my (test) proc" "9999"
make_fake_pgrep "$c/bin/pgrep" "456"
run_monitor "$c" "$c/bin/pgrep" "$c/bin/curl"
log_text="$(cat "$c/monitoring.log")"
assert_contains "restart logged" "restarted (old pid=123 starttime=5000 -> new pid=456 starttime=9999)" "$log_text"
assert_contains "state updated after restart" "starttime=9999" "$(cat "$c/state/state")"

# 6. Reboot (boot_id changed) -> no restart log
echo "boot-bbb" > "$c/proc/sys/kernel/random/boot_id"
rm -rf "$c/proc/456"
write_proc_stat "$c/proc" "789" "test" "100"
make_fake_pgrep "$c/bin/pgrep" "789"
: > "$c/monitoring.log"
run_monitor "$c" "$c/bin/pgrep" "$c/bin/curl"
assert_eq "reboot does not log restart" "0" "$(wc -c < "$c/monitoring.log" | tr -d ' ')"
assert_contains "reboot updates boot_id" "boot_id=boot-bbb" "$(cat "$c/state/state")"

# 7. curl failure -> real exit code logged (not 0)
c="$(setup_env curl_fail)"
echo "boot-ccc" > "$c/proc/sys/kernel/random/boot_id"
write_proc_stat "$c/proc" "321" "test" "4242"
make_fake_pgrep "$c/bin/pgrep" "321"
make_fake_curl "$c/bin/curl" 22 "$c/curl.log"
run_monitor "$c" "$c/bin/pgrep" "$c/bin/curl"
assert_contains "curl exit code preserved" "curl exit=22" "$(cat "$c/monitoring.log")"

echo ""
echo "Summary: PASS=$PASS FAIL=$FAIL"
(( FAIL == 0 ))
